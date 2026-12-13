const api = window.smartMpc;

const subtitle = document.querySelector("#subtitle");
const serverStatus = document.querySelector("#serverStatus");
const toggleServerButton = document.querySelector("#toggleServerButton");
const errorPanel = document.querySelector("#errorPanel");
const pcName = document.querySelector("#pcName");
const port = document.querySelector("#port");
const controlStatus = document.querySelector("#controlStatus");
const discoveryStatus = document.querySelector("#discoveryStatus");
const screenStatus = document.querySelector("#screenStatus");
const pairingToken = document.querySelector("#pairingToken");
const copyTokenButton = document.querySelector("#copyTokenButton");
const baseUrlList = document.querySelector("#baseUrlList");
const openInboxButton = document.querySelector("#openInboxButton");
const openOutboxButton = document.querySelector("#openOutboxButton");
const addOutboxFilesButton = document.querySelector("#addOutboxFilesButton");
const startupToggle = document.querySelector("#startupToggle");
const outboxFileList = document.querySelector("#outboxFileList");
const deviceList = document.querySelector("#deviceList");
const deviceCount = document.querySelector("#deviceCount");
const logList = document.querySelector("#logList");
const logCount = document.querySelector("#logCount");
const sendLinkInput = document.querySelector("#sendLinkInput");
const sendLinkButton = document.querySelector("#sendLinkButton");
const sendClipboardButton = document.querySelector("#sendClipboardButton");
const directSendFilesButton = document.querySelector("#directSendFilesButton");
const targetDeviceSelect = document.querySelector("#targetDeviceSelect");
const pasteToInputButton = document.querySelector("#pasteToInputButton");
const openQuickPopupButton = document.querySelector("#openQuickPopupButton");
const installMenuButton = document.querySelector("#installMenuButton");
const autoOpenInboxToggle = document.querySelector("#autoOpenInboxToggle");
const dashboardDropZone = document.querySelector("#dashboardDropZone");
const sendLinkFeedback = document.querySelector("#sendLinkFeedback");
const openCamViewerButton = document.querySelector("#openCamViewerButton");

let currentState = null;
let startupSettings = null;

function setText(element, value) {
  element.textContent = value == null || value === "" ? "-" : String(value);
}

function formatDate(value) {
  if (!value) return "Never";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return String(value);
  return date.toLocaleString();
}

function showError(message) {
  if (!message) {
    errorPanel.classList.add("hidden");
    errorPanel.textContent = "";
    return;
  }
  errorPanel.textContent = message;
  errorPanel.classList.remove("hidden");
}

function clearChildren(element) {
  while (element.firstChild) element.removeChild(element.firstChild);
}

function renderBaseUrls(urls) {
  clearChildren(baseUrlList);
  if (!urls?.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = "No network address detected";
    baseUrlList.append(empty);
    return;
  }

  for (const url of urls) {
    const row = document.createElement("button");
    row.className = "url-row";
    row.type = "button";
    row.textContent = url;
    row.addEventListener("click", () => api.copy(url));
    baseUrlList.append(row);
  }
}

function renderDevices(devices) {
  clearChildren(deviceList);
  deviceCount.textContent = String(devices?.length ?? 0);

  if (!devices?.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = "No trusted devices yet";
    deviceList.append(empty);
    return;
  }

  for (const device of devices) {
    const row = document.createElement("div");
    row.className = "list-row";

    const body = document.createElement("div");
    const name = document.createElement("strong");
    name.textContent = device.name || "Android device";
    const meta = document.createElement("span");
    const onlineBadge = device.online ? "Online • " : "";
    meta.textContent = `${onlineBadge}Trusted ${formatDate(device.trusted_at)} | Last seen ${formatDate(device.last_seen_at)}`;
    body.append(name, meta);

    const button = document.createElement("button");
    button.className = "danger";
    button.type = "button";
    button.textContent = "Revoke";
    button.addEventListener("click", async () => {
      currentState = await api.revokeDevice(device.id);
      render(currentState);
    });

    row.append(body, button);
    deviceList.append(row);
  }
}

function renderOutbox(files) {
  clearChildren(outboxFileList);

  if (!files?.length) {
    const empty = document.createElement("p");
    empty.className = "empty compact";
    empty.textContent = "No shared files";
    outboxFileList.append(empty);
    return;
  }

  for (const file of files) {
    const row = document.createElement("div");
    row.className = "mini-row";
    const name = document.createElement("span");
    name.textContent = file.name;
    const size = document.createElement("strong");
    size.textContent = formatBytes(file.bytes ?? 0);
    row.append(name, size);
    outboxFileList.append(row);
  }
}

