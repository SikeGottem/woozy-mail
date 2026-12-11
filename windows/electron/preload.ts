/**
 * Sandboxed Electron preload script (`contextIsolation: true`, `nodeIntegration: false`,
 * `sandbox: true`). Exposes the strictly typed `window.woozy` API over `contextBridge`.
 */

import { contextBridge, ipcRenderer, type IpcRendererEvent } from 'electron';
import {
  IPC_CHANNELS,
  type JsonRpcId,
  type NativeNotificationOptions,
  type RpcCallOptions,
  type RpcIpcEnvelope,
  type SaveAttachmentInput,
  type SaveAttachmentOptions,
  type SerializedRpcError,
  type ThemeAppearanceMode,
  type TodoBarAnchor,
  type TodoBarState,
  type UpdateCheckResult,
  type UpdaterCheckOptions,
  type WindowMaterial,
  type WindowPrintOptions,
  type WoozyAppCommand,
  type WoozyBridgeEvent,
  type WoozyElectronAPI,
} from './ipcTypes';

/**
 * Builds a plain structured-cloneable rejection object instead of an `Error` instance.
 * Electron's `contextBridge` under `contextIsolation: true, sandbox: true` strips custom
 * `.code` and `.data` properties from rejected `Error` objects, whereas plain objects
 * clone across the context boundary with `code`, `message`, and `data` 100% intact.
 */
function createRpcErrorPayload(
  code: number,
  message: string,
  data?: Record<string, unknown>
): SerializedRpcError {
  const payload: SerializedRpcError = {
    name: 'WoozyRpcError',
    code,
    message,
  };
  if (data !== undefined) {
    payload.data = data;
  }
  return payload;
}

