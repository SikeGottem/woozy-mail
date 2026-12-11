/**
 * Shared IPC channel names and TypeScript API contracts shared across
 * Electron main, preload, and renderer processes.
 */

export type JsonRpcId = number | string;

export interface JsonRpcRequest {
  jsonrpc: '2.0';
  id?: JsonRpcId;
  method: string;
  params?: Record<string, unknown>;
}

export interface JsonRpcErrorObject {
  code: number;
  message: string;
  data?: Record<string, unknown>;
}

export interface JsonRpcResponse<T = unknown> {
  jsonrpc: '2.0';
  id: JsonRpcId | null;
  result?: T;
  error?: JsonRpcErrorObject;
}

export interface JsonRpcNotification {
  jsonrpc: '2.0';
  method: string;
  params?: Record<string, unknown>;
}

export interface WoozyBridgeEvent {
  method: string;
  params?: Record<string, unknown>;
}

export interface RpcCallOptions {
  timeoutMs?: number;
  /** Optional renderer-chosen cancellation token mapped to the internal JSON-RPC request ID. */
  requestId?: JsonRpcId;
}

export interface SerializedRpcError {
  name: 'WoozyRpcError';
  code: number;
  message: string;
  data?: Record<string, unknown>;
}

export interface RpcIpcEnvelope<T = unknown> {
  ok: boolean;
  result?: T;
  error?: JsonRpcErrorObject;
}

export type BridgeConnectionState =
  | 'starting'
  | 'ready'
  | 'fallback'
  | 'crashed'
  | 'stopped';

export interface BridgeStatusInfo {
  state: BridgeConnectionState;
  mode: 'demo' | 'live' | 'fallback';
  binaryPath: string | null;
  pid: number | null;
  reason?: string;
  restartCount: number;
  nextRestartMs?: number | null;
  updatedAt: string;
}

export interface WindowPrintOptions {
  silent?: boolean;
  printBackground?: boolean;
}

export interface MailtoPayload {
  to: string[];
  cc: string[];
  bcc: string[];
  subject: string;
  body: string;
  rawUrl: string;
}

export type UpdateChannel = 'stable' | 'prerelease';

export type UpdateCheckStatus =
  | 'idle'
  | 'checking'
  | 'available'
  | 'up-to-date'
  | 'disabled'
  | 'error';

export interface UpdateReleaseInfo {
  version: string;
  tagName: string;
  name: string;
  prerelease: boolean;
  publishedAt: string | null;
  releaseNotes: string;
  releaseUrl: string;
  downloadUrl: string;
  assetName: string;
  assetSize: number | null;
}

export type UpdateCheckResult = {
  status: UpdateCheckStatus;
  currentVersion: string;
  channel: UpdateChannel;
  available: boolean;
  latestVersion: string | null;
  release: UpdateReleaseInfo | null;
  checkedAt: string | null;
  autoCheckEnabled: boolean;
  error?: string;
};

export interface UpdaterCheckOptions {
  channel?: UpdateChannel;
  userInitiated?: boolean;
}

export type ThemeAppearanceMode = 'system' | 'light' | 'dark';

export type WindowMaterial = 'mica' | 'acrylic' | 'tabbed' | 'auto' | 'none';

export type TodoBarAnchor =
  | 'top-center'
  | 'top-right'
  | 'top-left'
  | 'bottom-right'
  | 'bottom-left';

export interface TodoBarState {
  visible: boolean;
  expanded: boolean;
  anchor: TodoBarAnchor;
  shortcut: string;
  shortcutRegistered: boolean;
  shortcutConflict: boolean;
  bounds: { x: number; y: number; width: number; height: number };
}

export interface DesktopWallpaperResult {
  path: string;
  dataUrl: string;
  mimeType: string;
}

export interface NativeNotificationOptions {
  title: string;
  body: string;
  subtitle?: string;
  silent?: boolean;
  action?: {
    type: 'open-thread' | 'open-event' | 'focus-mail' | 'open-external';
    threadKey?: string;
    eventId?: string;
    url?: string;
  };
}

export interface PickedAttachment {
  path: string;
  name: string;
  size: number;
}

export interface PickedPictureResult {
  path: string;
  name: string;
  dataUrl: string;
  mimeType: string;
}

export interface SaveAttachmentInput {
  defaultName: string;
  sourcePath: string;
}

export interface SaveAttachmentOptions extends SaveAttachmentInput {}

export interface SaveAttachmentResult {
  ok: boolean;
  cancelled?: boolean;
  savedPath?: string;
  quarantined?: boolean;
  error?: string;
}

export interface SaveAllAttachmentsResult {
  ok: boolean;
  cancelled?: boolean;
  folderPath?: string;
  savedPaths: string[];
  error?: string;
}

export interface OpenAttachmentResult {
  ok: boolean;
  blockedExecutable?: boolean;
  error?: string;
}

export interface PlatformInfo {
  platform: string;
  arch: string;
  osRelease: string;
  electronVersion: string;
  appVersion: string;
  isPackaged: boolean;
  isDemoFlag: boolean;
  supportsMica: boolean;
}