function formatBytes(bytes) {
  if (bytes < 1024) return `${bytes} B`;
  const kb = bytes / 1024;
  if (kb < 1024) return `${kb.toFixed(1)} KB`;
  const mb = kb / 1024;
  if (mb < 1024) return `${mb.toFixed(1)} MB`;
  return `${(mb / 1024).toFixed(1)} GB`;
}

function renderLogs(logs) {
  clearChildren(logList);
  logCount.textContent = String(logs?.length ?? 0);

  if (!logs?.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = "No activity yet";
    logList.append(empty);
    return;
  }

  for (const log of logs) {
    const row = document.createElement("div");
    row.className = "list-row log-row";

    const type = document.createElement("strong");
    type.textContent = log.type ?? "event";
    const time = document.createElement("span");
    time.textContent = formatDate(log.time);

    row.append(type, time);
    logList.append(row);
  }
}

function render(state) {
  currentState = state;
  const running = Boolean(state?.running);

  document.body.classList.toggle("server-running", running);
  setText(subtitle, state?.app);
  serverStatus.textContent = running ? "Running" : "Stopped";
  serverStatus.className = running ? "status-pill running" : "status-pill stopped";
  toggleServerButton.textContent = running ? "Stop Server" : "Start Server";

  setText(pcName, state?.pc_name);
  setText(port, state?.port);
  setText(
    controlStatus,
    state?.control?.running ? `TCP ${state.control.port} / ${state.control.clients} client(s)` : "Stopped"
  );
  setText(
    discoveryStatus,
    state?.discovery?.running ? `UDP ${state.discovery.port}` : "Stopped"
  );
  setText(
    screenStatus,
    state?.screen?.running ? `TCP ${state.screen.port} / ${state.screen.clients} client(s)` : "Stopped"
  );
  setText(pairingToken, showToken ? state?.pairing_token : "••••••••");
  renderBaseUrls(state?.base_urls ?? []);
  renderOutbox(state?.outbox_files ?? []);
  renderDevices(state?.trusted_devices ?? []);
  renderTargetSelect(state);
  if (autoOpenInboxToggle) {
    autoOpenInboxToggle.checked = state?.auto_open_inbox !== false;
  }
  renderLogs(state?.request_log ?? []);
  showError(state?.startup_error ?? "");
}

function renderTargetSelect(state) {
  if (!targetDeviceSelect) return;
  const devices = state?.trusted_devices ?? [];
  const selectedId = state?.selected_target_device_id ?? "";
  clearChildren(targetDeviceSelect);

  const allOpt = document.createElement("option");
  allOpt.value = "";
  const onlineCount = devices.filter((d) => d.online).length;
  allOpt.textContent = `Semua Perangkat (${onlineCount} online)`;
  targetDeviceSelect.append(allOpt);

  for (const device of devices) {
    const opt = document.createElement("option");
    opt.value = device.id;
    opt.textContent = `${device.name || "Android device"} (${device.online ? "Online" : "Offline"})`;
    targetDeviceSelect.append(opt);
  }

  targetDeviceSelect.value = devices.some((d) => d.id === selectedId) ? selectedId : "";
}

let showToken = false;
const toggleTokenButton = document.querySelector("#toggleTokenButton");
const tokenEyeIcon = document.querySelector("#tokenEyeIcon");
if (toggleTokenButton) {
  toggleTokenButton.addEventListener("click", () => {
    showToken = !showToken;
    if (tokenEyeIcon) {
      tokenEyeIcon.innerHTML = showToken
        ? '<path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/><line x1="1" y1="1" x2="23" y2="23"/>'
        : '<path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z"/><circle cx="12" cy="12" r="3"/>';
    }
    if (currentState) render(currentState);
  });
}

function renderStartup(settings) {
  startupSettings = settings;
  startupToggle.checked = Boolean(settings?.enabled);
  startupToggle.disabled = !settings?.supported;
  startupToggle.closest(".toggle-row")?.classList.toggle("disabled", !settings?.supported);
}

async function refresh() {
  try {
    render(await api.getState());
    renderStartup(await api.getStartupSettings());
  } catch (error) {
    showError(error.message);
  }
}

toggleServerButton.addEventListener("click", async () => {
  toggleServerButton.disabled = true;
  try {
    const next = currentState?.running ? await api.stopServer() : await api.startServer();
    render(next);
  } catch (error) {
    showError(error.message);
  } finally {
    toggleServerButton.disabled = false;
  }
});

