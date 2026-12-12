const api = window.smartMpc;

const targetSelect = document.querySelector("#targetSelect");
const quickText = document.querySelector("#quickText");
const pasteBtn = document.querySelector("#pasteBtn");
const clearBtn = document.querySelector("#clearBtn");
const sendClipboardBtn = document.querySelector("#sendClipboardBtn");
const sendLinkBtn = document.querySelector("#sendLinkBtn");
const sendFilesBtn = document.querySelector("#sendFilesBtn");
const imagePreviewCard = document.querySelector("#imagePreviewCard");
const imagePreviewThumb = document.querySelector("#imagePreviewThumb");
const imagePreviewSize = document.querySelector("#imagePreviewSize");
const sendImageBtn = document.querySelector("#sendImageBtn");
const dropZone = document.querySelector("#dropZone");
const closeBtn = document.querySelector("#closeBtn");
const feedback = document.querySelector("#feedback");

let hideFeedbackTimer = null;

function showFeedback(message, type = "success") {
  if (hideFeedbackTimer) clearTimeout(hideFeedbackTimer);
  feedback.textContent = message;
  feedback.className = `feedback ${type}`;
  hideFeedbackTimer = setTimeout(() => {
    feedback.className = "feedback hidden";
    feedback.textContent = "";
  }, 3500);
}

function populateTargets(state) {
  const devices = state?.trusted_devices ?? [];
  const selectedId = state?.selected_target_device_id ?? "";
  targetSelect.innerHTML = "";

  const allOpt = document.createElement("option");
  allOpt.value = "";
  allOpt.textContent = `Semua Perangkat (${devices.filter((d) => d.online).length} online)`;
  targetSelect.append(allOpt);

  for (const device of devices) {
    const opt = document.createElement("option");
    opt.value = device.id;
    const statusLabel = device.online ? "Online" : "Offline";
    opt.textContent = `${device.name || "Android device"} (${statusLabel})`;
    targetSelect.append(opt);
  }

  targetSelect.value = devices.some((d) => d.id === selectedId) ? selectedId : "";
}

function syncFromOpenPayload(payload) {
  populateTargets(payload?.state);
  const clip = String(payload?.clipboardText ?? "");
  quickText.value = clip;
  quickText.focus();
  if (clip) quickText.select();

  const img = payload?.clipboardImage;
  if (img && img.previewDataUrl) {
    imagePreviewThumb.src = img.previewDataUrl;
    imagePreviewSize.textContent = `${img.width} × ${img.height} px`;
    imagePreviewCard.classList.remove("hidden");
  } else {
    imagePreviewThumb.removeAttribute("src");
    imagePreviewCard.classList.add("hidden");
  }

  feedback.className = "feedback hidden";
  feedback.textContent = "";
}

targetSelect.addEventListener("change", async () => {
  try {
    await api.setTargetDevice(targetSelect.value);
  } catch (err) {
    showFeedback(err.message || "Gagal memilih perangkat", "error");
  }
});

pasteBtn.addEventListener("click", async () => {
  const clip = await api.readClipboardText();
  quickText.value = clip || "";
  quickText.focus();
});

clearBtn.addEventListener("click", () => {
  quickText.value = "";
  quickText.focus();
});

async function handleSendClipboard() {
  const text = quickText.value;
  if (!text.trim()) {
    showFeedback("Teks tidak boleh kosong", "error");
    quickText.focus();
    return;
  }

  sendClipboardBtn.disabled = true;
  try {
    const res = await api.sendClipboardToPhone(text, targetSelect.value);
    if (res?.ok) {
      api.hideQuickPopup();
    } else {
      showFeedback(res?.error || "Gagal mengirim teks", "error");
    }
  } catch (err) {
    showFeedback(err.message || "Gagal mengirim teks", "error");
  } finally {
    sendClipboardBtn.disabled = false;
  }
}

async function handleSendLink() {
  const url = quickText.value.trim();
  if (!url) {
    showFeedback("Tautan tidak boleh kosong", "error");
    quickText.focus();
    return;
  }

  sendLinkBtn.disabled = true;
  try {
    const res = await api.sendLinkToPhone(url, targetSelect.value);
    if (res?.ok) {
      api.hideQuickPopup();
    } else {
      showFeedback(res?.error || "Gagal mengirim tautan", "error");
    }
  } catch (err) {
    showFeedback(err.message || "Gagal mengirim tautan", "error");
  } finally {
    sendLinkBtn.disabled = false;
  }
}

sendClipboardBtn.addEventListener("click", handleSendClipboard);
sendLinkBtn.addEventListener("click", handleSendLink);

if (sendImageBtn) {
  sendImageBtn.addEventListener("click", async () => {
    sendImageBtn.disabled = true;
    try {
      const res = await api.sendClipboardImageToPhone(targetSelect.value);
      if (res?.ok) {
        api.hideQuickPopup();
      } else {
        showFeedback(res?.error || "Gagal mengirim gambar clipboard", "error");
      }
    } catch (err) {
      showFeedback(err.message || "Gagal mengirim gambar clipboard", "error");
    } finally {
      sendImageBtn.disabled = false;
    }
  });
}

sendFilesBtn.addEventListener("click", async () => {
  sendFilesBtn.disabled = true;
  try {
    await api.setPopupDialogOpen(true);
    const res = await api.pickAndDirectSendFiles(targetSelect.value);
    if (res?.canceled) return;
    if (res?.ok) {
      api.hideQuickPopup();
    } else {
      showFeedback(res?.error || "Gagal mengirim file", "error");
    }
  } catch (err) {
    showFeedback(err.message || "Gagal mengirim file", "error");
  } finally {
    await api.setPopupDialogOpen(false);
    sendFilesBtn.disabled = false;
  }
});

function hasFilesInDrag(event) {
  const types = event.dataTransfer?.types;
  return Boolean(types && [...types].includes("Files"));
}

async function handleDroppedFiles(event) {
  if (!hasFilesInDrag(event)) return;
  event.preventDefault();
  event.stopPropagation();
  dropZone.classList.remove("drag-over");

  const files = [...(event.dataTransfer?.files ?? [])];
  const paths = files.map((file) => api.getPathForFile(file)).filter(Boolean);
  if (!paths.length) return;

  try {
    const res = await api.directSendFiles(paths, targetSelect.value);
    if (res?.ok) {
      api.hideQuickPopup();
    } else {
      showFeedback(res?.error || "Gagal mengirim file", "error");
    }
  } catch (err) {
    showFeedback(err.message || "Gagal mengirim file", "error");
  }
}

window.addEventListener("dragover", (event) => {
  if (!hasFilesInDrag(event)) return;
  event.preventDefault();
  event.stopPropagation();
  dropZone.classList.add("drag-over");
}, true);

window.addEventListener("dragleave", (event) => {
  if (event.relatedTarget == null) {
    dropZone.classList.remove("drag-over");
  }
}, true);

window.addEventListener("drop", (event) => {
  void handleDroppedFiles(event);
}, true);

closeBtn.addEventListener("click", () => api.hideQuickPopup());

window.addEventListener("keydown", (event) => {
  if (event.key === "Escape") {
    api.hideQuickPopup();
  } else if (event.key === "Enter" && event.ctrlKey) {
    event.preventDefault();
    handleSendClipboard();
  }
});

api.onPopupOpened((payload) => {
  syncFromOpenPayload(payload);
});

api.getState().then(async (state) => {
  const [clipboardText, clipboardImage] = await Promise.all([
    api.readClipboardText(),
    api.readClipboardImage()
  ]);
  syncFromOpenPayload({ state, clipboardText, clipboardImage });
}).catch(() => {});
