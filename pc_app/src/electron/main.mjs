import { app, BrowserWindow, clipboard, dialog, globalShortcut, ipcMain, Menu, nativeImage, Notification, shell, Tray, screen } from "electron";
import { exec, execFile, spawn } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, unlinkSync, watch, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { SmartMpcServer } from "../server.mjs";
import { RUNTIME_DIR } from "../config.mjs";
import { RequestLog } from "../request-log.mjs";
import { MediaWorkerProcess } from "../media/media-worker-process.mjs";
import { FirebaseSync } from "../firebase-sync.mjs";

const __dirname = dirname(fileURLToPath(import.meta.url));
const appRoot = join(__dirname, "..", "..");
const rendererRoot = join(appRoot, "renderer");
const iconPath = app.isPackaged
  ? join(process.resourcesPath, "appicon.png")
  : join(appRoot, "assets", "appicon.png");
const mediaWorker = new MediaWorkerProcess();

let progressWindow = null;
let progressTimeout = null;
let toastWindow = null;
let toastTimeout = null;
let camViewerWindow = null;
let quickPopupWindow = null;
let quickPopupIdleTimer = null;
let statePushTimer = null;
let outboxWatcher = null;
let isPopupDialogOpen = false;
let lastCameraOffer = null;
const QUICK_POPUP_IDLE_MS = 120_000;
const pendingLinksPath = join(RUNTIME_DIR, "pending-links.json");
let pendingLinks = loadPendingLinks();

function loadPendingLinks() {
  try {
    if (!existsSync(pendingLinksPath)) return [];
    const parsed = JSON.parse(readFileSync(pendingLinksPath, "utf8"));
    return Array.isArray(parsed) ? parsed.filter((u) => typeof u === "string" && u.trim()) : [];
  } catch {
    return [];
  }
}

function savePendingLinks() {
  try {
    if (!pendingLinks.length) {
      if (existsSync(pendingLinksPath)) unlinkSync(pendingLinksPath);
      return;
    }
    mkdirSync(RUNTIME_DIR, { recursive: true });
    writeFileSync(pendingLinksPath, JSON.stringify(pendingLinks), "utf8");
  } catch {
    // Ignore persistence errors for pending links.
  }
}

function scheduleStatePush() {
  if (!mainWindow || mainWindow.isDestroyed() || !mainWindow.isVisible()) return;
  if (statePushTimer) return;
  statePushTimer = setTimeout(() => {
    statePushTimer = null;
    if (!mainWindow || mainWindow.isDestroyed() || !mainWindow.isVisible()) return;
    try {
      mainWindow.webContents.send("server:stateChanged", server.state());
    } catch {
      // Ignore transient renderer errors while closing.
    }
  }, 150);
}

function startOutboxWatcher() {
  stopOutboxWatcher();
  try {
    const outboxDir = server.config.outbox_dir;
    if (!outboxDir || !existsSync(outboxDir)) return;
    outboxWatcher = watch(outboxDir, { persistent: false }, () => {
      scheduleStatePush();
    });
    outboxWatcher.on("error", () => {
      stopOutboxWatcher();
    });
  } catch {
    outboxWatcher = null;
  }
}

function stopOutboxWatcher() {
  if (!outboxWatcher) return;
  try {
    outboxWatcher.close();
  } catch {
    // Ignore watcher close errors.
  }
  outboxWatcher = null;
}

function cancelQuickPopupIdleCleanup() {
  if (quickPopupIdleTimer) {
    clearTimeout(quickPopupIdleTimer);
    quickPopupIdleTimer = null;
  }
}

function scheduleQuickPopupIdleCleanup() {
  cancelQuickPopupIdleCleanup();
  quickPopupIdleTimer = setTimeout(() => {
    quickPopupIdleTimer = null;
    if (
      quickPopupWindow &&
      !quickPopupWindow.isDestroyed() &&
      !quickPopupWindow.isVisible() &&
      !isPopupDialogOpen
    ) {
      quickPopupWindow.close();
      quickPopupWindow = null;
    }
  }, QUICK_POPUP_IDLE_MS);
}