copyTokenButton.addEventListener("click", () => api.copy(currentState?.pairing_token ?? ""));
openInboxButton.addEventListener("click", () => api.openInbox());
openOutboxButton.addEventListener("click", () => api.openOutbox());
addOutboxFilesButton.addEventListener("click", async () => {
  const result = await api.addFilesToOutbox();
  render(result.state);
});
if (openCamViewerButton) {
  openCamViewerButton.addEventListener("click", () => api.openCamViewer());
}

startupToggle.addEventListener("change", async () => {
  startupToggle.disabled = true;
  try {
    renderStartup(await api.setStartupEnabled(startupToggle.checked));
  } catch (error) {
    startupToggle.checked = Boolean(startupSettings?.enabled);
    showError(error.message);
  } finally {
    startupToggle.disabled = !startupSettings?.supported;
  }
});

const linkList = document.querySelector("#linkList");
const clearLinksButton = document.querySelector("#clearLinksButton");

let savedLinks = [];

function formatLinkTimestamp(value) {
  if (!value) return "";
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  const now = new Date();
  const timeStr = date.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  if (date.toDateString() === now.toDateString()) {
    return `Hari ini, ${timeStr}`;
  }
  const dateStr = date.toLocaleDateString([], { day: "numeric", month: "short" });
  return `${dateStr}, ${timeStr}`;
}

function normalizeLinkItem(item) {
  if (typeof item === "string") {
    return {
      id: "lnk_" + Math.random().toString(36).slice(2, 9),
      url: item,
      opened: false,
      copied: false,
      createdAt: Date.now()
    };
  }
  return {
    id: item.id || ("lnk_" + Math.random().toString(36).slice(2, 9)),
    url: item.url || "",
    opened: Boolean(item.opened),
    copied: Boolean(item.copied),
    createdAt: item.createdAt || Date.now()
  };
}

function loadLinks() {
  try {
    const raw = JSON.parse(localStorage.getItem("smart_mpc_links") || "[]");
    savedLinks = Array.isArray(raw) ? raw.map(normalizeLinkItem) : [];
  } catch {
    savedLinks = [];
  }
  renderLinks();
}

function saveLinks() {
  localStorage.setItem("smart_mpc_links", JSON.stringify(savedLinks));
}

function renderLinks() {
  clearChildren(linkList);
  
  if (!savedLinks?.length) {
    const empty = document.createElement("p");
    empty.className = "empty";
    empty.textContent = "No links yet";
    linkList.append(empty);
    return;
  }

  for (const item of savedLinks) {
    const row = document.createElement("div");
    row.className = "link-row";
    if (item.opened) row.classList.add("opened");
    if (item.copied) row.classList.add("copied");

    const content = document.createElement("div");
    content.className = "link-content";

    const text = document.createElement("strong");
    text.className = "link-url";
    text.textContent = item.url;
    text.title = item.url + (item.opened ? " (Sudah dibuka)" : "");
    text.addEventListener("click", () => {
      api.openUrl(item.url);
      item.opened = true;
      saveLinks();
      renderLinks();
    });

    const badges = document.createElement("div");
    badges.className = "link-badges";

    if (!item.opened && !item.copied) {
      const badgeNew = document.createElement("span");
      badgeNew.className = "link-badge badge-new";
      badgeNew.textContent = "Baru";
      badges.append(badgeNew);
    } else {
      if (item.opened) {
        const badgeOpened = document.createElement("span");
        badgeOpened.className = "link-badge badge-opened";
        badgeOpened.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="width:10px;height:10px;"><polyline points="20 6 9 17 4 12"/></svg> Dibuka';
        badges.append(badgeOpened);
      }
      if (item.copied) {
        const badgeCopied = document.createElement("span");
        badgeCopied.className = "link-badge badge-copied";
        badgeCopied.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round" style="width:10px;height:10px;"><polyline points="20 6 9 17 4 12"/></svg> Disalin';
        badges.append(badgeCopied);
      }
    }

    if (item.createdAt) {
      const timeSpan = document.createElement("span");
      timeSpan.className = "link-time";
      timeSpan.textContent = formatLinkTimestamp(item.createdAt);
      timeSpan.title = new Date(item.createdAt).toLocaleString();
      badges.append(timeSpan);
    }

    content.append(text, badges);

    const actions = document.createElement("div");
    actions.className = "link-actions";

    const copyBtn = document.createElement("button");
    copyBtn.type = "button";
    copyBtn.className = "icon-button" + (item.copied ? " is-active" : "");
    copyBtn.title = item.copied ? "Disalin (klik untuk salin lagi)" : "Copy";
    copyBtn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect x="9" y="9" width="13" height="13" rx="2" ry="2"></rect><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"></path></svg>';
    copyBtn.addEventListener("click", () => {
      api.copy(item.url);
      item.copied = true;
      saveLinks();
      renderLinks();
    });

    const openBtn = document.createElement("button");
    openBtn.type = "button";
    openBtn.className = "icon-button" + (item.opened ? " is-active" : "");
    openBtn.title = item.opened ? "Sudah dibuka (klik untuk buka lagi)" : "Open in Browser";
    openBtn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"></circle><line x1="2" y1="12" x2="22" y2="12"></line><path d="M12 2a15.3 15.3 0 0 1 4 10 15.3 15.3 0 0 1-4 10 15.3 15.3 0 0 1-4-10 15.3 15.3 0 0 1 4-10z"></path></svg>';
    openBtn.addEventListener("click", () => {
      api.openUrl(item.url);
      item.opened = true;
      saveLinks();
      renderLinks();
    });

    const deleteBtn = document.createElement("button");
    deleteBtn.type = "button";
    deleteBtn.className = "icon-button danger";
    deleteBtn.title = "Delete";
    deleteBtn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"></polyline><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"></path></svg>';
    deleteBtn.addEventListener("click", () => {
      savedLinks = savedLinks.filter(l => l.id !== item.id);
      saveLinks();
      renderLinks();
    });

    actions.append(copyBtn, openBtn, deleteBtn);
    row.append(content, actions);
    linkList.prepend(row);
  }
}

