/**
 * Manages the floating Woozy To-Do Bar Electron BrowserWindow (`todobar.html`):
 * - Frameless, transparent, always-on-top ('screen-saver'), skipTaskbar, non-resizable
 * - Anchored cleanly within the primary display workArea (top-center / top-right / corners)
 * - Smoothly transitions between compact pill (320×48) and expanded task panel (440×580)
 * - Responds to global shortcut `Alt+Space` with Windows conflict detection & rebinding
 * - Persists non-secret visibility, anchor, and shortcut preferences to disk atomically
 */

import fs from 'node:fs';
import path from 'node:path';
import type { BrowserWindow, NativeImage, Rectangle } from 'electron';
import {
  IPC_CHANNELS,
  type TodoBarAnchor,
  type TodoBarState,
} from './ipcTypes';
import { isAllowedAppNavigationUrl, openExternalSafe } from './windowsPlatform';

export const TODOBAR_PILL_WIDTH = 320;
export const TODOBAR_PILL_HEIGHT = 48;
export const TODOBAR_PANEL_WIDTH = 440;
export const TODOBAR_PANEL_HEIGHT = 580;
export const TODOBAR_EDGE_INSET = 12;
export const DEFAULT_TODOBAR_SHORTCUT = 'Alt+Space';

const VALID_ANCHORS = new Set<TodoBarAnchor>([
  'top-center',
  'top-right',
  'top-left',
  'bottom-right',
  'bottom-left',
]);

export interface TodoBarPrefs {
  visible: boolean;
  anchor: TodoBarAnchor;
  shortcut: string;
}

const DEFAULT_PREFS: TodoBarPrefs = {
  visible: true,
  anchor: 'top-center',
  shortcut: DEFAULT_TODOBAR_SHORTCUT,
};

/**
 * Computes anchored, display-clamped logical bounds for the To-Do Bar window.
 * Pure function so geometry is 100% unit-testable across multi-monitor and small screens.
 */
export function computeTodoBarBounds(
  workArea: Rectangle,
  expanded: boolean,
  anchor: TodoBarAnchor
): Rectangle {
  const desiredWidth = expanded ? TODOBAR_PANEL_WIDTH : TODOBAR_PILL_WIDTH;
  const desiredHeight = expanded ? TODOBAR_PANEL_HEIGHT : TODOBAR_PILL_HEIGHT;

  const maxWidth = Math.max(240, workArea.width - TODOBAR_EDGE_INSET * 2);
  const maxHeight = Math.max(
    TODOBAR_PILL_HEIGHT,
    workArea.height - TODOBAR_EDGE_INSET * 2
  );

  const width = Math.min(desiredWidth, maxWidth);
  const height = Math.min(desiredHeight, maxHeight);

  let x: number;
  let y: number;

  switch (anchor) {
    case 'top-left':
      x = workArea.x + TODOBAR_EDGE_INSET;
      y = workArea.y + TODOBAR_EDGE_INSET;
      break;
    case 'top-right':
      x = workArea.x + workArea.width - width - TODOBAR_EDGE_INSET;
      y = workArea.y + TODOBAR_EDGE_INSET;
      break;
    case 'bottom-left':
      x = workArea.x + TODOBAR_EDGE_INSET;
      y = workArea.y + workArea.height - height - TODOBAR_EDGE_INSET;
      break;
    case 'bottom-right':
      x = workArea.x + workArea.width - width - TODOBAR_EDGE_INSET;
      y = workArea.y + workArea.height - height - TODOBAR_EDGE_INSET;
      break;
    case 'top-center':
    default:
      x = workArea.x + Math.round((workArea.width - width) / 2);
      y = workArea.y + TODOBAR_EDGE_INSET;
      break;
  }

  return { x, y, width, height };
}

/**
 * Loads non-secret To-Do Bar UI preferences from disk with safe defaults.
 */
export function loadTodoBarPrefs(prefsFilePath: string): TodoBarPrefs {
  try {
    const raw = fs.readFileSync(prefsFilePath, 'utf8');
    const parsed = JSON.parse(raw) as Partial<TodoBarPrefs>;
    const visible =
      typeof parsed.visible === 'boolean' ? parsed.visible : DEFAULT_PREFS.visible;
    const anchor =
      typeof parsed.anchor === 'string' && VALID_ANCHORS.has(parsed.anchor as TodoBarAnchor)
        ? (parsed.anchor as TodoBarAnchor)
        : DEFAULT_PREFS.anchor;
    const shortcut =
      typeof parsed.shortcut === 'string' && parsed.shortcut.trim().length > 0
        ? parsed.shortcut.trim()
        : DEFAULT_PREFS.shortcut;
    return { visible, anchor, shortcut };
  } catch {
    return { ...DEFAULT_PREFS };
  }
}

