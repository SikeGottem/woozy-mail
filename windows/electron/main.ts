/**
 * Electron Main Process for Woozy Mail (Windows desktop shell):
 * - Enforces single-instance lock
 * - Creates the frameless main window (1360×860, min 680×520) with strict CSP & sandbox
 * - Spawns and proxies JSON-RPC 2.0 requests & push events with `WoozyMailBridge`
 * - Hosts the floating Woozy To-Do Bar window + `Alt+Space` global hotkey
 * - Provides System Tray icon & menu, power monitor hooks, and clean quit teardown
 */

import fs from 'node:fs';
import path from 'node:path';
import {
  app,
  BrowserWindow,
  dialog,
  ipcMain,
  Menu,
  nativeImage,
  nativeTheme,
  powerMonitor,
  screen,
  session,
  Tray,
  type NativeImage,
} from 'electron';
import {
  buildContentSecurityPolicy,
  createBadgeOverlayPngBuffer,
  isLegacyFocusMainNotification,
  parseAppArgs,
  resolveIconAssetPath,
  WINDOWS_APP_USER_MODEL_ID,
} from './appIcons';
import { BridgeHost, BridgeRpcError } from './bridgeHost';
import {
  IPC_CHANNELS,
  type JsonRpcId,
  type NativeNotificationOptions,
  type RpcCallOptions,
  type RpcIpcEnvelope,
  type SaveAttachmentInput,
  type SaveAttachmentOptions,
  type ThemeAppearanceMode,
  type TodoBarAnchor,
  type TodoBarState,
  type UpdateCheckResult,
  type UpdaterCheckOptions,
  type WindowMaterial,
  type WindowPrintOptions,
  type WoozyAppCommand,
  type WoozyBridgeEvent,
} from './ipcTypes';
import { TodoBarWindowManager } from './todoBarWindow';
import { WindowsUpdater } from './updater';
import {
  applyWindowMaterial,
  buildLoginItemOptions,
  clampWindowBoundsToDisplays,
  clearActiveNotifications,
  extractMailtoFromArgv,
  getDesktopWallpaper,
  getPlatformInfo,
  isAllowedAppNavigationUrl,
  openAttachmentSafe,
  openExternalSafe,
  parseMailtoUrl,
  pickAttachments,
  pickHomePicture,
  registerApprovedAttachmentPath,
  resolveTodoBarShortcutFallback,
  revealInFolder,
  sanitizeNtfsFilename,
  saveAllAttachments,
  saveAttachment,
  showNativeNotification,
} from './windowsPlatform';

const DEFAULT_WINDOW_WIDTH = 1360;
const DEFAULT_WINDOW_HEIGHT = 860;
const MIN_WINDOW_WIDTH = 680;
const MIN_WINDOW_HEIGHT = 520;

interface PersistedWindowState {
  x?: number;
  y?: number;
  width: number;
  height: number;
  isMaximized: boolean;
}

/**
 * Generates a clean 16x16 fallback PNG icon data URL in case no icon asset is found on disk.
 */
function createFallbackTrayIcon(): NativeImage {
  // Minimal 16x16 solid warm-indigo rounded PNG (base64)
  const fallbackPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAKklEQVR4nGP4z8DAwMDAxMDAxMDAxMDAxMDAxMDwn4GBgYGBgWGoAwYGBgYAE/IBAY6y6sAAAAAASUVORK5CYII=';
  return nativeImage.createFromDataURL(
    `data:image/png;base64,${fallbackPngBase64}`
  );
}

function resolveWindowIcon(appRootDir: string): string | NativeImage {
  const iconPath = resolveIconAssetPath('window', {
    resourcesPath: process.resourcesPath,
    appRootDir,
    isPackaged: app.isPackaged,
  });
  if (iconPath) {
    // On Windows, passing the multi-size `.ico` path directly lets Win32 select the exact
    // DPI-appropriate HICON frame (16/24/32/48/256px) for titlebar, taskbar, and Alt+Tab.
    if (process.platform === 'win32' && iconPath.toLowerCase().endsWith('.ico')) {
      return iconPath;
    }
    try {
      const img = nativeImage.createFromPath(iconPath);
      if (!img.isEmpty()) {
        return img;
      }
    } catch {
      // Fall through to embedded fallback icon
    }
  }
  return createFallbackTrayIcon();
}

function resolveTrayIcon(appRootDir: string): string | NativeImage {
  const iconPath = resolveIconAssetPath('tray', {
    resourcesPath: process.resourcesPath,
    appRootDir,
    isPackaged: app.isPackaged,
  });
  if (iconPath) {
    // On Windows, passing multi-size `icon.ico` directly avoids blurry 16x16 upscaling at
    // 125%-200% Windows 11 HiDPI scaling (Win32 picks exact SM_CXSMICON frame natively).
    if (process.platform === 'win32' && iconPath.toLowerCase().endsWith('.ico')) {
      return iconPath;
    }
    try {
      const img = nativeImage.createFromPath(iconPath);
      if (!img.isEmpty()) {
        if (process.platform === 'darwin') {
          return img.resize({ width: 18, height: 18 });
        }
        if (process.platform === 'linux') {
          return img.resize({ width: 22, height: 22 });
        }
        return img;
      }
    } catch {
      // Fall through to embedded fallback icon
    }
  }
  return createFallbackTrayIcon();
}

function resolveNotificationIcon(appRootDir: string): string | undefined {
  return (
    resolveIconAssetPath('notification', {
      resourcesPath: process.resourcesPath,
      appRootDir,
      isPackaged: app.isPackaged,
    }) ?? undefined
  );
}