export type WoozyAppCommand =
  | { type: 'open-thread'; threadKey: string }
  | { type: 'open-event'; eventId: string }
  | { type: 'new-email' }
  | { type: 'new-event' }
  | { type: 'compose-mailto'; mailto: MailtoPayload }
  | { type: 'open-settings' }
  | { type: 'check-for-updates' }
  | { type: 'update-available'; release: UpdateReleaseInfo }
  | { type: 'refresh' }
  | { type: 'power-suspend' }
  | { type: 'power-resume' };

export const IPC_CHANNELS = {
  // JSON-RPC bridge
  BRIDGE_RPC: 'woozy:bridge:rpc',
  BRIDGE_CANCEL: 'woozy:bridge:cancel',
  BRIDGE_STATUS: 'woozy:bridge:status',
  BRIDGE_LOGS: 'woozy:bridge:logs',
  BRIDGE_RESTART: 'woozy:bridge:restart',
  BRIDGE_EVENT: 'woozy:bridge:event',

  // App commands from tray, notifications, or power monitor
  APP_COMMAND: 'woozy:app:command',

  // Main window controls
  WINDOW_MINIMIZE: 'woozy:window:minimize',
  WINDOW_MAXIMIZE: 'woozy:window:maximize',
  WINDOW_UNMAXIMIZE: 'woozy:window:unmaximize',
  WINDOW_TOGGLE_MAXIMIZE: 'woozy:window:toggle-maximize',
  WINDOW_CLOSE: 'woozy:window:close',
  WINDOW_IS_MAXIMIZED: 'woozy:window:is-maximized',
  WINDOW_MAXIMIZED_CHANGED: 'woozy:window:maximized-changed',
  WINDOW_SET_THEME: 'woozy:window:set-theme',
  WINDOW_SET_BADGE: 'woozy:window:set-badge',
  WINDOW_FOCUS_MAIN: 'woozy:window:focus-main',
  WINDOW_PRINT: 'window:print',
  WINDOW_HIDE_TO_TRAY: 'woozy:window:hide-to-tray',
  WINDOW_QUIT: 'woozy:window:quit',

  // Floating To-Do Bar controls
  TODOBAR_SHOW: 'woozy:todobar:show',
  TODOBAR_HIDE: 'woozy:todobar:hide',
  TODOBAR_TOGGLE: 'woozy:todobar:toggle',
  TODOBAR_EXPAND: 'woozy:todobar:expand',
  TODOBAR_COLLAPSE: 'woozy:todobar:collapse',
  TODOBAR_SET_EXPANDED: 'woozy:todobar:set-expanded',
  TODOBAR_IS_EXPANDED: 'woozy:todobar:is-expanded',
  TODOBAR_SET_ANCHOR: 'woozy:todobar:set-anchor',
  TODOBAR_SET_SHORTCUT: 'woozy:todobar:set-shortcut',
  TODOBAR_GET_STATE: 'woozy:todobar:get-state',
  TODOBAR_STATE_CHANGED: 'woozy:todobar:state-changed',
  TODOBAR_FOCUS_CAPTURE: 'woozy:todobar:focus-capture',

  // Platform native integrations
  PLATFORM_WALLPAPER: 'woozy:platform:wallpaper',
  PLATFORM_NOTIFY: 'woozy:platform:notify',
  PLATFORM_OPEN_EXTERNAL: 'woozy:platform:open-external',
  PLATFORM_PICK_ATTACHMENTS: 'woozy:platform:pick-attachments',
  PLATFORM_PICK_HOME_PICTURE: 'woozy:platform:pick-home-picture',
  PLATFORM_SAVE_ATTACHMENT: 'woozy:platform:save-attachment',
  PLATFORM_SAVE_ALL_ATTACHMENTS: 'woozy:platform:save-all-attachments',
  PLATFORM_REVEAL_IN_FOLDER: 'woozy:platform:reveal-in-folder',
  PLATFORM_OPEN_ATTACHMENT_SAFE: 'woozy:platform:open-attachment-safe',
  PLATFORM_PRINT_PAGE: 'woozy:platform:print-page',
  PLATFORM_SAVE_PDF: 'woozy:platform:save-pdf',
  PLATFORM_INFO: 'woozy:platform:info',
  PLATFORM_SET_LAUNCH_AT_LOGIN: 'woozy:platform:set-launch-at-login',
  PLATFORM_GET_LAUNCH_AT_LOGIN: 'woozy:platform:get-launch-at-login',
  PLATFORM_APPLY_MATERIAL: 'woozy:platform:apply-material',
  PLATFORM_IS_DEFAULT_MAILTO: 'woozy:platform:is-default-mailto',
  PLATFORM_REGISTER_MAILTO: 'woozy:platform:register-mailto',

  // Windows GitHub Release updater (zero unverified auto-exec)
  UPDATER_CHECK: 'updater:check',
  UPDATER_OPEN_DOWNLOAD: 'updater:open-download',
  UPDATER_GET_STATE: 'updater:get-state',
  UPDATER_SET_AUTO_CHECK: 'updater:set-auto-check',
  UPDATER_STATUS_CHANGED: 'updater:status-changed',
} as const;