/**
 * Persists non-secret To-Do Bar UI preferences atomically (write temp -> rename).
 */
export function saveTodoBarPrefs(prefsFilePath: string, prefs: TodoBarPrefs): void {
  try {
    const dir = path.dirname(prefsFilePath);
    fs.mkdirSync(dir, { recursive: true });
    const tempPath = `${prefsFilePath}.tmp.${process.pid}`;
    fs.writeFileSync(tempPath, JSON.stringify(prefs, null, 2), 'utf8');
    fs.renameSync(tempPath, prefsFilePath);
  } catch {
    // Non-fatal persistence error (e.g. read-only directory)
  }
}

export interface TodoBarWindowManagerOptions {
  preloadPath: string;
  prefsFilePath: string;
  devServerUrl?: string;
  distHtmlPath: string;
  /** Optional native icon path or NativeImage for Task Manager / Alt+Tab window identity. */
  icon?: string | NativeImage;
  onVisibilityChange?: (visible: boolean) => void;
  /** Invoked whenever To-Do Bar state changes so main process can sync Main Window (`NavRail` & Settings). */
  onStateChange?: (state: TodoBarState) => void;
}

/**
 * Controller owning the floating Woozy To-Do Bar window, bounds, global hotkey,
 * and persisted visibility preference.
 */
export class TodoBarWindowManager {
  private readonly options: TodoBarWindowManagerOptions;
  private win: BrowserWindow | null = null;
  private initPromise: Promise<void> | null = null;
  private prefs: TodoBarPrefs;
  private expanded = false;
  private shortcutRegistered = false;
  private shortcutConflict = false;
  private activeShortcut: string | null = null;
  private disposed = false;
  private screenListenerBound = false;
  private readonly handleDisplayChange = () => {
    this.repositionWindow();
  };

  constructor(options: TodoBarWindowManagerOptions) {
    this.options = options;
    this.prefs = loadTodoBarPrefs(options.prefsFilePath);
  }

  getWindow(): BrowserWindow | null {
    return this.win && !this.win.isDestroyed() ? this.win : null;
  }

  getState(): TodoBarState {
    const bounds = this.getCurrentBounds();
    return {
      visible: this.prefs.visible && Boolean(this.getWindow()?.isVisible()),
      expanded: this.expanded,
      anchor: this.prefs.anchor,
      shortcut: this.prefs.shortcut,
      shortcutRegistered: this.shortcutRegistered,
      shortcutConflict: this.shortcutConflict,
      bounds,
    };
  }

  /**
   * Creates the floating To-Do Bar window, registers the `Alt+Space` global shortcut,
   * and restores its persisted visibility preference.
   */
  async initialize(): Promise<void> {
    if (this.disposed) return;
    if (this.getWindow()) return;
    if (this.initPromise) return this.initPromise;

    const promise = this.performInitialize();
    this.initPromise = promise;
    try {
      await promise;
    } finally {
      if (this.initPromise === promise) {
        this.initPromise = null;
      }
    }
  }