const woozyApi: WoozyElectronAPI = {
  isElectron: true,
  platformName: process.platform,

  async rpc<T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ): Promise<T> {
    const envelope = (await ipcRenderer.invoke(
      IPC_CHANNELS.BRIDGE_RPC,
      method,
      params,
      options
    )) as RpcIpcEnvelope<T>;

    if (!envelope || !envelope.ok) {
      const errObj = envelope?.error;
      return Promise.reject(
        createRpcErrorPayload(
          errObj?.code ?? -32603,
          errObj?.message ?? 'Bridge RPC call failed.',
          errObj?.data
        )
      );
    }
    return envelope.result as T;
  },

  rpcEnvelope<T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ): Promise<RpcIpcEnvelope<T>> {
    return ipcRenderer.invoke(
      IPC_CHANNELS.BRIDGE_RPC,
      method,
      params,
      options
    ) as Promise<RpcIpcEnvelope<T>>;
  },

  cancelRequest(requestId: JsonRpcId): Promise<void> {
    return ipcRenderer.invoke(IPC_CHANNELS.BRIDGE_CANCEL, requestId);
  },

  onEvent(listener: (event: WoozyBridgeEvent) => void): () => void {
    const handler = (_ipcEvent: IpcRendererEvent, payload: WoozyBridgeEvent) => {
      listener(payload);
    };
    ipcRenderer.on(IPC_CHANNELS.BRIDGE_EVENT, handler);
    return () => {
      ipcRenderer.removeListener(IPC_CHANNELS.BRIDGE_EVENT, handler);
    };
  },

  onNotification(listener: (event: WoozyBridgeEvent) => void): () => void {
    const handler = (_ipcEvent: IpcRendererEvent, payload: WoozyBridgeEvent) => {
      listener(payload);
    };
    ipcRenderer.on(IPC_CHANNELS.BRIDGE_EVENT, handler);
    return () => {
      ipcRenderer.removeListener(IPC_CHANNELS.BRIDGE_EVENT, handler);
    };
  },

  onAppCommand(listener: (command: WoozyAppCommand) => void): () => void {
    const handler = (_ipcEvent: IpcRendererEvent, command: WoozyAppCommand) => {
      listener(command);
    };
    ipcRenderer.on(IPC_CHANNELS.APP_COMMAND, handler);
    return () => {
      ipcRenderer.removeListener(IPC_CHANNELS.APP_COMMAND, handler);
    };
  },

  async openExternal(url: string): Promise<void> {
    const res = (await ipcRenderer.invoke(
      IPC_CHANNELS.PLATFORM_OPEN_EXTERNAL,
      url
    )) as { ok: boolean; error?: string };
    if (!res?.ok) {
      throw new Error(res?.error ?? 'Blocked external URL.');
    }
  },

  async revealInExplorer(localPath: string): Promise<void> {
    const res = (await ipcRenderer.invoke(
      IPC_CHANNELS.PLATFORM_REVEAL_IN_FOLDER,
      localPath
    )) as { ok: boolean; error?: string };
    if (!res?.ok) {
      throw new Error(res?.error ?? 'Could not reveal file in folder.');
    }
  },

  async windowControl(action: 'minimize' | 'maximize' | 'close'): Promise<void> {
    if (action === 'minimize') {
      await ipcRenderer.invoke(IPC_CHANNELS.WINDOW_MINIMIZE);
    } else if (action === 'maximize') {
      await ipcRenderer.invoke(IPC_CHANNELS.WINDOW_TOGGLE_MAXIMIZE);
    } else if (action === 'close') {
      await ipcRenderer.invoke(IPC_CHANNELS.WINDOW_CLOSE);
    }
  },

  windowControls: {
    minimize: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_MINIMIZE),
    maximize: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_MAXIMIZE),
    unmaximize: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_UNMAXIMIZE),
    toggleMaximize: () =>
      ipcRenderer.invoke(IPC_CHANNELS.WINDOW_TOGGLE_MAXIMIZE),
    close: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_CLOSE),
    isMaximized: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_IS_MAXIMIZED),
    onMaximizedChange(listener: (maximized: boolean) => void): () => void {
      const handler = (_event: IpcRendererEvent, maximized: boolean) => {
        listener(maximized);
      };
      ipcRenderer.on(IPC_CHANNELS.WINDOW_MAXIMIZED_CHANGED, handler);
      return () => {
        ipcRenderer.removeListener(IPC_CHANNELS.WINDOW_MAXIMIZED_CHANGED, handler);
      };
    },
    setThemeAppearance: (appearance: ThemeAppearanceMode) =>
      ipcRenderer.invoke(IPC_CHANNELS.WINDOW_SET_THEME, appearance),
    setBadgeCount: (count: number) =>
      ipcRenderer.invoke(IPC_CHANNELS.WINDOW_SET_BADGE, count),
    focusMain: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_FOCUS_MAIN),
    print: (options?: WindowPrintOptions) =>
      ipcRenderer.invoke(IPC_CHANNELS.WINDOW_PRINT, options),
    hideToTray: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_HIDE_TO_TRAY),
    quit: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_QUIT),
  },

  todoBar: {
    show: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_SHOW),
    hide: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_HIDE),
    toggle: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_TOGGLE),
    expand: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_EXPAND),
    collapse: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_COLLAPSE),
    setExpanded: (expanded: boolean) =>
      ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_SET_EXPANDED, expanded),
    isExpanded: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_IS_EXPANDED),
    setAnchor: (anchor: TodoBarAnchor) =>
      ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_SET_ANCHOR, anchor),
    setGlobalShortcut: (accelerator: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_SET_SHORTCUT, accelerator),
    getState: () => ipcRenderer.invoke(IPC_CHANNELS.TODOBAR_GET_STATE),
    onStateChange(listener: (state: TodoBarState) => void): () => void {
      const handler = (_event: IpcRendererEvent, state: TodoBarState) => {
        listener(state);
      };
      ipcRenderer.on(IPC_CHANNELS.TODOBAR_STATE_CHANGED, handler);
      return () => {
        ipcRenderer.removeListener(IPC_CHANNELS.TODOBAR_STATE_CHANGED, handler);
      };
    },
    onFocusCapture(listener: () => void): () => void {
      const handler = () => {
        listener();
      };
      ipcRenderer.on(IPC_CHANNELS.TODOBAR_FOCUS_CAPTURE, handler);
      return () => {
        ipcRenderer.removeListener(IPC_CHANNELS.TODOBAR_FOCUS_CAPTURE, handler);
      };
    },
    focusMainWindow: () => ipcRenderer.invoke(IPC_CHANNELS.WINDOW_FOCUS_MAIN),
  },

  platform: {
    getDesktopWallpaper: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_WALLPAPER),
    notify: (options: NativeNotificationOptions) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_NOTIFY, options),
    openExternal: (url: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_OPEN_EXTERNAL, url),
    pickAttachments: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_PICK_ATTACHMENTS),
    pickHomePicture: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_PICK_HOME_PICTURE),
    saveAttachment: (options: SaveAttachmentOptions) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_SAVE_ATTACHMENT, options),
    saveAllAttachments: (files: SaveAttachmentInput[]) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_SAVE_ALL_ATTACHMENTS, files),
    revealInFolder: (filePath: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_REVEAL_IN_FOLDER, filePath),
    openAttachmentSafe: (filePath: string) =>
      ipcRenderer.invoke(
        IPC_CHANNELS.PLATFORM_OPEN_ATTACHMENT_SAFE,
        filePath
      ),
    printPage: () => ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_PRINT_PAGE),
    saveAsPdf: (defaultName?: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_SAVE_PDF, defaultName),
    getPlatformInfo: () => ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_INFO),
    setLaunchAtLogin: (enabled: boolean) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_SET_LAUNCH_AT_LOGIN, enabled),
    getLaunchAtLogin: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_GET_LAUNCH_AT_LOGIN),
    applyWindowMaterial: (material: WindowMaterial) =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_APPLY_MATERIAL, material),
    getBridgeLogs: () => ipcRenderer.invoke(IPC_CHANNELS.BRIDGE_LOGS),
    getBridgeStatus: () => ipcRenderer.invoke(IPC_CHANNELS.BRIDGE_STATUS),
    restartBridge: () => ipcRenderer.invoke(IPC_CHANNELS.BRIDGE_RESTART),
    isDefaultMailtoClient: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_IS_DEFAULT_MAILTO),
    registerMailtoProtocol: () =>
      ipcRenderer.invoke(IPC_CHANNELS.PLATFORM_REGISTER_MAILTO),
    checkForUpdates: (options?: UpdaterCheckOptions) =>
      ipcRenderer.invoke(IPC_CHANNELS.UPDATER_CHECK, options),
    openUpdateDownload: (url?: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.UPDATER_OPEN_DOWNLOAD, url),
  },

  updater: {
    check: (options?: UpdaterCheckOptions) =>
      ipcRenderer.invoke(IPC_CHANNELS.UPDATER_CHECK, options),
    openDownload: (url?: string) =>
      ipcRenderer.invoke(IPC_CHANNELS.UPDATER_OPEN_DOWNLOAD, url),
    getState: () => ipcRenderer.invoke(IPC_CHANNELS.UPDATER_GET_STATE),
    setAutoCheck: (enabled: boolean) =>
      ipcRenderer.invoke(IPC_CHANNELS.UPDATER_SET_AUTO_CHECK, enabled),
    onStatusChange(listener: (state: UpdateCheckResult) => void): () => void {
      const handler = (_event: IpcRendererEvent, state: UpdateCheckResult) => {
        listener(state);
      };
      ipcRenderer.on(IPC_CHANNELS.UPDATER_STATUS_CHANGED, handler);
      return () => {
        ipcRenderer.removeListener(IPC_CHANNELS.UPDATER_STATUS_CHANGED, handler);
      };
    },
  },
};

contextBridge.exposeInMainWorld('woozy', woozyApi);