api.onLinksReceived((links) => {
  if (Array.isArray(links)) {
    for (const link of links) {
      if (typeof link === "string" && link.trim()) {
        savedLinks.push(normalizeLinkItem(link.trim()));
      }
    }
    saveLinks();
    renderLinks();
  }
});

clearLinksButton.addEventListener("click", () => {
  savedLinks = [];
  saveLinks();
  renderLinks();
});

let sendLinkTimeout = null;

function showSendLinkFeedback(text, type = "success") {
  if (!sendLinkFeedback) return;
  if (sendLinkTimeout) clearTimeout(sendLinkTimeout);
  sendLinkFeedback.textContent = text;
  sendLinkFeedback.className = `send-link-feedback ${type}`;
  sendLinkTimeout = setTimeout(() => {
    sendLinkFeedback.className = "send-link-feedback hidden";
    sendLinkFeedback.textContent = "";
  }, 4000);
}

async function handleSendLink() {
  if (!sendLinkInput || !sendLinkButton) return;
  const url = sendLinkInput.value.trim();
  if (!url) {
    showSendLinkFeedback("Tautan tidak boleh kosong", "error");
    sendLinkInput.focus();
    return;
  }

  sendLinkButton.disabled = true;
  sendLinkButton.textContent = "Mengirim...";

  try {
    const targetId = targetDeviceSelect?.value ?? "";
    const res = await api.sendLinkToPhone(url, targetId);
    if (res?.ok) {
      sendLinkInput.value = "";
      const via = [res.viaLan ? "LAN" : null, res.viaCloud ? "Cloud" : null].filter(Boolean).join(" & ");
      showSendLinkFeedback(`✓ Tautan berhasil dikirim ke HP (${via})`, "success");
    } else {
      showSendLinkFeedback(res?.error || "Gagal mengirim tautan", "error");
    }
  } catch (err) {
    showSendLinkFeedback("Error: " + (err.message || err), "error");
  } finally {
    sendLinkButton.disabled = false;
    sendLinkButton.textContent = "Kirim Tautan ke HP";
  }
}

async function handleSendClipboard() {
  if (!sendLinkInput || !sendClipboardButton) return;
  const text = sendLinkInput.value;
  if (!text.trim()) {
    showSendLinkFeedback("Teks tidak boleh kosong", "error");
    sendLinkInput.focus();
    return;
  }

  sendClipboardButton.disabled = true;
  sendClipboardButton.textContent = "Mengirim...";

  try {
    const targetId = targetDeviceSelect?.value ?? "";
    const res = await api.sendClipboardToPhone(text, targetId);
    if (res?.ok) {
      sendLinkInput.value = "";
      const via = [res.viaLan ? "LAN" : null, res.viaCloud ? "Cloud" : null].filter(Boolean).join(" & ");
      showSendLinkFeedback(`✓ Teks dikirim ke Clipboard HP (${via})`, "success");
    } else {
      showSendLinkFeedback(res?.error || "Gagal mengirim teks", "error");
    }
  } catch (err) {
    showSendLinkFeedback("Error: " + (err.message || err), "error");
  } finally {
    sendClipboardButton.disabled = false;
    sendClipboardButton.textContent = "Kirim ke Clipboard HP";
  }
}