function loadWindowState(statePath: string): PersistedWindowState {
  const fallback: PersistedWindowState = {
    width: DEFAULT_WINDOW_WIDTH,
    height: DEFAULT_WINDOW_HEIGHT,
    isMaximized: false,
  };

  try {
    const raw = fs.readFileSync(statePath, 'utf8');
    const parsed = JSON.parse(raw) as Partial<PersistedWindowState>;
    const rawWidth =
      typeof parsed.width === 'number' && parsed.width >= MIN_WINDOW_WIDTH
        ? Math.round(parsed.width)
        : fallback.width;
    const rawHeight =
      typeof parsed.height === 'number' && parsed.height >= MIN_WINDOW_HEIGHT
        ? Math.round(parsed.height)
        : fallback.height;
    const isMaximized = Boolean(parsed.isMaximized);

    const displays = screen.getAllDisplays();
    const primaryDisplay = screen.getPrimaryDisplay();
    const hasCoords =
      typeof parsed.x === 'number' &&
      Number.isFinite(parsed.x) &&
      typeof parsed.y === 'number' &&
      Number.isFinite(parsed.y);
    const matchedDisplay = hasCoords
      ? screen.getDisplayMatching({
          x: Math.round(parsed.x!),
          y: Math.round(parsed.y!),
          width: rawWidth,
          height: rawHeight,
        })
      : primaryDisplay;

    const clamped = clampWindowBoundsToDisplays(
      {
        x: hasCoords ? parsed.x : undefined,
        y: hasCoords ? parsed.y : undefined,
        width: rawWidth,
        height: rawHeight,
      },
      displays,
      {
        minWidth: MIN_WINDOW_WIDTH,
        minHeight: MIN_WINDOW_HEIGHT,
        primaryDisplay,
        matchedDisplay,
      }
    );

    return {
      ...(clamped.x !== undefined ? { x: clamped.x } : {}),
      ...(clamped.y !== undefined ? { y: clamped.y } : {}),
      width: clamped.width,
      height: clamped.height,
      isMaximized,
    };
  } catch {
    return fallback;
  }
}

function saveWindowState(statePath: string, win: BrowserWindow): void {
  if (win.isDestroyed()) return;
  const tempPath = `${statePath}.tmp.${process.pid}.${Date.now()}`;
  try {
    const isMaximized = win.isMaximized();
    const bounds = isMaximized ? win.getNormalBounds() : win.getBounds();
    const payload: PersistedWindowState = {
      x: bounds.x,
      y: bounds.y,
      width: Math.max(MIN_WINDOW_WIDTH, bounds.width),
      height: Math.max(MIN_WINDOW_HEIGHT, bounds.height),
      isMaximized,
    };
    fs.mkdirSync(path.dirname(statePath), { recursive: true });
    fs.writeFileSync(tempPath, JSON.stringify(payload, null, 2), 'utf8');
    let renamed = false;
    for (let attempt = 0; attempt < 5; attempt += 1) {
      try {
        fs.renameSync(tempPath, statePath);
        renamed = true;
        break;
      } catch (err) {
        const code = (err as NodeJS.ErrnoException | null)?.code;
        if (code !== 'EPERM' && code !== 'EBUSY' && code !== 'EACCES') {
          throw err;
        }
        const delayMs = 15 * (attempt + 1);
        try {
          Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, delayMs);
        } catch {
          const until = Date.now() + delayMs;
          while (Date.now() < until) {
            // Bounded fallback wait when SharedArrayBuffer is unavailable
          }
        }
      }
    }
    if (!renamed) {
      fs.copyFileSync(tempPath, statePath);
      try {
        fs.unlinkSync(tempPath);
      } catch {
        // Ignore temp cleanup failure
      }
    }
  } catch {
    try {
      fs.unlinkSync(tempPath);
    } catch {
      // Ignore temp cleanup failures
    }
  }
}

// Guard against IDE terminals inheriting ELECTRON_RUN_AS_NODE=1 (VS Code / Cursor / etc.)
if (!app || typeof app.requestSingleInstanceLock !== 'function') {
  console.error(
    '[Woozy Mail] Electron was started with ELECTRON_RUN_AS_NODE set. ' +
      'Unset ELECTRON_RUN_AS_NODE or launch via `npm run start:electron`.'
  );
  process.exit(1);
}

