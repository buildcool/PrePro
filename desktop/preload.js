// The only bridge between the review app and the OS: pick a folder, the path of a folder dropped on the window, reveal
// a file, and app updates. No Node in the page.
const { contextBridge, ipcRenderer, webUtils } = require("electron");

contextBridge.exposeInMainWorld("prepro", {
  isDesktop: true,
  pickFolder: () => ipcRenderer.invoke("prepro:pick-folder"),
  // Electron 32+ no longer puts a dropped file's path on the File: only the preload can ask for it
  pathForFile: (f) => {
    try {
      return webUtils.getPathForFile(f) || null;
    } catch {
      return null;
    }
  },
  reveal: (p) => ipcRenderer.invoke("prepro:reveal", String(p)),
  setTheme: (m) => ipcRenderer.invoke("prepro:theme", String(m)),
  updates: {
    get: () => ipcRenderer.invoke("prepro:update-get"),
    check: () => ipcRenderer.invoke("prepro:update-check"),
    setMode: (m) => ipcRenderer.invoke("prepro:update-mode", String(m)),
    download: () => ipcRenderer.invoke("prepro:update-download"),
    install: () => ipcRenderer.invoke("prepro:update-install"),
    openPage: () => ipcRenderer.invoke("prepro:update-page"),
    onChange: (cb) => {
      const h = (_e, s) => cb(s);
      ipcRenderer.on("prepro:update-state", h);
      return () => ipcRenderer.removeListener("prepro:update-state", h);
    },
  },
});
