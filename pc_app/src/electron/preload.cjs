const { contextBridge, ipcRenderer, webUtils } = require("electron");

contextBridge.exposeInMainWorld("smartMpc", {
  getState: () => ipcRenderer.invoke("server:getState"),
  onStateChanged: (callback) => {
    const handler = (_event, state) => callback(state);
    ipcRenderer.on("server:stateChanged", handler);
    return () => ipcRenderer.removeListener("server:stateChanged", handler);
  },
  consumePendingLinks: () => ipcRenderer.invoke("ui:consumePendingLinks"),
  startServer: () => ipcRenderer.invoke("server:start"),
  stopServer: () => ipcRenderer.invoke("server:stop"),
  revokeDevice: (deviceId) => ipcRenderer.invoke("server:revokeDevice", deviceId),
  setTargetDevice: (deviceId) => ipcRenderer.invoke("server:setTargetDevice", deviceId),
  setAutoOpenInbox: (enabled) => ipcRenderer.invoke("server:setAutoOpenInbox", enabled),
  getStartupSettings: () => ipcRenderer.invoke("app:getStartupSettings"),
  setStartupEnabled: (enabled) => ipcRenderer.invoke("app:setStartupEnabled", enabled),
  installContextMenu: () => ipcRenderer.invoke("app:installContextMenu"),
  copy: (text) => ipcRenderer.invoke("ui:copy", text),
  readClipboardText: () => ipcRenderer.invoke("ui:readClipboardText"),
  readClipboardImage: () => ipcRenderer.invoke("ui:readClipboardImage"),
  sendClipboardImageToPhone: (targetDeviceId) =>
    ipcRenderer.invoke("server:sendClipboardImage", { targetDeviceId }),
  openUrl: (url) => ipcRenderer.invoke("ui:openUrl", url),
  openInbox: () => ipcRenderer.invoke("ui:openInbox"),
  openOutbox: () => ipcRenderer.invoke("ui:openOutbox"),
  addFilesToOutbox: () => ipcRenderer.invoke("ui:addFilesToOutbox"),
  pickAndDirectSendFiles: (targetDeviceId) =>
    ipcRenderer.invoke("server:pickAndDirectSendFiles", targetDeviceId),
  directSendFiles: (paths, targetDeviceId) =>
    ipcRenderer.invoke("server:directSendFiles", { paths, targetDeviceId }),
  sendLinkToPhone: (url, targetDeviceId) =>
    ipcRenderer.invoke("server:sendLinkToPhone", { url, targetDeviceId }),
  sendClipboardToPhone: (text, targetDeviceId) =>
    ipcRenderer.invoke("server:sendClipboardToPhone", { text, targetDeviceId }),
  openQuickPopup: () => ipcRenderer.invoke("popup:open"),
  hideQuickPopup: () => ipcRenderer.invoke("popup:hide"),
  setPopupDialogOpen: (flag) => ipcRenderer.invoke("popup:setDialogOpen", Boolean(flag)),
  onPopupOpened: (callback) => {
    const handler = (_event, payload) => callback(payload);
    ipcRenderer.on("popup:opened", handler);
    return () => ipcRenderer.removeListener("popup:opened", handler);
  },
  getPathForFile: (file) => webUtils.getPathForFile(file),
  onLinksReceived: (callback) => ipcRenderer.on("links", (_event, links) => callback(links)),
  openCamViewer: () => ipcRenderer.invoke("cam:openViewer"),
  sendCamSignal: (signal) => ipcRenderer.invoke("cam:sendSignal", signal),
  onCamSignal: (callback) => {
    const handler = (_event, signal) => callback(signal);
    ipcRenderer.on("cam:signal", handler);
    return () => ipcRenderer.removeListener("cam:signal", handler);
  },
  setCamAlwaysOnTop: (flag) => ipcRenderer.invoke("cam:setAlwaysOnTop", flag),
  saveCamSnapshot: (dataUrl) => ipcRenderer.invoke("cam:saveSnapshot", dataUrl)
});