function createProgressWindow() {
  if (progressWindow && !progressWindow.isDestroyed()) return progressWindow;
  
  progressWindow = new BrowserWindow({
    width: 320,
    height: 60,
    frame: false,
    transparent: true,
    alwaysOnTop: true,
    skipTaskbar: true,
    resizable: false,
    show: false,
    webPreferences: { nodeIntegration: true, contextIsolation: false }
  });

  const primaryDisplay = screen.getPrimaryDisplay();
  const { width, height } = primaryDisplay.workAreaSize;
  progressWindow.setPosition(width - 340, height - 80);

  const html = `
    <html>
      <body style="margin:0; padding:12px; font-family:sans-serif; color:white; background:rgba(20,25,30,0.95); border-radius:6px; border:1px solid #333; overflow:hidden; -webkit-app-region: drag;">
        <div style="display:flex; justify-content:space-between; align-items:center; margin-bottom:6px;">
          <div style="font-size:12px; font-weight:bold; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;" id="title">Receiving...</div>
          <div style="cursor:pointer; font-size:16px; line-height:1; padding:0 4px; color:#888; -webkit-app-region: no-drag;" onclick="window.close()" onmouseover="this.style.color='white'" onmouseout="this.style.color='#888'">×</div>
        </div>
        <div style="background:#333; border-radius:3px; width:100%; height:6px; overflow:hidden;">
          <div id="bar" style="background:#00d8ff; width:0%; height:100%; transition:width 0.2s;"></div>
        </div>
        <script>
          require('electron').ipcRenderer.on('progress', (e, payload) => {
            document.getElementById('title').innerText = payload.label;
            document.getElementById('bar').style.width = payload.barPercent + '%';
          });
        </script>
      </body>
    </html>
  `;
  progressWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(html)}`);
  return progressWindow;
}

function handleUploadProgress(filename, percent, meta = {}) {
  const batchIndex = Number(meta?.batchIndex ?? 1);
  const batchTotal = Number(meta?.batchTotal ?? 1);
  const isBatch = batchTotal > 1;
  const barPercent = isBatch
    ? Math.min(100, Math.round((((batchIndex - 1) + (percent / 100)) / batchTotal) * 100))
    : percent;
  const label = isBatch
    ? `Receiving ${batchIndex}/${batchTotal}: ${filename} (${percent}%)`
    : `Receiving ${filename} (${percent}%)`;

  const win = createProgressWindow();
  if (!win.isVisible()) win.showInactive();
  win.webContents.send("progress", { label, barPercent });

  if (progressTimeout) clearTimeout(progressTimeout);
  if (percent >= 100 && (!isBatch || batchIndex >= batchTotal)) {
    progressTimeout = setTimeout(() => {
      if (progressWindow && !progressWindow.isDestroyed()) {
        progressWindow.close();
        progressWindow = null;
      }
    }, 2500);
  }
}

function escapeHtmlText(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
}

function showFloatingToast(title, body, type = "success") {
  try {
    if (toastTimeout) {
      clearTimeout(toastTimeout);
      toastTimeout = null;
    }

    const cursor = screen.getCursorScreenPoint();
    const display = screen.getDisplayNearestPoint(cursor) || screen.getPrimaryDisplay();
    const { x, y, width, height } = display.workArea;

    if (!toastWindow || toastWindow.isDestroyed()) {
      toastWindow = new BrowserWindow({
        width: 350,
        height: 76,
        frame: false,
        transparent: true,
        alwaysOnTop: true,
        skipTaskbar: true,
        resizable: false,
        focusable: false,
        show: false,
        webPreferences: { nodeIntegration: false, contextIsolation: true }
      });
      toastWindow.on("closed", () => {
        toastWindow = null;
      });
    }

    toastWindow.setPosition(x + width - 366, y + height - 92);

    const accent = type === "error" ? "#ffb4a8" : "#65d6a6";
    const border = type === "error" ? "rgba(255,180,168,0.45)" : "rgba(101,214,166,0.45)";
    const icon = type === "error" ? "!" : "✓";

    const html = `
      <!doctype html>
      <html>
        <body style="margin:0; padding:0; background:transparent; font-family:'Segoe UI',Arial,sans-serif;">
          <div style="display:flex; align-items:center; gap:10px; height:76px; padding:10px 14px; background:rgba(20,27,32,0.97); color:#e8edf0; border:1px solid ${border}; border-left:4px solid ${accent}; border-radius:8px; box-shadow:0 8px 24px rgba(0,0,0,0.55); box-sizing:border-box;">
            <div style="width:24px; height:24px; border-radius:999px; background:${border}; color:${accent}; display:flex; align-items:center; justify-content:center; font-weight:700; font-size:13px; flex-shrink:0;">${icon}</div>
            <div style="min-width:0; flex:1;">
              <div style="font-size:12px; font-weight:700; color:${accent}; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">${escapeHtmlText(title)}</div>
              <div style="font-size:12px; color:#d7e0e5; margin-top:2px; white-space:nowrap; overflow:hidden; text-overflow:ellipsis;">${escapeHtmlText(body)}</div>
            </div>
          </div>
        </body>
      </html>
    `;

    toastWindow.loadURL(`data:text/html;charset=utf-8,${encodeURIComponent(html)}`);
    if (!toastWindow.isVisible()) toastWindow.showInactive();

    toastTimeout = setTimeout(() => {
      if (toastWindow && !toastWindow.isDestroyed()) {
        toastWindow.close();
        toastWindow = null;
      }
      toastTimeout = null;
    }, 2600);
  } catch {
    // Ignore toast window errors.
  }
}

function showDesktopNotice(title, body, type = "success") {
  showFloatingToast(title, body, type);
}

function directSendScriptPath() {
  const appDataDir = process.env.APPDATA
    ? join(process.env.APPDATA, "Smart MPC")
    : RUNTIME_DIR;
  mkdirSync(appDataDir, { recursive: true });
  return join(appDataDir, "send-direct.vbs");
}

function ensureDirectSendHelperScript() {
  if (process.platform !== "win32") return "";
  const vbsPath = directSendScriptPath();
  const port = Number(server.config.port ?? 8765);
  const vbsContent = [
    'Set args = WScript.Arguments',
    'If args.Count = 0 Then WScript.Quit 0',
    'arg1 = args(0)',
    'Set http = CreateObject("MSXML2.XMLHTTP")',
    'On Error Resume Next',
    'If arg1 = "--clipboard" Then',
    `  http.Open "POST", "http://127.0.0.1:${port}/api/local/send-clipboard", False`,
    '  http.SetRequestHeader "Content-Type", "application/json"',
    '  http.Send "{}"',
    'Else',
    '  escaped = Replace(arg1, "\\", "\\\\")',
    '  escaped = Replace(escaped, Chr(34), "\\" & Chr(34))',
    `  http.Open "POST", "http://127.0.0.1:${port}/api/local/direct-send", False`,
    '  http.SetRequestHeader "Content-Type", "application/json"',
    '  http.Send "{" & Chr(34) & "path" & Chr(34) & ":" & Chr(34) & escaped & Chr(34) & "}"',
    'End If'
  ].join("\r\n");
  writeFileSync(vbsPath, vbsContent, "utf8");
  return vbsPath;
}

function runRegAdd(args) {
  return new Promise((resolveReg, rejectReg) => {
    execFile("reg.exe", ["add", ...args, "/f"], { windowsHide: true }, (error) => {
      if (error) rejectReg(error);
      else resolveReg();
    });
  });
}

async function installWindowsContextMenu() {
  if (process.platform !== "win32") {
    return { ok: false, error: "Only supported on Windows" };
  }
  const vbsPath = ensureDirectSendHelperScript();
  const outboxDir = server.config.outbox_dir;

  const installFileVerb = async (rootKey, includeFilesActions) => {
    await runRegAdd([rootKey, "/v", "MUIVerb", "/d", "Kirim ke Android"]);
    await runRegAdd([rootKey, "/v", "SubCommands", "/d", ""]);
    await runRegAdd([rootKey, "/v", "Icon", "/d", "shell32.dll,137"]);
    await runRegAdd([rootKey, "/v", "MultiSelectModel", "/d", "Player"]);

    await runRegAdd([`${rootKey}\\shell\\item0`, "/ve", "/d", "Kirim Langsung ke HP (Direct)"]);
    await runRegAdd([`${rootKey}\\shell\\item0`, "/v", "Icon", "/d", "shell32.dll,137"]);
    await runRegAdd([`${rootKey}\\shell\\item0\\command`, "/ve", "/d", `wscript.exe "${vbsPath}" "%1"`]);

    if (includeFilesActions) {
      await runRegAdd([`${rootKey}\\shell\\item1`, "/ve", "/d", "Salin ke Outbox"]);
      await runRegAdd([`${rootKey}\\shell\\item1`, "/v", "Icon", "/d", "shell32.dll,134"]);
      await runRegAdd([`${rootKey}\\shell\\item1\\command`, "/ve", "/d", `cmd.exe /c copy /y "%1" "${outboxDir}\\"`]);

      await runRegAdd([`${rootKey}\\shell\\item2`, "/ve", "/d", "Pindahkan ke Outbox"]);
      await runRegAdd([`${rootKey}\\shell\\item2`, "/v", "Icon", "/d", "shell32.dll,137"]);
      await runRegAdd([`${rootKey}\\shell\\item2\\command`, "/ve", "/d", `cmd.exe /c move /y "%1" "${outboxDir}\\"`]);
    }

    await runRegAdd([`${rootKey}\\shell\\item3`, "/ve", "/d", "Folder Outbox"]);
    await runRegAdd([`${rootKey}\\shell\\item3`, "/v", "Icon", "/d", "explorer.exe"]);
    await runRegAdd([`${rootKey}\\shell\\item3\\command`, "/ve", "/d", `explorer.exe "${outboxDir}"`]);
  };

  await installFileVerb("HKCU\\Software\\Classes\\*\\shell\\SmartMPC", true);
  await installFileVerb("HKCU\\Software\\Classes\\Directory\\shell\\SmartMPC", false);

  const bgKey = "HKCU\\Software\\Classes\\Directory\\Background\\shell\\SmartMPC";
  await runRegAdd([bgKey, "/v", "MUIVerb", "/d", "Smart MPC"]);
  await runRegAdd([bgKey, "/v", "SubCommands", "/d", ""]);
  await runRegAdd([bgKey, "/v", "Icon", "/d", "shell32.dll,137"]);
  await runRegAdd([`${bgKey}\\shell\\clip`, "/ve", "/d", "Kirim Clipboard ke HP"]);
  await runRegAdd([`${bgKey}\\shell\\clip`, "/v", "Icon", "/d", "shell32.dll,134"]);
  await runRegAdd([`${bgKey}\\shell\\clip\\command`, "/ve", "/d", `wscript.exe "${vbsPath}" "--clipboard"`]);

  return { ok: true, vbs_path: vbsPath };
}

async function dispatchTextOrLinkToPhone({ text, mode = "clipboard", targetDeviceId } = {}) {
  const targetId = targetDeviceId !== undefined
    ? String(targetDeviceId ?? "").trim()
    : String(server.config.selected_target_device_id ?? "").trim();

  let resolvedMode = mode;
  const rawText = String(text ?? "");
  const trimmed = rawText.trim();
  if (!trimmed) {
    return { ok: false, error: "Teks / tautan tidak boleh kosong" };
  }
  if (resolvedMode === "auto") {
    resolvedMode = /^https?:\/\/\S+$/i.test(trimmed) ? "link" : "clipboard";
  }

  let sentViaLan = false;
  let sentViaCloud = false;

  if (resolvedMode === "link") {
    let targetUrl = trimmed;
    if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(targetUrl)) {
      targetUrl = "https://" + targetUrl;
    }
    try {
      if (server.running) {
        sentViaLan = server.sendControlToTarget(targetId, {
          type: "RECEIVE_LINK",
          url: targetUrl
        }) > 0;
      }
    } catch (lanErr) {
      console.warn("[SendLink] LAN error:", lanErr.message);
    }

    if (firebaseSync.db) {
      try {
        await firebaseSync.sendLinkToPhone(targetUrl, targetId);
        sentViaCloud = true;
      } catch (cloudErr) {
        console.warn("[SendLink] Cloud push error:", cloudErr.message);
      }
    }
    if (!sentViaLan && !sentViaCloud) {
      return { ok: false, error: "Gagal mengirim tautan (LAN & Cloud tidak tersedia)" };
    }
    return { ok: true, mode: "link", viaLan: sentViaLan, viaCloud: sentViaCloud };
  }

  try {
    if (server.running) {
      sentViaLan = server.sendControlToTarget(targetId, {
        type: "RECEIVE_CLIPBOARD",
        text: rawText
      }) > 0;
    }
  } catch (lanErr) {
    console.warn("[SendClipboard] LAN error:", lanErr.message);
  }

  if (firebaseSync.db) {
    try {
      await firebaseSync.sendClipboardToPhone(rawText, targetId);
      sentViaCloud = true;
    } catch (cloudErr) {
      console.warn("[SendClipboard] Cloud push error:", cloudErr.message);
    }
  }

  if (!sentViaLan && !sentViaCloud) {
    return { ok: false, error: "Gagal mengirim teks ke HP (LAN & Cloud tidak tersedia)" };
  }
  return { ok: true, mode: "clipboard", viaLan: sentViaLan, viaCloud: sentViaCloud };
}

function handleLinksReceived(links) {
  const valid = Array.isArray(links)
    ? links.map((item) => String(item ?? "").trim()).filter(Boolean)
    : [];
  if (!valid.length) return;

  if (mainWindow && !mainWindow.isDestroyed() && !mainWindow.webContents.isLoading()) {
    mainWindow.webContents.send("links", valid);
    return;
  }

  pendingLinks.push(...valid);
  savePendingLinks();
}

function launchChromeDefault(url) {
  if (!url) return;
  const safeUrl = String(url).replace(/"/g, "%22");
  const cmd = `cmd.exe /c start chrome --profile-directory="Default" "${safeUrl}"`;
  exec(cmd, (err) => {
    if (err) {
      console.warn("[ChromeLaunch] Fallback to shell.openExternal:", err.message);
      shell.openExternal(url);
    }
  });
}

const server = new SmartMpcServer({
  requestLog: new RequestLog({ onChange: scheduleStatePush }),
  mediaWorker,
  clipboardProvider: {
    readText: () => clipboard.readText(),
    writeText: (text) => clipboard.writeText(String(text ?? ""))
  },
  onUploadProgress: handleUploadProgress,
  onLinksReceived: handleLinksReceived,
  onDirectSendDispatched: (result) => {
    if (result?.ok) {
      showDesktopNotice("Smart MPC", `Mengirim ${result.count} file langsung ke HP`, "success");
    } else if (result?.error) {
      showDesktopNotice("Smart MPC - Direct Send Gagal", result.error, "error");
    }
  },
  onLocalSendClipboard: async ({ targetDeviceId }) => {
    const clip = clipboard.readText();
    if (!clip || !clip.trim()) {
      showDesktopNotice("Smart MPC", "Clipboard Windows kosong", "error");
      return { ok: false, error: "Clipboard kosong" };
    }
    const res = await dispatchTextOrLinkToPhone({
      text: clip,
      mode: "auto",
      targetDeviceId
    });
    if (res.ok) {
      const via = [res.viaLan ? "LAN" : null, res.viaCloud ? "Cloud" : null].filter(Boolean).join(" & ");
      showDesktopNotice("Smart MPC", res.mode === "link" ? `Tautan clipboard dikirim ke HP (${via})` : `Teks clipboard dikirim ke HP (${via})`, "success");
    } else {
      showDesktopNotice("Smart MPC", res.error || "Gagal mengirim clipboard", "error");
    }
    return res;
  },
  onRestartServer: () => {
    try {
      const tempDir = process.env.TEMP || app.getPath("temp");
      const batPath = join(tempDir, "smart_mpc_restart.bat");
      const vbsPath = join(tempDir, "smart_mpc_restart.vbs");
      const exeTarget = "C:\\Users\\yeryi\\AndroidStudioProjects\\Smart_MPC\\pc_app\\dist\\Smart MPC PC Server.exe";
      const batContent = `@echo off\r