export interface WoozyWindowControlsAPI {
  minimize: () => Promise<void>;
  maximize: () => Promise<void>;
  unmaximize: () => Promise<void>;
  toggleMaximize: () => Promise<boolean>;
  close: () => Promise<void>;
  isMaximized: () => Promise<boolean>;
  onMaximizedChange: (listener: (maximized: boolean) => void) => () => void;
  setThemeAppearance: (appearance: ThemeAppearanceMode) => Promise<void>;
  setBadgeCount: (count: number) => Promise<void>;
  focusMain?: () => Promise<void>;
  print?: (options?: WindowPrintOptions) => Promise<{ ok: boolean; error?: string }>;
  hideToTray?: () => Promise<void>;
  quit?: () => Promise<void>;
}

export interface WoozyUpdaterAPI {
  check: (options?: UpdaterCheckOptions) => Promise<UpdateCheckResult>;
  openDownload: (url?: string) => Promise<{ ok: boolean; error?: string }>;
  getState: () => Promise<UpdateCheckResult>;
  setAutoCheck: (enabled: boolean) => Promise<{ enabled: boolean }>;
  onStatusChange: (listener: (state: UpdateCheckResult) => void) => () => void;
}

export interface WoozyTodoBarAPI {
  show: () => Promise<TodoBarState>;
  hide: () => Promise<TodoBarState>;
  toggle: () => Promise<TodoBarState>;
  expand: () => Promise<TodoBarState>;
  collapse: () => Promise<TodoBarState>;
  setExpanded: (expanded: boolean) => Promise<TodoBarState>;
  isExpanded: () => Promise<boolean>;
  setAnchor: (anchor: TodoBarAnchor) => Promise<TodoBarState>;
  setGlobalShortcut: (accelerator: string) => Promise<TodoBarState>;
  getState: () => Promise<TodoBarState>;
  onStateChange: (listener: (state: TodoBarState) => void) => () => void;
  onFocusCapture: (listener: () => void) => () => void;
  focusMainWindow?: () => Promise<void>;
}

export interface WoozyPlatformAPI {
  getDesktopWallpaper: () => Promise<DesktopWallpaperResult | null>;
  notify: (options: NativeNotificationOptions) => Promise<{ shown: boolean }>;
  openExternal: (url: string) => Promise<{ ok: boolean; error?: string }>;
  pickAttachments: () => Promise<PickedAttachment[]>;
  pickHomePicture: () => Promise<PickedPictureResult | null>;
  saveAttachment: (options: SaveAttachmentOptions) => Promise<SaveAttachmentResult>;
  saveAllAttachments: (
    files: SaveAttachmentInput[]
  ) => Promise<SaveAllAttachmentsResult>;
  revealInFolder: (filePath: string) => Promise<{ ok: boolean; error?: string }>;
  openAttachmentSafe: (filePath: string) => Promise<OpenAttachmentResult>;
  printPage: () => Promise<{ ok: boolean; error?: string }>;
  saveAsPdf: (
    defaultName?: string
  ) => Promise<{ ok: boolean; savedPath?: string; cancelled?: boolean; error?: string }>;
  getPlatformInfo: () => Promise<PlatformInfo>;
  setLaunchAtLogin: (enabled: boolean) => Promise<{ enabled: boolean }>;
  getLaunchAtLogin: () => Promise<{ enabled: boolean }>;
  applyWindowMaterial: (
    material: WindowMaterial
  ) => Promise<{ applied: boolean; material: WindowMaterial }>;
  getBridgeLogs: () => Promise<string[]>;
  getBridgeStatus: () => Promise<BridgeStatusInfo>;
  restartBridge: () => Promise<BridgeStatusInfo>;
  isDefaultMailtoClient?: () => Promise<{ isDefault: boolean }>;
  registerMailtoProtocol?: () => Promise<{ registered: boolean }>;
  checkForUpdates?: (options?: UpdaterCheckOptions) => Promise<UpdateCheckResult>;
  openUpdateDownload?: (url?: string) => Promise<{ ok: boolean; error?: string }>;
}

export interface WoozyElectronAPI {
  readonly isElectron: true;
  readonly platformName: string;
  rpc: <T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ) => Promise<T>;
  rpcEnvelope?: <T = unknown>(
    method: string,
    params?: Record<string, unknown>,
    options?: RpcCallOptions
  ) => Promise<RpcIpcEnvelope<T>>;
  cancelRequest: (requestId: JsonRpcId) => Promise<void>;
  onEvent: (listener: (event: WoozyBridgeEvent) => void) => () => void;
  onNotification: (listener: (event: WoozyBridgeEvent) => void) => () => void;
  onAppCommand: (listener: (command: WoozyAppCommand) => void) => () => void;
  openExternal: (url: string) => Promise<void>;
  revealInExplorer: (localPath: string) => Promise<void>;
  windowControl: (action: 'minimize' | 'maximize' | 'close') => Promise<void>;
  windowControls: WoozyWindowControlsAPI;
  todoBar: WoozyTodoBarAPI;
  platform: WoozyPlatformAPI;
  updater?: WoozyUpdaterAPI;
}