  private async performInitialize(): Promise<void> {
    if (this.disposed) return;

    const { BrowserWindow: ElectronBrowserWindow, screen } = await import('electron');
    const workArea = screen.getPrimaryDisplay().workArea;
    const initialBounds = computeTodoBarBounds(
      workArea,
      this.expanded,
      this.prefs.anchor
    );

    const win = new ElectronBrowserWindow({
      x: initialBounds.x,
      y: initialBounds.y,
      width: initialBounds.width,
      height: initialBounds.height,
      frame: false,
      transparent: true,
      backgroundColor: '#00000000',
      alwaysOnTop: true,
      skipTaskbar: true,
      resizable: false,
      maximizable: false,
      minimizable: false,
      fullscreenable: false,
      hasShadow: false,
      show: false,
      title: 'Woozy To-Do Bar',
      ...(this.options.icon ? { icon: this.options.icon } : {}),
      webPreferences: {
        preload: this.options.preloadPath,
        contextIsolation: true,
        nodeIntegration: false,
        sandbox: true,
        webSecurity: true,
        allowRunningInsecureContent: false,
      },
    });

    win.setAlwaysOnTop(true, 'screen-saver');
    try {
      win.setVisibleOnAllWorkspaces(true, { visibleOnFullScreen: false });
    } catch {
      // setVisibleOnAllWorkspaces options vary by OS
    }

    // Security hardening: never open popups or navigate away from todobar.html
    win.webContents.setWindowOpenHandler(({ url }) => {
      void openExternalSafe(url);
      return { action: 'deny' };
    });
    win.webContents.on('will-navigate', (event, url) => {
      if (
        isAllowedAppNavigationUrl(url, {
          htmlPath: this.options.distHtmlPath,
          devServerUrl: this.options.devServerUrl,
        })
      ) {
        return;
      }
      event.preventDefault();
      void openExternalSafe(url);
    });
    win.webContents.on('will-frame-navigate', (details) => {
      if (details.url === 'about:srcdoc' || details.url === 'about:blank') {
        return;
      }
      if (
        details.isMainFrame &&
        isAllowedAppNavigationUrl(details.url, {
          htmlPath: this.options.distHtmlPath,
          devServerUrl: this.options.devServerUrl,
        })
      ) {
        return;
      }
      details.preventDefault();
      void openExternalSafe(details.url);
    });
    win.webContents.on('will-attach-webview', (event) => {
      event.preventDefault();
    });

    win.once('ready-to-show', () => {
      if (this.disposed || win.isDestroyed()) return;
      if (this.prefs.visible) {
        // Show without stealing focus from user's active window on startup
        if (typeof win.showInactive === 'function') {
          win.showInactive();
        } else {
          win.show();
        }
      }
      this.broadcastState();
    });

    win.on('closed', () => {
      if (this.win === win) {
        this.win = null;
      }
    });

    this.win = win;

    if (this.options.devServerUrl) {
      const base = this.options.devServerUrl.replace(/\/$/, '');
      await win.loadURL(`${base}/todobar.html`);
    } else {
      await win.loadFile(this.options.distHtmlPath);
    }

    if (!this.screenListenerBound) {
      screen.on('display-metrics-changed', this.handleDisplayChange);
      screen.on('display-added', this.handleDisplayChange);
      screen.on('display-removed', this.handleDisplayChange);
      this.screenListenerBound = true;
    }

    await this.registerGlobalShortcut(this.prefs.shortcut);
  }

  /**
   * Registers (or rebinds) the global shortcut (`Alt+Space` by default).
   * Records conflict status gracefully if another app (e.g. PowerToys Run) owns it.
   */
  async registerGlobalShortcut(accelerator: string): Promise<TodoBarState> {
    const trimmed = accelerator.trim() || DEFAULT_TODOBAR_SHORTCUT;
    const { globalShortcut } = await import('electron');

    if (this.activeShortcut) {
      try {
        globalShortcut.unregister(this.activeShortcut);
      } catch {
        // Ignore if already unregistered
      }
      this.activeShortcut = null;
    }

    let ok = false;
    try {
      ok = globalShortcut.register(trimmed, () => {
        void this.handleGlobalHotkey();
      });
    } catch {
      ok = false;
    }

    this.prefs = { ...this.prefs, shortcut: trimmed };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);