setlocal\r
:: 1. Radically kill all existing processes\r
taskkill /F /IM "smart-mpc-worker.exe" >nul 2>&1\r
taskkill /F /IM "Smart MPC PC Server.exe" >nul 2>&1\r
\r
:: 2. Strict loop: wait until 100000% extinguished from memory\r
:wait_loop\r
tasklist /FI "IMAGENAME eq Smart MPC PC Server.exe" 2>nul | find /I "Smart MPC PC Server.exe" >nul\r
if "%ERRORLEVEL%"=="0" (\r
    taskkill /F /IM "Smart MPC PC Server.exe" >nul 2>&1\r
    timeout /t 1 /nobreak >nul\r
    goto wait_loop\r
)\r
\r
tasklist /FI "IMAGENAME eq smart-mpc-worker.exe" 2>nul | find /I "smart-mpc-worker.exe" >nul\r
if "%ERRORLEVEL%"=="0" (\r
    taskkill /F /IM "smart-mpc-worker.exe" >nul 2>&1\r
    timeout /t 1 /nobreak >nul\r
    goto wait_loop\r
)\r
\r
tasklist /FI "IMAGENAME eq Smart MPC PC Server.exe" 2>nul | find /I "Smart MPC PC Server.exe" >nul\r
if "%ERRORLEVEL%"=="0" goto wait_loop\r
\r
tasklist /FI "IMAGENAME eq smart-mpc-worker.exe" 2>nul | find /I "smart-mpc-worker.exe" >nul\r
if "%ERRORLEVEL%"=="0" goto wait_loop\r
\r
:: Extra buffer to ensure Windows socket and network port release\r
timeout /t 1 /nobreak >nul\r
\r
:: 3. Launch the application via Windows Explorer (interactive desktop shell)\r
explorer.exe "${exeTarget}"\r
`;
      writeFileSync(batPath, batContent);

      // Gunakan WScript.Shell dengan flag 0 (SW_HIDE) agar 100% tidak ada jendela hitam/terminal yang muncul sama sekali
      const vbsContent = `Set shell = CreateObject("WScript.Shell")\r\nshell.Run "cmd.exe /c """ & WScript.Arguments(0) & """", 0, False\r\n`;
      writeFileSync(vbsPath, vbsContent);

      const child = spawn("wscript.exe", [vbsPath, batPath], {
        detached: true,
        stdio: "ignore"
      });
      child.unref();

      setTimeout(() => {
        app.exit(0);
      }, 300);
    } catch (err) {
      console.error("[RestartServer] Error:", err);
    }
  },
  onCameraSignal: (signal) => {
    if (signal.type === "CAM_OFFER") {
      lastCameraOffer = signal;
    } else if (signal.type === "CAM_STOP" || signal.type === "CAM_DISCONNECTED") {
      lastCameraOffer = null;
    }

    if (camViewerWindow && !camViewerWindow.isDestroyed()) {
      camViewerWindow.webContents.send("cam:signal", signal);
    } else if (signal.type === "CAM_OFFER") {
      openCamViewerWindow();
    }

    if (mainWindow && !mainWindow.isDestroyed()) {
      mainWindow.webContents.send("cam:signal", signal);
    }
  },
  onUrlIntent: async ({ url, autoLaunch }) => {
    handleLinksReceived([url]);
    if (autoLaunch) {
      launchChromeDefault(url);
    }
  }
});

function readClipboardImagePayload() {
  try {
    const img = clipboard.readImage();
    if (!img || img.isEmpty()) return null;
    const size = img.getSize();
    const preview = img.resize({ height: 110 });
    return {
      width: size.width,
      height: size.height,
      previewDataUrl: preview.toDataURL()
    };
  } catch {
    return null;
  }
}

function ensureQuickPopupWindow() {
  if (quickPopupWindow && !quickPopupWindow.isDestroyed()) return quickPopupWindow;

  quickPopupWindow = new BrowserWindow({
    width: 460,
    height: 475,
    frame: false,
    resizable: false,
    alwaysOnTop: true,
    skipTaskbar: true,
    show: false,
    backgroundColor: "#101417",
    icon: iconPath,
    webPreferences: {
      preload: join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  quickPopupWindow.loadFile(join(rendererRoot, "quick-popup.html"));
  quickPopupWindow.on("hide", () => {
    scheduleQuickPopupIdleCleanup();
  });
  quickPopupWindow.on("closed", () => {
    cancelQuickPopupIdleCleanup();
    quickPopupWindow = null;
  });

  return quickPopupWindow;
}

function toggleQuickPopupWindow() {
  cancelQuickPopupIdleCleanup();
  const win = ensureQuickPopupWindow();
  if (win.isVisible()) {
    win.hide();
    return;
  }

  const clipboardImage = readClipboardImagePayload();
  const targetHeight = clipboardImage ? 560 : 475;
  win.setSize(460, targetHeight);

  const cursor = screen.getCursorScreenPoint();
  const display = screen.getDisplayNearestPoint(cursor);
  const { x, y, width, height } = display.workArea;
  win.setPosition(
    Math.round(x + (width - 460) / 2),
    Math.round(y + (height - targetHeight) / 2)
  );

  const payload = {
    state: server.state(),
    clipboardText: clipboard.readText(),
    clipboardImage
  };
  if (win.webContents.isLoading()) {
    win.webContents.once("did-finish-load", () => {
      win.webContents.send("popup:opened", payload);
      win.show();
      win.focus();
    });
  } else {
    win.webContents.send("popup:opened", payload);
    win.show();
    win.focus();
  }
}

function openCamViewerWindow() {
  if (camViewerWindow && !camViewerWindow.isDestroyed()) {
    if (camViewerWindow.isMinimized()) camViewerWindow.restore();
    camViewerWindow.show();
    camViewerWindow.focus();
    return camViewerWindow;
  }

  camViewerWindow = new BrowserWindow({
    width: 860,
    height: 640,
    minWidth: 440,
    minHeight: 320,
    title: "Smart MPC - Live Camera / CCTV",
    backgroundColor: "#0d1117",
    icon: iconPath,
    show: false,
    webPreferences: {
      preload: join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  camViewerWindow.loadFile(join(rendererRoot, "cam-viewer.html"));
  camViewerWindow.once("ready-to-show", () => {
    camViewerWindow.show();
    camViewerWindow.focus();
    if (lastCameraOffer) {
      camViewerWindow.webContents.send("cam:signal", lastCameraOffer);
    }
  });

  camViewerWindow.on("close", () => {
    try {
      server.sendCameraSignal({ type: "CAM_STOP" });
    } catch (_) {}
  });

  camViewerWindow.on("closed", () => {
    camViewerWindow = null;
  });

  return camViewerWindow;
}

function showMemoWindow(memo) {
  const win = new BrowserWindow({
    width: 440,
    height: 320,
    resizable: false,
    alwaysOnTop: true,
    center: true,
    frame: false,
    transparent: true,
    backgroundColor: "#00000000",
    icon: iconPath,
    webPreferences: {
      nodeIntegration: true,
      contextIsolation: false
    }
  });

  const formattedDate = memo.createdAt ? new Date(memo.createdAt).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" }) : "";
  const safeContent = String(memo.content ?? "")
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/\n/g, "<br>");

  const html = `
    <!doctype html>
    <html>
      <head>
        <meta charset="utf-8">
        <style>
          * { box-sizing: border-box; margin: 0; padding: 0; }
          body {
            background: #141a1f;
            color: #e8edf0;
            font-family: "Segoe UI", Arial, sans-serif;
            height: 100vh;
            display: flex;
            flex-direction: column;
            border: 1px solid #2d3b45;
            border-radius: 10px;
            overflow: hidden;
            box-shadow: 0 10px 30px rgba(0,0,0,0.7);
          }
          .header {
            display: flex;
            align-items: center;
            justify-content: space-between;
            padding: 12px 16px;
            background: #1a2228;
            border-bottom: 1px solid #253139;
            -webkit-app-region: drag;
          }
          .title-area {
            display: flex;
            align-items: center;
            gap: 8px;
          }
          .icon-memo { font-size: 16px; }
          .title {
            font-size: 13px;
            font-weight: 700;
            text-transform: uppercase;
            letter-spacing: 0.5px;
            color: #f2b56b;
          }
          .time {
            font-size: 11px;
            color: #8e9ea6;
            margin-left: 6px;
          }
          .close-btn {
            background: none;
            border: none;
            color: #8e9ea6;
            font-size: 18px;
            cursor: pointer;
            -webkit-app-region: no-drag;
            line-height: 1;
            padding: 0 4px;
          }
          .close-btn:hover { color: #fff; }
          .body {
            flex: 1;
            padding: 18px;
            overflow-y: auto;
            font-size: 15px;
            line-height: 1.6;
            color: #e8edf0;
            user-select: text;
          }
          .footer {
            padding: 12px 16px;
            background: #171e23;
            border-top: 1px solid #222d33;
            display: flex;
            justify-content: flex-end;
            gap: 10px;
          }
          .btn-done {
            background: #202b31;
            border: 1px solid #38464f;
            color: #8edfd1;
            font-weight: 600;
            font-size: 13px;
            padding: 8px 18px;
            border-radius: 6px;
            cursor: pointer;
          }
          .btn-done:hover {
            background: #26343c;
            border-color: #8edfd1;
          }
        </style>
      </head>
      <body>
        <div class="header">
          <div class="title-area">
            <span class="icon-memo">📌</span>
            <span class="title">Memo Prioritas</span>
            ${formattedDate ? '<span class="time">' + formattedDate + '</span>' : ""}
          </div>
          <button class="close-btn" onclick="window.close()">✕</button>
        </div>
        <div class="body">
          ${safeContent}
        </div>
        <div class="footer">
          <button class="btn-done" onclick="window.close()">Sudah Dibaca</button>
        </div>
      </body>
    </html>
  `;
  win.loadURL("data:text/html;charset=utf-8," + encodeURIComponent(html));
}

const firebaseSync = new FirebaseSync({
  appRoot,
  onLinks: (items) => {
    const urls = [];
    for (const item of items) {
      if (item.url) {
        urls.push(item.url);
        if (item.autoLaunch) {
          launchChromeDefault(item.url);
        }
      }
    }
    if (urls.length) {
      handleLinksReceived(urls);
    }
  },
  onClipboard: (text) => {
    if (text) {
      clipboard.writeText(String(text));
      console.log("[FirebaseSync] System clipboard updated from cloud queue.");
    }
  },
  onMemo: (memo) => {
    showMemoWindow(memo);
  }
});

let mainWindow = null;
let tray = null;
let isQuitting = false;

function startupFolderPath() {
  const appData = process.env.APPDATA;
  if (!appData) return "";
  return join(appData, "Microsoft", "Windows", "Start Menu", "Programs", "Startup");
}

function startupEntryPath() {
  const folder = startupFolderPath();
  return folder ? join(folder, "Smart MPC PC Server.vbs") : "";
}

function startupTargetPath() {
  return process.env.PORTABLE_EXECUTABLE_FILE || process.execPath;
}

function startupScript(targetPath) {
  const safeTarget = String(targetPath).replaceAll('"', '""');
  return [
    "Set shell = CreateObject(\"WScript.Shell\")",
    `shell.Run Chr(34) & "${safeTarget}" & Chr(34), 0, False`
  ].join("\r\n");
}

function disableLegacyLoginItem() {
  try {
    app.setLoginItemSettings({
      openAtLogin: false,
      path: process.execPath,
      args: []
    });
  } catch {
    // Best-effort cleanup for the previous portable-unfriendly startup method.
  }
}

function createWindow({ showOnReady = false } = {}) {
  mainWindow = new BrowserWindow({
    width: 1120,
    height: 760,
    minWidth: 920,
    minHeight: 640,
    title: "Smart MPC",
    backgroundColor: "#101417",
    icon: iconPath,
    show: false,
    webPreferences: {
      preload: join(__dirname, "preload.cjs"),
      contextIsolation: true,
      nodeIntegration: false
    }
  });

  mainWindow.loadFile(join(rendererRoot, "index.html"));
  mainWindow.once("ready-to-show", () => {
    if (showOnReady) showMainWindow();
  });
  mainWindow.on("show", () => {
    startOutboxWatcher();
    scheduleStatePush();
  });
  mainWindow.on("closed", () => {
    stopOutboxWatcher();
    if (statePushTimer) {
      clearTimeout(statePushTimer);
      statePushTimer = null;
    }
    mainWindow = null;
  });
}

function showMainWindow() {
  if (!mainWindow) {
    createWindow({ showOnReady: true });
    return;
  }
  if (mainWindow.isMinimized()) mainWindow.restore();
  mainWindow.show();
  mainWindow.focus();
}

function createTray() {
  if (tray) return;
  const icon = nativeImage.createFromPath(iconPath);
  tray = new Tray(icon);
  tray.setToolTip("Smart MPC");
  tray.on("click", showMainWindow);
  tray.on("double-click", showMainWindow);
  updateTrayMenu();
}

function startupSettings() {
  const entryPath = startupEntryPath();
  const targetPath = startupTargetPath();
  return {
    supported: process.platform === "win32",
    enabled: Boolean(entryPath && existsSync(entryPath)),
    path: targetPath,
    entry_path: entryPath,
    method: "startup_folder"
  };
}

function setStartupEnabled(enabled) {
  if (process.platform !== "win32") {
    return startupSettings();
  }

  disableLegacyLoginItem();

  const folderPath = startupFolderPath();
  const entryPath = startupEntryPath();
  if (!folderPath || !entryPath) return { ...startupSettings(), supported: false };

  if (enabled) {
    mkdirSync(folderPath, { recursive: true });
    writeFileSync(entryPath, startupScript(startupTargetPath()), "utf8");
  } else if (existsSync(entryPath)) {
    unlinkSync(entryPath);
  }

  return startupSettings();
}

function updateTrayMenu() {
  if (!tray) return;
  const running = server.running;
  tray.setContextMenu(Menu.buildFromTemplate([
    { label: "Show Smart MPC", click: showMainWindow },
    { label: "Quick Send Menu (Ctrl+Alt+Z)", click: toggleQuickPopupWindow },
    { type: "separator" },
    {
      label: running ? "Server running" : "Server stopped",
      enabled: false
    },
    {
      label: "Start Server",
      enabled: !running,
      click: async () => {
        await startServerSafely();
        updateTrayMenu();
      }
    },
    {
      label: "Stop Server",
      enabled: running,
      click: async () => {
        await server.stop();
        updateTrayMenu();
      }
    },
    { type: "separator" },
    {
      label: "Quit",
      click: () => {
        isQuitting = true;
        app.quit();
      }
    }
  ]));
}

async function startServerSafely() {
  try {
    const state = await server.start();
    updateTrayMenu();
    return state;
  } catch (error) {
    return {
      ...server.state(),
      startup_error: error.message
    };
  }
}

app.whenReady().then(async () => {
  try {
    ensureDirectSendHelperScript();
  } catch (err) {
    console.warn("[DirectSendScript] Failed to prepare script:", err.message);
  }
  await startServerSafely();
  firebaseSync.start();
  createTray();

  const shortcut = server.config.quick_popup_shortcut || "CommandOrControl+Alt+Z";
  try {
    const registered = globalShortcut.register(shortcut, toggleQuickPopupWindow);
    if (!registered) {
      console.warn(`[Shortcut] Failed to register global shortcut: ${shortcut}`);
    }
  } catch (err) {
    console.warn("[Shortcut] Error:", err.message);
  }

  app.on("activate", () => {
    showMainWindow();
  });
});

app.on("window-all-closed", (event) => {
  if (!isQuitting) {
    event.preventDefault();
  }
});

app.on("will-quit", () => {
  cancelQuickPopupIdleCleanup();
  stopOutboxWatcher();
  globalShortcut.unregisterAll();
});

app.on("before-quit", async (event) => {
  isQuitting = true;
  cancelQuickPopupIdleCleanup();
  stopOutboxWatcher();
  firebaseSync.stop();
  if (!server.running) return;
  event.preventDefault();
  await server.stop();
  app.exit(0);
});

ipcMain.handle("server:getState", () => server.state());
ipcMain.handle("server:start", async () => {
  const state = await server.start();
  updateTrayMenu();
  scheduleStatePush();
  return state;
});
ipcMain.handle("server:stop", async () => {
  const state = await server.stop();
  updateTrayMenu();
  scheduleStatePush();
  return state;
});
ipcMain.handle("server:revokeDevice", (_event, deviceId) => {
  const result = server.revokeDevice(deviceId);
  scheduleStatePush();
  return result;
});
ipcMain.handle("server:setTargetDevice", (_event, deviceId) => {
  const result = server.setTargetDevice(deviceId);
  scheduleStatePush();
  return result;
});
ipcMain.handle("server:setAutoOpenInbox", (_event, enabled) => {
  const result = server.setAutoOpenInbox(enabled);
  scheduleStatePush();
  return result;
});
ipcMain.handle("ui:consumePendingLinks", () => {
  if (!pendingLinks.length) return [];
  const items = [...pendingLinks];
  pendingLinks = [];
  savePendingLinks();
  return items;
});
ipcMain.handle("app:getStartupSettings", () => startupSettings());
ipcMain.handle("app:setStartupEnabled", (_event, enabled) => setStartupEnabled(enabled));
ipcMain.handle("app:installContextMenu", () => installWindowsContextMenu());

ipcMain.handle("ui:copy", (_event, text) => {
  clipboard.writeText(String(text ?? ""));
  return true;
});

ipcMain.handle("ui:readClipboardText", () => {
  return clipboard.readText();
});

ipcMain.handle("ui:readClipboardImage", () => {
  return readClipboardImagePayload();
});

ipcMain.handle("server:sendClipboardImage", (_event, payload) => {
  const img = clipboard.readImage();
  if (!img || img.isEmpty()) {
    return { ok: false, error: "Clipboard Windows tidak berisi gambar" };
  }
  const pngBuffer = img.toPNG();
  const now = new Date();
  const pad = (n) => String(n).padStart(2, "0");
  const stamp = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}_${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
  const res = server.directSendBuffer({
    filename: `Screenshot_${stamp}.png`,
    buffer: pngBuffer,
    targetDeviceId: payload?.targetDeviceId
  });
  if (res.ok) {
    showFloatingToast("Smart MPC", "Screenshot clipboard dikirim ke HP", "success");
  } else if (res.error) {
    showFloatingToast("Smart MPC - Gagal Kirim Gambar", res.error, "error");
  }
  return res;
});

ipcMain.handle("ui:openUrl", async (_event, url) => {
  if (url) {
    await shell.openExternal(url);
  }
  return true;
});

ipcMain.handle("ui:openInbox", async () => {
  return shell.openPath(server.config.inbox_dir);
});

ipcMain.handle("ui:openOutbox", async () => {
  return shell.openPath(server.config.outbox_dir);
});

ipcMain.handle("ui:addFilesToOutbox", async () => {
  const selection = await dialog.showOpenDialog(mainWindow, {
    title: "Add files to outbox",
    properties: ["openFile", "multiSelections"]
  });
  if (selection.canceled) return { state: server.state(), copied: [] };
  const result = server.addFilesToOutbox(selection.filePaths);
  scheduleStatePush();
  return result;
});

ipcMain.handle("server:sendLinkToPhone", async (_event, payload) => {
  const url = typeof payload === "string" ? payload : payload?.url;
  const targetDeviceId = typeof payload === "object" ? payload?.targetDeviceId : undefined;
  const res = await dispatchTextOrLinkToPhone({ text: url, mode: "link", targetDeviceId });
  if (res.ok) {
    const via = [res.viaLan ? "LAN" : null, res.viaCloud ? "Cloud" : null].filter(Boolean).join(" & ");
    showFloatingToast("Smart MPC", `Tautan dikirim ke HP (${via})`, "success");
  }
  return res;
});

ipcMain.handle("server:sendClipboardToPhone", async (_event, payload) => {
  const textVal = typeof payload === "string" ? payload : payload?.text;
  const targetDeviceId = typeof payload === "object" ? payload?.targetDeviceId : undefined;
  const res = await dispatchTextOrLinkToPhone({ text: textVal, mode: "clipboard", targetDeviceId });
  if (res.ok) {
    const via = [res.viaLan ? "LAN" : null, res.viaCloud ? "Cloud" : null].filter(Boolean).join(" & ");
    showFloatingToast("Smart MPC", `Teks dikirim ke Clipboard HP (${via})`, "success");
  }
  return res;
});

ipcMain.handle("server:pickAndDirectSendFiles", async (event, targetDeviceId) => {
  const owner = BrowserWindow.fromWebContents(event.sender) || mainWindow;
  const wasPopup = owner === quickPopupWindow;
  if (wasPopup) isPopupDialogOpen = true;
  try {
    const selection = await dialog.showOpenDialog(owner, {
      title: "Kirim file langsung ke HP",
      properties: ["openFile", "multiSelections"]
    });
    if (selection.canceled || !selection.filePaths.length) {
      return { ok: false, canceled: true };
    }
    const res = server.directSendFiles(selection.filePaths, targetDeviceId);
    if (res.ok) {
      showFloatingToast("Smart MPC", `Mengirim ${res.count} file langsung ke HP`, "success");
    } else if (res.error) {
      showFloatingToast("Smart MPC - Direct Send Gagal", res.error, "error");
    }
    return res;
  } finally {
    if (wasPopup) isPopupDialogOpen = false;
  }
});

ipcMain.handle("server:directSendFiles", (_event, payload) => {
  const res = server.directSendFiles(payload?.paths ?? [], payload?.targetDeviceId);
  if (res.ok) {
    showFloatingToast("Smart MPC", `Mengirim ${res.count} file langsung ke HP`, "success");
  } else if (res.error) {
    showFloatingToast("Smart MPC - Direct Send Gagal", res.error, "error");
  }
  return res;
});

ipcMain.handle("popup:open", () => {
  toggleQuickPopupWindow();
  return true;
});

ipcMain.handle("popup:hide", () => {
  if (quickPopupWindow && !quickPopupWindow.isDestroyed()) {
    quickPopupWindow.hide();
  }
  return true;
});

ipcMain.handle("popup:setDialogOpen", (_event, flag) => {
  isPopupDialogOpen = Boolean(flag);
  return true;
});

ipcMain.handle("cam:openViewer", () => {
  openCamViewerWindow();
  return true;
});

ipcMain.handle("cam:sendSignal", (_event, signal) => {
  try {
    server.sendCameraSignal(signal);
    return true;
  } catch (err) {
    return false;
  }
});

ipcMain.handle("cam:setAlwaysOnTop", (_event, flag) => {
  if (camViewerWindow && !camViewerWindow.isDestroyed()) {
    camViewerWindow.setAlwaysOnTop(Boolean(flag));
    return camViewerWindow.isAlwaysOnTop();
  }
  return false;
});

ipcMain.handle("cam:saveSnapshot", async (_event, base64Data) => {
  if (!base64Data) return { ok: false, error: "Snapshot kosong" };
  try {
    const rawData = String(base64Data).replace(/^data:image\/\w+;base64,/, "");
    const buffer = Buffer.from(rawData, "base64");
    const now = new Date();
    const pad = (n) => String(n).padStart(2, "0");
    const timeStr = `${now.getFullYear()}${pad(now.getMonth() + 1)}${pad(now.getDate())}_${pad(now.getHours())}${pad(now.getMinutes())}${pad(now.getSeconds())}`;
    const filename = `Cam_Snapshot_${timeStr}.png`;
    const targetPath = join(server.config.inbox_dir, filename);
    writeFileSync(targetPath, buffer);

    const image = nativeImage.createFromBuffer(buffer);
    clipboard.writeImage(image);

    return { ok: true, filename, path: targetPath };
  } catch (err) {
    return { ok: false, error: err.message };
  }
});