// Enforce single instance before doing anything else.
const gotSingleInstanceLock = app.requestSingleInstanceLock();
if (!gotSingleInstanceLock) {
  app.quit();
} else {
  // Windows AppUserModelID for native Toast Notifications & taskbar grouping
  if (process.platform === 'win32') {
    app.setAppUserModelId(WINDOWS_APP_USER_MODEL_ID);
  }

  const parsedArgs = parseAppArgs(process.argv, process.env);
  const devServerUrl = process.env.VITE_DEV_SERVER_URL;
  const appRootDir = path.resolve(__dirname, '..');
  const preloadPath = path.join(__dirname, 'preload.js');
  const distDir = path.resolve(__dirname, '../dist');
  const mainHtmlPath = path.join(distDir, 'index.html');
  const todoBarHtmlPath = path.join(distDir, 'todobar.html');

  let mainWindow: BrowserWindow | null = null;
  let mainWindowReadyForCommands = false;
  let tray: Tray | null = null;
  let todoBarManager: TodoBarWindowManager | null = null;
  let bridgeHost: BridgeHost | null = null;
  let windowsUpdater: WindowsUpdater | null = null;
  let isQuitting = false;
  let quitFlushStarted = false;
  let unreadBadgeCount = 0;
  let saveStateDebounceTimer: NodeJS.Timeout | null = null;
  const pendingAppCommands: WoozyAppCommand[] = [];

  const getWindowStatePath = () =>
    path.join(app.getPath('userData'), 'window-state.json');

  const getTodoBarPrefsPath = () =>
    path.join(app.getPath('userData'), 'todobar-prefs.json');

  function sendAppCommand(command: WoozyAppCommand): void {
    if (
      mainWindow &&
      !mainWindow.isDestroyed() &&
      !mainWindow.webContents.isDestroyed() &&
      mainWindowReadyForCommands
    ) {
      mainWindow.webContents.send(IPC_CHANNELS.APP_COMMAND, command);
    } else {
      pendingAppCommands.push(command);
    }
  }

  function flushPendingAppCommands(): void {
    if (
      !mainWindow ||
      mainWindow.isDestroyed() ||
      mainWindow.webContents.isDestroyed() ||
      !mainWindowReadyForCommands
    ) {
      return;
    }
    while (pendingAppCommands.length > 0) {
      const next = pendingAppCommands.shift();
      if (next) {
        mainWindow.webContents.send(IPC_CHANNELS.APP_COMMAND, next);
      }
    }
  }

  function handleIncomingMailtoUrl(rawUrl: string): boolean {
    const mailto = parseMailtoUrl(rawUrl);
    if (!mailto) return false;
    focusMainWindow();
    sendAppCommand({ type: 'compose-mailto', mailto });
    return true;
  }

  function handleLaunchCommandArgs(argv: readonly string[]): void {
    const mailtoUrl = extractMailtoFromArgv(argv);
    if (mailtoUrl) {
      handleIncomingMailtoUrl(mailtoUrl);
      return;
    }
    const parsed = parseAppArgs([...argv], {});
    if (parsed.initialAction === 'new-email') {
      focusMainWindow();
      sendAppCommand({ type: 'new-email' });
    } else if (parsed.initialAction === 'new-event') {
      focusMainWindow();
      sendAppCommand({ type: 'new-event' });
    } else if (parsed.initialAction === 'open-settings') {
      focusMainWindow();
      sendAppCommand({ type: 'open-settings' });
    }
  }

  function broadcastUpdaterStatus(state: UpdateCheckResult): void {
    if (mainWindow && !mainWindow.isDestroyed() && !mainWindow.webContents.isDestroyed()) {
      mainWindow.webContents.send(IPC_CHANNELS.UPDATER_STATUS_CHANGED, state);
    }
    if (state.status === 'available' && state.release) {
      sendAppCommand({ type: 'update-available', release: state.release });
    }
  }

  function scheduleSaveWindowState(statePath: string, win: BrowserWindow): void {
    if (saveStateDebounceTimer) {
      clearTimeout(saveStateDebounceTimer);
    }
    saveStateDebounceTimer = setTimeout(() => {
      saveStateDebounceTimer = null;
      saveWindowState(statePath, win);
    }, 250);
  }

  function flushSaveWindowState(statePath: string, win: BrowserWindow): void {
    if (saveStateDebounceTimer) {
      clearTimeout(saveStateDebounceTimer);
      saveStateDebounceTimer = null;
    }
    saveWindowState(statePath, win);
  }

  function reClampMainWindowBounds(): void {
    if (!mainWindow || mainWindow.isDestroyed()) return;
    if (mainWindow.isMaximized() || mainWindow.isMinimized() || mainWindow.isFullScreen()) {
      return;
    }
    try {
      const current = mainWindow.getBounds();
      const displays = screen.getAllDisplays();
      const primaryDisplay = screen.getPrimaryDisplay();
      const matchedDisplay = screen.getDisplayMatching(current);
      const clamped = clampWindowBoundsToDisplays(current, displays, {
        minWidth: MIN_WINDOW_WIDTH,
        minHeight: MIN_WINDOW_HEIGHT,
        primaryDisplay,
        matchedDisplay,
      });
      if (
        clamped.x !== undefined &&
        clamped.y !== undefined &&
        (clamped.x !== current.x ||
          clamped.y !== current.y ||
          clamped.width !== current.width ||
          clamped.height !== current.height)
      ) {
        mainWindow.setBounds({
          x: clamped.x,
          y: clamped.y,
          width: clamped.width,
          height: clamped.height,
        });
      }
    } catch {
      // Non-fatal display metrics clamp failure
    }
  }

  function configureWindowsJumpList(): void {
    if (process.platform !== 'win32' || typeof app.setUserTasks !== 'function') return;
    try {
      app.setUserTasks([
        {
          program: process.execPath,
          arguments: '--new-email',
          iconPath: process.execPath,
          iconIndex: 0,
          title: 'New Email',
          description: 'Compose a new email in Woozy Mail',
        },
        {
          program: process.execPath,
          arguments: '--new-event',
          iconPath: process.execPath,
          iconIndex: 0,
          title: 'New Event',
          description: 'Create a calendar event in Woozy Mail',
        },
        {
          program: process.execPath,
          arguments: '--open-settings',
          iconPath: process.execPath,
          iconIndex: 0,
          title: 'Settings',
          description: 'Open Woozy Mail settings',
        },
      ]);
    } catch {
      // Non-fatal on unpackaged dev runs or restricted policies
    }
  }

  function focusMainWindow(): void {
    if (!mainWindow || mainWindow.isDestroyed()) {
      void createMainWindow();
      return;
    }
    if (mainWindow.isMinimized()) {
      mainWindow.restore();
    }
    mainWindow.show();
    mainWindow.focus();
  }

  function broadcastBridgeEvent(event: WoozyBridgeEvent): void {
    const targets = new Set<BrowserWindow>();
    if (mainWindow && !mainWindow.isDestroyed()) {
      targets.add(mainWindow);
    }
    const todoWin = todoBarManager?.getWindow();
    if (todoWin && !todoWin.isDestroyed()) {
      targets.add(todoWin);
    }
    for (const win of BrowserWindow.getAllWindows()) {
      if (!win.isDestroyed()) {
        targets.add(win);
      }
    }
    for (const win of targets) {
      if (!win.isDestroyed() && !win.webContents.isDestroyed()) {
        win.webContents.send(IPC_CHANNELS.BRIDGE_EVENT, event);
      }
    }
  }

  function broadcastTodoBarStateToMain(state: TodoBarState): void {
    if (mainWindow && !mainWindow.isDestroyed() && !mainWindow.webContents.isDestroyed()) {
      mainWindow.webContents.send(IPC_CHANNELS.TODOBAR_STATE_CHANGED, state);
    }
  }

  function rebuildTrayMenu(): void {
    if (!tray || tray.isDestroyed()) return;
    const todoVisible = todoBarManager?.getState().visible ?? false;
    const shortcutLabel = todoBarManager?.getState().shortcut ?? 'Alt+Space';
    const mainVisible = Boolean(
      mainWindow && !mainWindow.isDestroyed() && mainWindow.isVisible() && !mainWindow.isMinimized()
    );

    const menu = Menu.buildFromTemplate([
      {
        label: mainVisible ? 'Hide to Tray' : 'Open Woozy Mail',
        click: () => {
          if (mainVisible && mainWindow && !mainWindow.isDestroyed()) {
            mainWindow.hide();
          } else {
            focusMainWindow();
          }
        },
      },
      {
        label: 'New Email',
        click: () => {
          focusMainWindow();
          sendAppCommand({ type: 'new-email' });
        },
      },
      {
        label: 'New Event',
        click: () => {
          focusMainWindow();
          sendAppCommand({ type: 'new-event' });
        },
      },
      { type: 'separator' },
      {
        label: todoVisible ? 'Hide To-Do Bar' : 'Show To-Do Bar',
        type: 'checkbox',
        checked: todoVisible,
        click: () => {
          void todoBarManager?.toggle().then(() => rebuildTrayMenu());
        },
      },
      {
        label: `Focus To-Do Bar (${shortcutLabel})`,
        click: () => {
          void todoBarManager?.handleGlobalHotkey().then(() => rebuildTrayMenu());
        },
      },
      { type: 'separator' },
      {
        label: 'Check for Updates…',
        click: () => {
          focusMainWindow();
          sendAppCommand({ type: 'check-for-updates' });
          void windowsUpdater?.check({ userInitiated: true });
        },
      },
      {
        label: 'Settings…',
        click: () => {
          focusMainWindow();
          sendAppCommand({ type: 'open-settings' });
        },
      },
      {
        label: 'Quit Woozy Mail',
        click: () => {
          isQuitting = true;
          app.quit();
        },
      },
    ]);

    tray.setContextMenu(menu);
    tray.setToolTip(
      unreadBadgeCount > 0
        ? `Woozy Mail — ${unreadBadgeCount} ${unreadBadgeCount === 1 ? 'person needs' : 'people need'} you`
        : 'Woozy Mail'
    );
  }

  function createTray(): void {
    if (tray && !tray.isDestroyed()) return;
    try {
      const trayIcon = resolveTrayIcon(appRootDir);
      tray = new Tray(trayIcon);
      tray.on('click', () => focusMainWindow());
      tray.on('double-click', () => focusMainWindow());
      rebuildTrayMenu();
    } catch {
      // Graceful fallback if system tray icon cannot be created in dev/headless mode
      try {
        tray = new Tray(createFallbackTrayIcon());
        tray.on('click', () => focusMainWindow());
        tray.on('double-click', () => focusMainWindow());
        rebuildTrayMenu();
      } catch {
        tray = null;
      }
    }
  }

  async function createMainWindow(): Promise<BrowserWindow> {
    const statePath = getWindowStatePath();
    const persisted = loadWindowState(statePath);
    const appIcon = resolveWindowIcon(appRootDir);

    const win = new BrowserWindow({
      x: persisted.x,
      y: persisted.y,
      width: persisted.width,
      height: persisted.height,
      minWidth: MIN_WINDOW_WIDTH,
      minHeight: MIN_WINDOW_HEIGHT,
      frame: false,
      thickFrame: true,
      resizable: true,
      maximizable: true,
      minimizable: true,
      ...(process.platform === 'darwin' ? { titleBarStyle: 'hidden' as const } : {}),
      show: false,
      title: 'Woozy Mail',
      icon: appIcon,
      backgroundColor: nativeTheme.shouldUseDarkColors ? '#18181b' : '#f5f4f1',
      webPreferences: {
        preload: preloadPath,
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true,
        webSecurity: true,
        allowRunningInsecureContent: false,
      },
    });

    // Security hardening: block popups & arbitrary external navigations, routing mailto: in-app
    win.webContents.setWindowOpenHandler(({ url }) => {
      if (!handleIncomingMailtoUrl(url)) {
        void openExternalSafe(url);
      }
      return { action: 'deny' };
    });
    win.webContents.on('will-navigate', (event, url) => {
      if (isAllowedAppNavigationUrl(url, { htmlPath: mainHtmlPath, devServerUrl })) {
        return;
      }
      event.preventDefault();
      if (!handleIncomingMailtoUrl(url)) {
        void openExternalSafe(url);
      }
    });
    win.webContents.on('will-frame-navigate', (details) => {
      if (details.url === 'about:srcdoc' || details.url === 'about:blank') {
        return;
      }
      if (
        details.isMainFrame &&
        isAllowedAppNavigationUrl(details.url, { htmlPath: mainHtmlPath, devServerUrl })
      ) {
        return;
      }
      details.preventDefault();
      if (!handleIncomingMailtoUrl(details.url)) {
        void openExternalSafe(details.url);
      }
    });
    win.webContents.on('will-attach-webview', (event) => {
      event.preventDefault();
    });

    let lastEmittedMaximized: boolean | null = null;
    const emitMaximizedState = (force = false) => {
      if (win.isDestroyed() || win.webContents.isDestroyed()) return;
      const maximized = win.isMaximized() || win.isFullScreen();
      if (!force && maximized === lastEmittedMaximized) return;
      lastEmittedMaximized = maximized;
      win.webContents.send(IPC_CHANNELS.WINDOW_MAXIMIZED_CHANGED, maximized);
    };

    win.on('maximize', () => {
      flushSaveWindowState(statePath, win);
      emitMaximizedState();
    });
    win.on('unmaximize', () => {
      flushSaveWindowState(statePath, win);
      emitMaximizedState();
    });
    win.on('enter-full-screen', () => {
      emitMaximizedState();
    });
    win.on('leave-full-screen', () => {
      emitMaximizedState();
    });
    win.on('restore', () => {
      emitMaximizedState();
      rebuildTrayMenu();
    });
    win.on('show', () => {
      rebuildTrayMenu();
    });
    win.on('hide', () => {
      rebuildTrayMenu();
    });
    win.on('minimize', () => {
      rebuildTrayMenu();
    });
    win.on('resize', () => {
      // Aero Snap on Windows can transition maximize/restore across resize boundaries
      emitMaximizedState();
      if (!win.isMaximized()) {
        scheduleSaveWindowState(statePath, win);
      }
    });
    win.on('resized', () => {
      emitMaximizedState();
    });
    win.on('move', () => {
      if (!win.isMaximized()) {
        scheduleSaveWindowState(statePath, win);
      }
    });

    // Hide to system tray on window close so scheduled sends & Undo-send holds survive
    win.on('close', (event) => {
      flushSaveWindowState(statePath, win);
      if (!isQuitting && tray && !tray.isDestroyed()) {
        event.preventDefault();
        win.hide();
        rebuildTrayMenu();
      }
    });

    win.on('closed', () => {
      if (mainWindow === win) {
        mainWindow = null;
        mainWindowReadyForCommands = false;
      }
    });

    let rendererCrashTimestamps: number[] = [];

    win.webContents.on('did-start-loading', () => {
      mainWindowReadyForCommands = false;
    });

    win.webContents.on('render-process-gone', (_event, details) => {
      mainWindowReadyForCommands = false;
      if (isQuitting || details.reason === 'clean-exit') return;
      const now = Date.now();
      rendererCrashTimestamps = rendererCrashTimestamps.filter((ts) => now - ts < 60_000);
      console.error(
        `[Woozy Mail] Main renderer process gone (reason=${details.reason}, exitCode=${details.exitCode}).`
      );
      if (rendererCrashTimestamps.length < 2 && !win.isDestroyed()) {
        rendererCrashTimestamps.push(now);
        try {
          win.webContents.reloadIgnoringCache();
        } catch {
          if (devServerUrl) {
            const base = devServerUrl.replace(/\/$/, '');
            void win.loadURL(`${base}/index.html`).catch(() => {});
          } else {
            void win.loadFile(mainHtmlPath).catch(() => {});
          }
        }
      } else {
        console.error(
          '[Woozy Mail] Main renderer crashed repeatedly within 60s; halting auto-reload.'
        );
      }
    });

    win.webContents.on('did-finish-load', () => {
      mainWindowReadyForCommands = true;
      emitMaximizedState(true);
      flushPendingAppCommands();
    });

    win.once('ready-to-show', () => {
      if (win.isDestroyed()) return;
      if (persisted.isMaximized) {
        win.maximize();
      }
      const startHiddenInTray =
        Boolean(parsedArgs.launchedAtLogin) && Boolean(tray && !tray.isDestroyed());
      if (!startHiddenInTray) {
        win.show();
      }
      emitMaximizedState(true);
      rebuildTrayMenu();
    });

    mainWindow = win;
    mainWindowReadyForCommands = false;

    if (devServerUrl) {
      const base = devServerUrl.replace(/\/$/, '');
      await win.loadURL(`${base}/index.html`);
    } else {
      await win.loadFile(mainHtmlPath);
    }

    return win;
  }

  function configureSessionSecurity(): void {
    const cspValue = buildContentSecurityPolicy(devServerUrl);

    session.defaultSession.webRequest.onHeadersReceived((details, callback) => {
      const headers = { ...(details.responseHeaders ?? {}) };
      delete headers['content-security-policy'];
      delete headers['Content-Security-Policy'];
      headers['Content-Security-Policy'] = [cspValue];
      callback({ responseHeaders: headers });
    });

    session.defaultSession.setPermissionRequestHandler(
      (_webContents, permission, callback) => {
        const allowed = new Set(['notifications', 'clipboard-sanitized-write']);
        callback(allowed.has(permission));
      }
    );
  }

  function registerIpcHandlers(): void {
    // --- JSON-RPC Bridge proxy ---
    ipcMain.handle(
      IPC_CHANNELS.BRIDGE_RPC,
      async (
        _event,
        method: string,
        params?: Record<string, unknown>,
        options?: RpcCallOptions
      ): Promise<RpcIpcEnvelope> => {
        if (!bridgeHost) {
          return {
            ok: false,
            error: {
              code: -32003,
              message: 'BridgeHost has not been initialized.',
              data: { errorType: 'STORE_UNAVAILABLE' },
            },
          };
        }
        try {
          const result = await bridgeHost.call(method, params, options);
          if (
            method === 'mail.attachment' &&
            result &&
            typeof result === 'object' &&
            typeof (result as { localPath?: unknown }).localPath === 'string'
          ) {
            await registerApprovedAttachmentPath((result as { localPath: string }).localPath);
          }
          return { ok: true, result };
        } catch (err) {
          if (err instanceof BridgeRpcError) {
            return { ok: false, error: err.toJSON() };
          }
          return {
            ok: false,
            error: {
              code: -32603,
              message: err instanceof Error ? err.message : 'Unexpected bridge error.',
              data: { errorType: 'INTERNAL_ERROR' },
            },
          };
        }
      }
    );

    ipcMain.handle(IPC_CHANNELS.BRIDGE_CANCEL, (_event, requestId: JsonRpcId) => {
      bridgeHost?.sendCancelNotification(requestId);
    });

    ipcMain.handle(IPC_CHANNELS.BRIDGE_STATUS, () => {
      return (
        bridgeHost?.getStatus() ?? {
          state: 'stopped',
          mode: 'fallback',
          binaryPath: null,
          pid: null,
          restartCount: 0,
          updatedAt: new Date().toISOString(),
        }
      );
    });

    ipcMain.handle(IPC_CHANNELS.BRIDGE_LOGS, () => {
      return bridgeHost?.getStderrLogs() ?? [];
    });

    ipcMain.handle(IPC_CHANNELS.BRIDGE_RESTART, async () => {
      if (!bridgeHost) {
        return {
          state: 'stopped',
          mode: 'fallback',
          binaryPath: null,
          pid: null,
          restartCount: 0,
          updatedAt: new Date().toISOString(),
        };
      }
      return bridgeHost.restart();
    });

    // --- Main window controls ---
    const getSenderWindow = (event: Electron.IpcMainInvokeEvent): BrowserWindow | null => {
      return BrowserWindow.fromWebContents(event.sender) ?? mainWindow;
    };

    ipcMain.handle(IPC_CHANNELS.WINDOW_MINIMIZE, (event) => {
      getSenderWindow(event)?.minimize();
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_MAXIMIZE, (event) => {
      const win = getSenderWindow(event);
      if (win && !win.isMaximized()) {
        win.maximize();
      }
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_UNMAXIMIZE, (event) => {
      const win = getSenderWindow(event);
      if (win && win.isMaximized()) {
        win.unmaximize();
      }
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_TOGGLE_MAXIMIZE, (event) => {
      const win = getSenderWindow(event);
      if (!win) return false;
      if (win.isMaximized()) {
        win.unmaximize();
        return false;
      }
      win.maximize();
      return true;
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_CLOSE, (event) => {
      getSenderWindow(event)?.close();
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_IS_MAXIMIZED, (event) => {
      return getSenderWindow(event)?.isMaximized() ?? false;
    });

    ipcMain.handle(
      IPC_CHANNELS.WINDOW_SET_THEME,
      (_event, appearance: ThemeAppearanceMode) => {
        if (
          appearance === 'system' ||
          appearance === 'light' ||
          appearance === 'dark'
        ) {
          nativeTheme.themeSource = appearance;
        }
      }
    );

    ipcMain.handle(IPC_CHANNELS.WINDOW_SET_BADGE, (_event, count: number) => {
      unreadBadgeCount =
        typeof count === 'number' && Number.isFinite(count) && count > 0
          ? Math.floor(count)
          : 0;
      if (process.platform === 'darwin' && app.dock) {
        app.dock.setBadge(
          unreadBadgeCount > 0
            ? unreadBadgeCount > 99
              ? '99+'
              : String(unreadBadgeCount)
            : ''
        );
      } else if (process.platform === 'win32' && mainWindow && !mainWindow.isDestroyed()) {
        try {
          if (unreadBadgeCount > 0) {
            const badgeIcon = nativeImage.createFromBuffer(
              createBadgeOverlayPngBuffer(unreadBadgeCount)
            );
            mainWindow.setOverlayIcon(
              badgeIcon,
              `${unreadBadgeCount} ${unreadBadgeCount === 1 ? 'person needs' : 'people need'} you`
            );
          } else {
            mainWindow.setOverlayIcon(null, '');
          }
        } catch {
          // Non-fatal taskbar overlay failure
        }
      }
      rebuildTrayMenu();
    });

    const printWindowContents = (
      win: BrowserWindow | null,
      options?: WindowPrintOptions
    ): Promise<{ ok: boolean; error?: string }> => {
      if (!win || win.isDestroyed()) {
        return Promise.resolve({ ok: false, error: 'Window unavailable.' });
      }
      return new Promise<{ ok: boolean; error?: string }>((resolve) => {
        win.webContents.print(
          {
            silent: Boolean(options?.silent),
            printBackground: options?.printBackground ?? true,
          },
          (success, failureReason) => {
            if (success) {
              resolve({ ok: true });
            } else {
              resolve({ ok: false, error: failureReason || 'Print cancelled.' });
            }
          }
        );
      });
    };

    ipcMain.handle(IPC_CHANNELS.WINDOW_FOCUS_MAIN, () => {
      focusMainWindow();
    });

    ipcMain.handle(
      IPC_CHANNELS.WINDOW_PRINT,
      (event, options?: WindowPrintOptions) =>
        printWindowContents(getSenderWindow(event), options)
    );

    ipcMain.handle(IPC_CHANNELS.WINDOW_HIDE_TO_TRAY, (event) => {
      const win = getSenderWindow(event);
      if (win && !win.isDestroyed()) {
        if (tray && !tray.isDestroyed()) {
          win.hide();
          rebuildTrayMenu();
        } else {
          win.minimize();
        }
      }
    });

    ipcMain.handle(IPC_CHANNELS.WINDOW_QUIT, () => {
      isQuitting = true;
      app.quit();
    });

    // --- Floating To-Do Bar controls ---
    const requireTodoBar = (): TodoBarWindowManager => {
      if (!todoBarManager) {
        throw new Error('To-Do Bar manager is not initialized.');
      }
      return todoBarManager;
    };

    ipcMain.handle(IPC_CHANNELS.TODOBAR_SHOW, async () => {
      const state = await requireTodoBar().show();
      rebuildTrayMenu();
      return state;
    });

    ipcMain.handle(IPC_CHANNELS.TODOBAR_HIDE, async () => {
      const state = await requireTodoBar().hide();
      rebuildTrayMenu();
      return state;
    });

    ipcMain.handle(IPC_CHANNELS.TODOBAR_TOGGLE, async () => {
      const state = await requireTodoBar().toggle();
      rebuildTrayMenu();
      return state;
    });

    ipcMain.handle(IPC_CHANNELS.TODOBAR_EXPAND, async () => {
      return requireTodoBar().expand();
    });

    ipcMain.handle(IPC_CHANNELS.TODOBAR_COLLAPSE, async () => {
      return requireTodoBar().collapse();
    });

    ipcMain.handle(
      IPC_CHANNELS.TODOBAR_SET_EXPANDED,
      async (_event, expanded: boolean) => {
        return requireTodoBar().setExpanded(Boolean(expanded));
      }
    );

    ipcMain.handle(IPC_CHANNELS.TODOBAR_IS_EXPANDED, () => {
      return todoBarManager?.getState().expanded ?? false;
    });

    ipcMain.handle(
      IPC_CHANNELS.TODOBAR_SET_ANCHOR,
      async (_event, anchor: TodoBarAnchor) => {
        return requireTodoBar().setAnchor(anchor);
      }
    );

    ipcMain.handle(
      IPC_CHANNELS.TODOBAR_SET_SHORTCUT,
      async (_event, accelerator: string) => {
        const state = await requireTodoBar().registerGlobalShortcut(accelerator);
        rebuildTrayMenu();
        return state;
      }
    );

    ipcMain.handle(IPC_CHANNELS.TODOBAR_GET_STATE, () => {
      return requireTodoBar().getState();
    });

    // --- Platform native capabilities ---
    ipcMain.handle(IPC_CHANNELS.PLATFORM_WALLPAPER, () => getDesktopWallpaper());

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_NOTIFY,
      (_event, options: NativeNotificationOptions) => {
        if (isLegacyFocusMainNotification(options)) {
          focusMainWindow();
          return { shown: true };
        }
        return showNativeNotification(
          options,
          (action) => {
            if (action.type === 'open-external' && action.url) {
              void openExternalSafe(action.url);
              return;
            }
            focusMainWindow();
            if (action.type === 'open-thread' && action.threadKey) {
              sendAppCommand({ type: 'open-thread', threadKey: action.threadKey });
            } else if (action.type === 'open-event' && action.eventId) {
              sendAppCommand({ type: 'open-event', eventId: action.eventId });
            }
          },
          resolveNotificationIcon(appRootDir)
        );
      }
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_OPEN_EXTERNAL, (_event, url: string) =>
      openExternalSafe(url)
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_PICK_ATTACHMENTS, (event) =>
      pickAttachments(getSenderWindow(event))
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_PICK_HOME_PICTURE, (event) =>
      pickHomePicture(getSenderWindow(event))
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_SAVE_ATTACHMENT,
      (event, options: SaveAttachmentOptions) =>
        saveAttachment(getSenderWindow(event), options)
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_SAVE_ALL_ATTACHMENTS,
      (event, files: SaveAttachmentInput[]) =>
        saveAllAttachments(getSenderWindow(event), files)
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_REVEAL_IN_FOLDER,
      (_event, filePath: string) => revealInFolder(filePath)
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_OPEN_ATTACHMENT_SAFE,
      (_event, filePath: string) => openAttachmentSafe(filePath)
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_PRINT_PAGE, (event) =>
      printWindowContents(getSenderWindow(event))
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_SAVE_PDF,
      async (event, defaultName?: string) => {
        const win = getSenderWindow(event);
        if (!win || win.isDestroyed()) {
          return { ok: false, error: 'Window unavailable.' };
        }
        const safeName = sanitizeNtfsFilename(defaultName || 'email.pdf');
        const finalName = safeName.toLowerCase().endsWith('.pdf')
          ? safeName
          : `${safeName}.pdf`;
        const saveRes = await dialog.showSaveDialog(win, {
          title: 'Save as PDF',
          defaultPath: path.join(app.getPath('documents'), finalName),
          filters: [{ name: 'PDF Document', extensions: ['pdf'] }],
        });
        if (saveRes.canceled || !saveRes.filePath) {
          return { ok: false, cancelled: true };
        }
        try {
          const pdfBuffer = await win.webContents.printToPDF({
            printBackground: true,
            preferCSSPageSize: true,
          });
          await fs.promises.writeFile(saveRes.filePath, pdfBuffer);
          return { ok: true, savedPath: saveRes.filePath };
        } catch (err) {
          return {
            ok: false,
            error: err instanceof Error ? err.message : 'Failed to export PDF.',
          };
        }
      }
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_INFO, () =>
      getPlatformInfo(parsedArgs.demo)
    );

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_SET_LAUNCH_AT_LOGIN,
      (_event, enabled: boolean) => {
        const openAtLogin = Boolean(enabled);
        const loginOpts = buildLoginItemOptions(openAtLogin, {
          platform: process.platform,
          isPackaged: app.isPackaged,
          execPath: process.execPath,
        });
        try {
          app.setLoginItemSettings(loginOpts);
        } catch {
          // Unsupported on some Linux environments
        }
        try {
          return { enabled: app.getLoginItemSettings(loginOpts).openAtLogin };
        } catch {
          return { enabled: openAtLogin };
        }
      }
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_GET_LAUNCH_AT_LOGIN, () => {
      const loginOpts = buildLoginItemOptions(true, {
        platform: process.platform,
        isPackaged: app.isPackaged,
        execPath: process.execPath,
      });
      try {
        return { enabled: app.getLoginItemSettings(loginOpts).openAtLogin };
      } catch {
        return { enabled: false };
      }
    });

    ipcMain.handle(
      IPC_CHANNELS.PLATFORM_APPLY_MATERIAL,
      (event, material: WindowMaterial) =>
        applyWindowMaterial(getSenderWindow(event), material)
    );

    ipcMain.handle(IPC_CHANNELS.PLATFORM_IS_DEFAULT_MAILTO, () => {
      try {
        return { isDefault: app.isDefaultProtocolClient('mailto') };
      } catch {
        return { isDefault: false };
      }
    });

    ipcMain.handle(IPC_CHANNELS.PLATFORM_REGISTER_MAILTO, () => {
      try {
        const registered = app.setAsDefaultProtocolClient('mailto');
        return { registered };
      } catch {
        return { registered: false };
      }
    });

    // --- Windows GitHub Releases updater (zero unverified auto-exec) ---
    ipcMain.handle(
      IPC_CHANNELS.UPDATER_CHECK,
      async (_event, options?: UpdaterCheckOptions) => {
        if (!windowsUpdater) {
          return {
            status: 'disabled',
            currentVersion: app.getVersion(),
            channel: 'stable',
            available: false,
            latestVersion: null,
            release: null,
            checkedAt: null,
            autoCheckEnabled: false,
          } satisfies UpdateCheckResult;
        }
        return windowsUpdater.check({ ...options, userInitiated: options?.userInitiated ?? true });
      }
    );

    ipcMain.handle(
      IPC_CHANNELS.UPDATER_OPEN_DOWNLOAD,
      async (_event, url?: string) => {
        if (!windowsUpdater) {
          return { ok: false, error: 'Updater is not initialized.' };
        }
        return windowsUpdater.openDownload(url);
      }
    );

    ipcMain.handle(IPC_CHANNELS.UPDATER_GET_STATE, () => {
      if (!windowsUpdater) {
        return {
          status: 'disabled',
          currentVersion: app.getVersion(),
          channel: 'stable',
          available: false,
          latestVersion: null,
          release: null,
          checkedAt: null,
          autoCheckEnabled: false,
        } satisfies UpdateCheckResult;
      }
      return windowsUpdater.getState();
    });

    ipcMain.handle(
      IPC_CHANNELS.UPDATER_SET_AUTO_CHECK,
      (_event, enabled: boolean) => {
        if (!windowsUpdater) {
          return { enabled: false };
        }
        return windowsUpdater.setAutoCheck(Boolean(enabled));
      }
    );
  }

  app.on('second-instance', (_event, commandLine) => {
    focusMainWindow();
    handleLaunchCommandArgs(commandLine);
  });

  app.on('open-url', (event, url) => {
    event.preventDefault();
    handleIncomingMailtoUrl(url);
  });

  app.on('activate', () => {
    focusMainWindow();
  });

  app.on('window-all-closed', () => {
    // Keep app running in tray on Windows/macOS until explicit Quit
    if (isQuitting) {
      app.quit();
    }
  });

  app.on('will-quit', () => {
    windowsUpdater?.dispose();
    clearActiveNotifications();
    bridgeHost?.killSync();
  });

  process.once('exit', () => {
    bridgeHost?.killSync();
  });

  app.on('before-quit', (event) => {
    isQuitting = true;
    if (quitFlushStarted) return;
    quitFlushStarted = true;
    event.preventDefault();

    void (async () => {
      try {
        windowsUpdater?.dispose();
        clearActiveNotifications();
      } catch {
        // Ignore
      }
      try {
        if (mainWindow && !mainWindow.isDestroyed()) {
          flushSaveWindowState(getWindowStatePath(), mainWindow);
        }
      } catch {
        // Ignore persistence errors during quit
      }
      try {
        if (todoBarManager) {
          await todoBarManager.dispose();
        }
      } catch {
        // Ignore teardown errors
      }
      try {
        if (tray && !tray.isDestroyed()) {
          tray.destroy();
          tray = null;
        }
      } catch {
        // Ignore
      }
      try {
        if (bridgeHost) {
          await bridgeHost.shutdown(6_000);
        }
      } catch {
        bridgeHost?.killSync();
      }
      app.exit(0);
    })();
  });

  void app.whenReady().then(async () => {
    configureSessionSecurity();
    configureWindowsJumpList();

    bridgeHost = new BridgeHost({
      demo: parsedArgs.demo,
      demoScenario: parsedArgs.demoScenario,
      homeDir: parsedArgs.homeDir,
      todoDbPath: parsedArgs.todoDbPath,
      logLevel: parsedArgs.logLevel,
      resourcesPath: process.resourcesPath,
      appRootDir,
      isPackaged: app.isPackaged,
      clientVersion: app.getVersion(),
    });

    bridgeHost.onEvent((event) => {
      broadcastBridgeEvent(event);
    });

    windowsUpdater = new WindowsUpdater({
      currentVersion: app.getVersion(),
      isPackaged: app.isPackaged,
      demo: parsedArgs.demo,
      noUpdates: parsedArgs.noUpdates,
      onStatusChange: (state) => broadcastUpdaterStatus(state),
    });

    todoBarManager = new TodoBarWindowManager({
      preloadPath,
      prefsFilePath: getTodoBarPrefsPath(),
      devServerUrl,
      distHtmlPath: todoBarHtmlPath,
      icon: resolveWindowIcon(appRootDir),
      onVisibilityChange: () => rebuildTrayMenu(),
      onStateChange: (state) => broadcastTodoBarStateToMain(state),
    });

    registerIpcHandlers();
    createTray();

    // Start bridge in parallel with window creation so UI renders immediately
    void bridgeHost.start();
    await createMainWindow();

    // Handle any cold-launch mailto: URI or Windows Jump List command
    handleLaunchCommandArgs(process.argv);

    // Initialize To-Do Bar and automatically resolve Alt+Space conflicts on Windows
    void todoBarManager.initialize().then(async () => {
      if (todoBarManager) {
        await resolveTodoBarShortcutFallback(
          todoBarManager.getState(),
          (accelerator) => todoBarManager!.registerGlobalShortcut(accelerator),
          process.platform
        );
      }
      rebuildTrayMenu();
    });

    // Keep main window clamped within visible displays after monitor unplug or DPI changes
    screen.on('display-removed', reClampMainWindowBounds);
    screen.on('display-metrics-changed', reClampMainWindowBounds);

    windowsUpdater.startBackgroundChecks();

    powerMonitor.on('suspend', () => {
      sendAppCommand({ type: 'power-suspend' });
    });
    powerMonitor.on('resume', () => {
      sendAppCommand({ type: 'power-resume' });
    });
  });
}