    this.shortcutRegistered = ok;
    this.shortcutConflict = !ok;
    this.activeShortcut = ok ? trimmed : null;
    this.broadcastState();
    return this.getState();
  }

  /**
   * Invoked when the global `Alt+Space` hotkey fires.
   */
  async handleGlobalHotkey(): Promise<void> {
    const win = this.getWindow();
    if (!win) {
      await this.initialize();
    }
    const target = this.getWindow();
    if (!target) return;

    if (!target.isVisible()) {
      await this.show();
      await this.setExpanded(true, { focusCapture: true });
      return;
    }

    if (!this.expanded) {
      await this.setExpanded(true, { focusCapture: true });
      return;
    }

    if (target.isFocused()) {
      await this.setExpanded(false);
    } else {
      target.focus();
      target.webContents.send(IPC_CHANNELS.TODOBAR_FOCUS_CAPTURE);
    }
  }

  async show(): Promise<TodoBarState> {
    this.prefs = { ...this.prefs, visible: true };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);

    if (!this.getWindow()) {
      await this.initialize();
    }
    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
      if (typeof win.showInactive === 'function' && !this.expanded) {
        win.showInactive();
      } else {
        win.show();
      }
    }

    this.options.onVisibilityChange?.(true);
    this.broadcastState();
    return this.getState();
  }

  async hide(): Promise<TodoBarState> {
    this.prefs = { ...this.prefs, visible: false };
    this.expanded = false;
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);

    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
      win.hide();
    }

    this.options.onVisibilityChange?.(false);
    this.broadcastState();
    return this.getState();
  }

  async toggle(): Promise<TodoBarState> {
    const win = this.getWindow();
    if (win && win.isVisible()) {
      return this.hide();
    }
    return this.show();
  }

  async expand(): Promise<TodoBarState> {
    return this.setExpanded(true, { focusCapture: true });
  }

  async collapse(): Promise<TodoBarState> {
    return this.setExpanded(false);
  }

  async setExpanded(
    expanded: boolean,
    opts?: { focusCapture?: boolean }
  ): Promise<TodoBarState> {
    this.expanded = expanded;

    if (expanded && !this.prefs.visible) {
      this.prefs = { ...this.prefs, visible: true };
      saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
      this.options.onVisibilityChange?.(true);
    }

    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
      if (expanded) {
        if (!win.isVisible()) {
          win.show();
        }
        win.focus();
        if (opts?.focusCapture) {
          win.webContents.send(IPC_CHANNELS.TODOBAR_FOCUS_CAPTURE);
        }
      }
    }

    this.broadcastState();
    return this.getState();
  }

  async setAnchor(anchor: TodoBarAnchor): Promise<TodoBarState> {
    if (!VALID_ANCHORS.has(anchor)) {
      return this.getState();
    }
    this.prefs = { ...this.prefs, anchor };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
    this.repositionWindow();
    this.broadcastState();
    return this.getState();
  }

  /**
   * Cleans up global shortcuts, screen listeners, and destroys the floating window.
   */
  async dispose(): Promise<void> {
    this.disposed = true;
    try {
      const { globalShortcut, screen } = await import('electron');
      if (this.activeShortcut) {
        globalShortcut.unregister(this.activeShortcut);
        this.activeShortcut = null;
      }
      if (this.screenListenerBound) {
        screen.removeListener('display-metrics-changed', this.handleDisplayChange);
        screen.removeListener('display-added', this.handleDisplayChange);
        screen.removeListener('display-removed', this.handleDisplayChange);
        this.screenListenerBound = false;
      }
    } catch {
      // Ignore cleanup errors during shutdown
    }

    const win = this.getWindow();
    if (win) {
      win.destroy();
    }
    this.win = null;
  }

  private getCurrentBounds(): Rectangle {
    const win = this.getWindow();
    if (win) {
      return win.getBounds();
    }
    return {
      x: 0,
      y: TODOBAR_EDGE_INSET,
      width: this.expanded ? TODOBAR_PANEL_WIDTH : TODOBAR_PILL_WIDTH,
      height: this.expanded ? TODOBAR_PANEL_HEIGHT : TODOBAR_PILL_HEIGHT,
    };
  }

  private repositionWindow(): void {
    const win = this.getWindow();
    if (!win) return;
    this.applyBoundsSync(win);
    this.broadcastState();
  }

  private applyBoundsSync(win: BrowserWindow): void {
    if (win.isDestroyed()) return;
    // Synchronously import screen from Electron main cache
    // eslint-disable-next-line @typescript-eslint/no-require-imports
    const electron = require('electron') as typeof import('electron');
    const workArea = electron.screen.getPrimaryDisplay().workArea;
    const target = computeTodoBarBounds(workArea, this.expanded, this.prefs.anchor);

    try {
      // Temporarily toggle resizable around setBounds so Windows never clamps size changes.
      win.setResizable(true);
      win.setBounds(target, false);
      win.setResizable(false);
      win.setAlwaysOnTop(true, 'screen-saver');
    } catch {
      // Non-fatal bounds error during window teardown
    }
  }

  private broadcastState(): void {
    const state = this.getState();
    const win = this.getWindow();
    if (win && !win.webContents.isDestroyed()) {
      win.webContents.send(IPC_CHANNELS.TODOBAR_STATE_CHANGED, state);
    }
    this.options.onStateChange?.(state);
  }
}