if (targetDeviceSelect) {
  targetDeviceSelect.addEventListener("change", async () => {
    currentState = await api.setTargetDevice(targetDeviceSelect.value);
    render(currentState);
  });
}

if (pasteToInputButton && sendLinkInput) {
  pasteToInputButton.addEventListener("click", async () => {
    const text = await api.readClipboardText();
    sendLinkInput.value = text || "";
    sendLinkInput.focus();
  });
}

if (openQuickPopupButton) {
  openQuickPopupButton.addEventListener("click", () => api.openQuickPopup());
}

if (sendClipboardButton) {
  sendClipboardButton.addEventListener("click", handleSendClipboard);
}

if (directSendFilesButton) {
  directSendFilesButton.addEventListener("click", async () => {
    directSendFilesButton.disabled = true;
    try {
      const res = await api.pickAndDirectSendFiles(targetDeviceSelect?.value ?? "");
      if (res?.canceled) return;
      if (res?.ok) {
        showSendLinkFeedback(`✓ Mengirim ${res.count} file langsung ke HP`, "success");
      } else {
        showSendLinkFeedback(res?.error || "Gagal mengirim file", "error");
      }
    } catch (err) {
      showSendLinkFeedback("Error: " + (err.message || err), "error");
    } finally {
      directSendFilesButton.disabled = false;
    }
  });
}

if (autoOpenInboxToggle) {
  autoOpenInboxToggle.addEventListener("change", async () => {
    currentState = await api.setAutoOpenInbox(autoOpenInboxToggle.checked);
    render(currentState);
  });
}

if (installMenuButton) {
  installMenuButton.addEventListener("click", async () => {
    installMenuButton.disabled = true;
    try {
      const res = await api.installContextMenu();
      installMenuButton.textContent = res?.ok ? "✓ Menu Terpasang!" : "Gagal pasang menu";
      setTimeout(() => {
        installMenuButton.textContent = "Pasang Klik-Kanan";
      }, 2500);
    } catch (err) {
      installMenuButton.textContent = "Error: " + err.message;
    } finally {
      installMenuButton.disabled = false;
    }
  });
}

if (dashboardDropZone) {
  const hasFiles = (e) => Boolean(e.dataTransfer?.types && [...e.dataTransfer.types].includes("Files"));
  dashboardDropZone.addEventListener("dragover", (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault();
    dashboardDropZone.classList.add("drag-over");
  });
  dashboardDropZone.addEventListener("dragleave", () => {
    dashboardDropZone.classList.remove("drag-over");
  });
  dashboardDropZone.addEventListener("drop", async (e) => {
    if (!hasFiles(e)) return;
    e.preventDefault();
    dashboardDropZone.classList.remove("drag-over");
    const files = [...(e.dataTransfer?.files ?? [])];
    const paths = files.map((file) => api.getPathForFile(file)).filter(Boolean);
    if (!paths.length) return;
    try {
      const res = await api.directSendFiles(paths, targetDeviceSelect?.value ?? "");
      if (res?.ok) {
        showSendLinkFeedback(`✓ Mengirim ${res.count} file langsung ke HP`, "success");
      } else {
        showSendLinkFeedback(res?.error || "Gagal mengirim file", "error");
      }
    } catch (err) {
      showSendLinkFeedback("Error: " + (err.message || err), "error");
    }
  });
}

if (sendLinkButton && sendLinkInput) {
  sendLinkButton.addEventListener("click", handleSendLink);
  sendLinkInput.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && e.ctrlKey) {
      e.preventDefault();
      handleSendClipboard();
    }
  });
}

async function initLinks() {
  loadLinks();
  if (typeof api.consumePendingLinks === "function") {
    try {
      const pending = await api.consumePendingLinks();
      if (Array.isArray(pending) && pending.length) {
        for (const link of pending) {
          if (typeof link === "string" && link.trim()) {
            savedLinks.push(normalizeLinkItem(link.trim()));
          }
        }
        saveLinks();
        renderLinks();
      }
    } catch {
      // Ignore pending links fetch errors.
    }
  }
}

initLinks();
refresh();
const unsubscribeState = typeof api.onStateChanged === "function"
  ? api.onStateChanged((state) => {
      if (!document.hidden && state) render(state);
    })
  : null;
document.addEventListener("visibilitychange", () => {
  if (!document.hidden) refresh();
});
window.addEventListener("focus", () => {
  refresh();
});
window.addEventListener("beforeunload", () => {
  if (unsubscribeState) unsubscribeState();
});
