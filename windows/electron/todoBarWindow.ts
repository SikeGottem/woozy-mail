/**
 * Manages the floating Woozy To-Do Bar Electron BrowserWindow (`todobar.html`):
 * - Frameless, transparent, non-intrusive always-on-top ('floating'), skipTaskbar, non-resizable
 * - Multi-monitor anchored & clamped within target display workArea (displayId persisted + mixed-DPI verified)
 * - Smoothly transitions between compact pill (320×48) and expanded task panel (440×580)
 * - Auto-collapses on outside click (blur) and 12s idle when unpinned
 * - OS-level Cursor Sidestep controller (CursorIntent.swift port) sliding the native window aside cleanly
 * - Responds to global shortcut (`Alt+Space` default, rebindable, cleanly disableable, 15s conflict retry)
 * - Re-asserts floating z-order on Windows resume/unlock and respects fullscreen apps
 * - Flushes unsaved sticky notes before teardown & persists prefs atomically with Windows lock retry
 */

import fs from 'node:fs';
import path from 'node:path';
import type { BrowserWindow, Display, NativeImage, Rectangle } from 'electron';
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
export const TODOBAR_IDLE_COLLAPSE_MS = 12_000;
export const TODOBAR_BLUR_DEBOUNCE_MS = 120;
export const TODOBAR_SHORTCUT_RETRY_MS = 15_000;
export const TODOBAR_FLUSH_TIMEOUT_MS = 1_500;

const VALID_ANCHORS = new Set<TodoBarAnchor>([
  'top-center',
  'top-right',
  'top-left',
  'bottom-right',
  'bottom-left',
]);

const ALL_ANCHORS: readonly TodoBarAnchor[] = [
  'top-left',
  'top-center',
  'top-right',
  'bottom-left',
  'bottom-right',
];

export interface TodoBarPrefs {
  visible: boolean;
  anchor: TodoBarAnchor;
  shortcut: string;
  /** Optional persisted Electron display ID for multi-monitor positioning (W-1). */
  displayId?: number;
  /** Optional pinned preference keeping the expanded panel open across blurs (W-2). */
  pinned?: boolean;
  /** Optional step-aside toggle enabling native cursor sidestep (W-3). */
  stepAside?: boolean;
}

const DEFAULT_PREFS: TodoBarPrefs = {
  visible: true,
  anchor: 'top-center',
  shortcut: DEFAULT_TODOBAR_SHORTCUT,
};

export interface DisplayLike {
  readonly id: number;
  readonly workArea: Rectangle;
  readonly bounds?: Rectangle;
  readonly scaleFactor?: number;
}

export interface Point2D {
  readonly x: number;
  readonly y: number;
}

export interface CursorSample {
  readonly x: number;
  readonly y: number;
  readonly timestampMs: number;
}

export type CursorIntent = 'away' | 'forBar' | 'passing';

/**
 * Resolves the target display by persisted `displayId`, falling back cleanly to `primary`
 * whenever the monitor was disconnected (W-1).
 */
export function resolveTargetDisplay<T extends DisplayLike>(
  displays: readonly T[],
  primary: T,
  preferredDisplayId?: number | null
): T {
  if (typeof preferredDisplayId === 'number' && Number.isFinite(preferredDisplayId)) {
    const found = displays.find((d) => d.id === preferredDisplayId);
    if (found) return found;
  }
  return primary;
}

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
 * Snaps an arbitrary dropped window position to the nearest supported screen anchor (W-1).
 */
export function snapPositionToNearestAnchor(
  windowRect: Pick<Rectangle, 'x' | 'y' | 'width' | 'height'>,
  workArea: Rectangle,
  expanded = false
): TodoBarAnchor {
  const winCenterX = windowRect.x + windowRect.width / 2;
  const winCenterY = windowRect.y + windowRect.height / 2;

  let bestAnchor: TodoBarAnchor = 'top-center';
  let bestDistSq = Number.POSITIVE_INFINITY;

  for (const anchor of ALL_ANCHORS) {
    const candidate = computeTodoBarBounds(workArea, expanded, anchor);
    const candCenterX = candidate.x + candidate.width / 2;
    const candCenterY = candidate.y + candidate.height / 2;
    const dx = winCenterX - candCenterX;
    const dy = winCenterY - candCenterY;
    const distSq = dx * dx + dy * dy;
    if (distSq < bestDistSq) {
      bestDistSq = distSq;
      bestAnchor = anchor;
    }
  }
  return bestAnchor;
}

/**
 * Sets BrowserWindow bounds and verifies actual bounds against target to fix
 * mixed-DPI Windows cross-monitor scaling drift (W-1).
 */
export function applyBoundsWithDpiVerification(
  win: Pick<BrowserWindow, 'setResizable' | 'setBounds' | 'getBounds'>,
  target: Rectangle
): Rectangle {
  win.setResizable(true);
  win.setBounds(target, false);
  const actual = win.getBounds();
  if (
    Math.abs(actual.x - target.x) > 2 ||
    Math.abs(actual.y - target.y) > 2 ||
    Math.abs(actual.width - target.width) > 2 ||
    Math.abs(actual.height - target.height) > 2
  ) {
    // Re-apply once after Windows adopts the destination monitor's DPI scale factor
    win.setBounds(target, false);
  }
  win.setResizable(false);
  return win.getBounds();
}

// MARK: - Cursor Sidestep Pure Geometry (Port of Sources/WoozyTodoCore/CursorIntent.swift — W-3)

const CURSOR_APPROACH_RADIUS = 140;
const CURSOR_PASSING_SPEED_PX_S = 260;
const CURSOR_DWELL_SPEED_PX_S = 80;
const CURSOR_DWELL_MS = 180;
const CURSOR_SIDESTEP_GAP = 16;

function distanceToRect(point: Point2D, rect: Rectangle): number {
  const dx = Math.max(rect.x - point.x, 0, point.x - (rect.x + rect.width));
  const dy = Math.max(rect.y - point.y, 0, point.y - (rect.y + rect.height));
  return Math.hypot(dx, dy);
}

/**
 * Classifies cursor trajectory near the collapsed pill (`away`, `forBar`, or `passing`).
 * - `away`: cursor is outside the 140px interaction halo.
 * - `forBar`: cursor is dwelling/slowing on or right beside the pill to click it.
 * - `passing`: cursor is sweeping swiftly near/across the pill's space toward content behind it.
 */
export function readCursorIntent(
  cursor: Point2D,
  pillRect: Rectangle,
  samples: readonly CursorSample[],
  nowMs: number
): CursorIntent {
  const dist = distanceToRect(cursor, pillRect);
  if (dist > CURSOR_APPROACH_RADIUS) {
    return 'away';
  }

  const recent = samples.filter((s) => nowMs - s.timestampMs <= 240);
  if (recent.length < 2) {
    return dist <= 12 ? 'forBar' : 'away';
  }

  const oldest = recent[0];
  const newest = recent[recent.length - 1];
  const dtSec = Math.max(0.016, (newest.timestampMs - oldest.timestampMs) / 1000);
  const vx = (newest.x - oldest.x) / dtSec;
  const vy = (newest.y - oldest.y) / dtSec;
  const speed = Math.hypot(vx, vy);

  // Dwelling or decelerating directly over the pill -> user wants to click the pill
  if (speed <= CURSOR_DWELL_SPEED_PX_S && newest.timestampMs - oldest.timestampMs >= CURSOR_DWELL_MS) {
    return 'forBar';
  }

  // Sweeping rapidly near the pill -> step aside so content underneath is reachable
  if (speed >= CURSOR_PASSING_SPEED_PX_S) {
    return 'passing';
  }

  // Moderate approach from outside the pill toward the top bar region
  if (dist > 8 && dist <= 72 && speed > CURSOR_DWELL_SPEED_PX_S) {
    const pillCenterX = pillRect.x + pillRect.width / 2;
    const pillCenterY = pillRect.y + pillRect.height / 2;
    const toCenterX = pillCenterX - newest.x;
    const toCenterY = pillCenterY - newest.y;
    const toCenterLen = Math.max(1, Math.hypot(toCenterX, toCenterY));
    const cosAngle = (vx * toCenterX + vy * toCenterY) / (speed * toCenterLen);
    // Moving tangentially or glancing past the pill -> passing
    if (cosAngle < 0.7) {
      return 'passing';
    }
  }

  return 'forBar';
}

/**
 * Computes a safe horizontal (or vertical fallback) OS window offset to dodge a passing cursor
 * without ever leaving `workArea` (W-3).
 */
export function computeStepAsideOffset(
  pillRect: Rectangle,
  workArea: Rectangle,
  anchor: TodoBarAnchor,
  cursor?: Point2D
): Point2D {
  const shift = pillRect.width + CURSOR_SIDESTEP_GAP;
  const leftX = pillRect.x - shift;
  const rightX = pillRect.x + shift;
  const canGoLeft = leftX >= workArea.x + TODOBAR_EDGE_INSET;
  const canGoRight = rightX + pillRect.width <= workArea.x + workArea.width - TODOBAR_EDGE_INSET;

  if (anchor === 'top-left' || anchor === 'bottom-left') {
    if (canGoRight) return { x: rightX, y: pillRect.y };
  } else if (anchor === 'top-right' || anchor === 'bottom-right') {
    if (canGoLeft) return { x: leftX, y: pillRect.y };
  } else {
    // top-center: dodge away from cursor side when possible
    const pillCenterX = pillRect.x + pillRect.width / 2;
    const preferRight = cursor ? cursor.x <= pillCenterX : true;
    if (preferRight && canGoRight) return { x: rightX, y: pillRect.y };
    if (!preferRight && canGoLeft) return { x: leftX, y: pillRect.y };
    if (canGoRight) return { x: rightX, y: pillRect.y };
    if (canGoLeft) return { x: leftX, y: pillRect.y };
  }

  // Narrow-screen fallback: dodge vertically
  const downY = pillRect.y + pillRect.height + CURSOR_SIDESTEP_GAP;
  const upY = pillRect.y - pillRect.height - CURSOR_SIDESTEP_GAP;
  if (downY + pillRect.height <= workArea.y + workArea.height - TODOBAR_EDGE_INSET) {
    return { x: pillRect.x, y: downY };
  }
  if (upY >= workArea.y + TODOBAR_EDGE_INSET) {
    return { x: pillRect.x, y: upY };
  }
  return { x: pillRect.x, y: pillRect.y };
}

/**
 * Stateful OS-level cursor sidestep controller (unit-testable without Electron).
 */
export class CursorSidestepController {
  private samples: CursorSample[] = [];
  private sidestepped = false;
  private clearSinceMs: number | null = null;

  isSidestepped(): boolean {
    return this.sidestepped;
  }

  reset(): void {
    this.samples = [];
    this.sidestepped = false;
    this.clearSinceMs = null;
  }

  /**
   * Feeds a cursor sample and returns the target window `(x, y)` if position should change,
   * or `null` if the window should remain where it is.
   */
  step(params: {
    cursor: Point2D;
    homeRect: Rectangle;
    workArea: Rectangle;
    anchor: TodoBarAnchor;
    nowMs: number;
    enabled: boolean;
    needsAttention?: boolean;
  }): { target: Point2D; sidestepped: boolean } | null {
    const { cursor, homeRect, workArea, anchor, nowMs, enabled, needsAttention = false } = params;

    if (!enabled || needsAttention) {
      if (this.sidestepped) {
        this.reset();
        return { target: { x: homeRect.x, y: homeRect.y }, sidestepped: false };
      }
      return null;
    }

    this.samples.push({ x: cursor.x, y: cursor.y, timestampMs: nowMs });
    if (this.samples.length > 16) {
      this.samples = this.samples.slice(-16);
    }

    const intent = readCursorIntent(cursor, homeRect, this.samples, nowMs);

    if (!this.sidestepped) {
      if (intent === 'passing') {
        const dodged = computeStepAsideOffset(homeRect, workArea, anchor, cursor);
        if (dodged.x !== homeRect.x || dodged.y !== homeRect.y) {
          this.sidestepped = true;
          this.clearSinceMs = null;
          return { target: dodged, sidestepped: true };
        }
      }
      return null;
    }

    // Already sidestepped: return home once cursor leaves the home halo for >= 240ms
    const distFromHome = distanceToRect(cursor, homeRect);
    if (distFromHome > CURSOR_APPROACH_RADIUS) {
      if (this.clearSinceMs === null) {
        this.clearSinceMs = nowMs;
      } else if (nowMs - this.clearSinceMs >= 240) {
        this.sidestepped = false;
        this.clearSinceMs = null;
        return { target: { x: homeRect.x, y: homeRect.y }, sidestepped: false };
      }
    } else {
      this.clearSinceMs = null;
    }

    return null;
  }
}

/**
 * Loads non-secret To-Do Bar UI preferences from disk with safe defaults.
 * Preserves exact 3-field shape when optional fields were never saved.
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
    // Empty string explicitly represents a disabled global shortcut (W-5); missing/non-string uses default.
    const shortcut =
      typeof parsed.shortcut === 'string'
        ? parsed.shortcut.trim()
        : DEFAULT_PREFS.shortcut;

    const result: TodoBarPrefs = { visible, anchor, shortcut };
    if (typeof parsed.displayId === 'number' && Number.isFinite(parsed.displayId)) {
      result.displayId = parsed.displayId;
    }
    if (typeof parsed.pinned === 'boolean') {
      result.pinned = parsed.pinned;
    }
    if (typeof parsed.stepAside === 'boolean') {
      result.stepAside = parsed.stepAside;
    }
    return result;
  } catch {
    return { ...DEFAULT_PREFS };
  }
}

function busyWaitMs(ms: number): void {
  const end = Date.now() + ms;
  while (Date.now() < end) {
    // Brief synchronous backoff for Windows Defender / file-lock retry on atomic prefs rename
  }
}

/**
 * Persists non-secret To-Do Bar UI preferences atomically (write temp -> rename)
 * with retry on transient Windows EPERM / EBUSY / EACCES sharing locks (S-5).
 */
export function saveTodoBarPrefs(prefsFilePath: string, prefs: TodoBarPrefs): void {
  const dir = path.dirname(prefsFilePath);
  const tempPath = `${prefsFilePath}.tmp.${process.pid}.${Date.now()}`;
  try {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(tempPath, JSON.stringify(prefs, null, 2), 'utf8');
    const backoffs = [20, 40, 60, 80, 100];
    for (let attempt = 0; attempt <= backoffs.length; attempt += 1) {
      try {
        fs.renameSync(tempPath, prefsFilePath);
        return;
      } catch (err) {
        const code = (err as NodeJS.ErrnoException | undefined)?.code;
        const retryable = code === 'EPERM' || code === 'EBUSY' || code === 'EACCES';
        if (!retryable || attempt === backoffs.length) {
          throw err;
        }
        busyWaitMs(backoffs[attempt]);
      }
    }
  } catch {
    try {
      if (fs.existsSync(tempPath)) fs.unlinkSync(tempPath);
    } catch {
      // Ignore cleanup failure
    }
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
  /** Optional Windows fullscreen probe so bar auto-hides over fullscreen videos/presentations (W-4). */
  checkForegroundFullscreen?: () => Promise<{
    isFullscreen: boolean;
    monitorRect?: Rectangle | null;
  }>;
}

/**
 * Controller owning the floating Woozy To-Do Bar window, multi-monitor bounds,
 * native cursor sidestep, auto-collapse timers, global hotkey, and persisted preferences.
 */
export class TodoBarWindowManager {
  private readonly options: TodoBarWindowManagerOptions;
  private win: BrowserWindow | null = null;
  private initPromise: Promise<void> | null = null;
  private prefs: TodoBarPrefs;
  private expanded = false;
  private pinned = false;
  private stepAside = true;
  private needsAttention = false;
  private reduceMotion = false;
  private fullscreenHidden = false;
  private shortcutRegistered = false;
  private shortcutConflict = false;
  private activeShortcut: string | null = null;
  private disposed = false;
  private isProgrammaticMove = false;
  private screenListenerBound = false;
  private powerListenerBound = false;

  private blurTimer: ReturnType<typeof setTimeout> | null = null;
  private idleTimer: ReturnType<typeof setTimeout> | null = null;
  private moveSnapTimer: ReturnType<typeof setTimeout> | null = null;
  private shortcutRetryTimer: ReturnType<typeof setInterval> | null = null;
  private sidestepTimer: ReturnType<typeof setTimeout> | null = null;
  private fullscreenTimer: ReturnType<typeof setInterval> | null = null;
  private readonly sidestepController = new CursorSidestepController();

  private readonly handleDisplayChange = () => {
    this.sidestepController.reset();
    this.repositionWindow();
  };

  private readonly handlePowerResume = () => {
    const win = this.getWindow();
    if (!win || this.disposed) return;
    this.sidestepController.reset();
    this.applyBoundsSync(win);
    try {
      win.setAlwaysOnTop(true, 'floating');
    } catch {
      // Non-fatal on teardown
    }
    this.broadcastState();
  };

  constructor(options: TodoBarWindowManagerOptions) {
    this.options = options;
    this.prefs = loadTodoBarPrefs(options.prefsFilePath);
    this.pinned = this.prefs.pinned === true;
    this.stepAside = this.prefs.stepAside !== false;
  }

  getWindow(): BrowserWindow | null {
    return this.win && !this.win.isDestroyed() ? this.win : null;
  }

  getState(): TodoBarState {
    const bounds = this.getCurrentBounds();
    return {
      visible:
        this.prefs.visible &&
        !this.fullscreenHidden &&
        Boolean(this.getWindow()?.isVisible()),
      expanded: this.expanded,
      anchor: this.prefs.anchor,
      shortcut: this.prefs.shortcut,
      shortcutRegistered: this.shortcutRegistered,
      shortcutConflict: this.shortcutConflict,
      bounds,
    };
  }

  isPinned(): boolean {
    return this.pinned;
  }

  setPinned(pinned: boolean): void {
    this.pinned = pinned;
    this.prefs = { ...this.prefs, pinned };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
    if (pinned) {
      this.clearBlurTimer();
      this.clearIdleTimer();
    } else if (this.expanded) {
      this.resetIdleTimer();
    }
  }

  setStepAside(enabled: boolean): void {
    this.stepAside = enabled;
    this.prefs = { ...this.prefs, stepAside: enabled };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
    if (!enabled) {
      this.restoreFromSidestep();
      this.stopSidestepPolling();
    } else {
      this.scheduleSidestepPoll();
    }
  }

  setNeedsAttention(needsAttention: boolean): void {
    this.needsAttention = needsAttention;
    if (needsAttention) {
      this.restoreFromSidestep();
    }
  }

  setReduceMotion(reduceMotion: boolean): void {
    this.reduceMotion = reduceMotion;
    if (reduceMotion) {
      this.restoreFromSidestep();
    }
  }

  /**
   * Temporarily hides or restores the floating bar when a fullscreen app covers its monitor
   * without mutating the user's persisted `visible` preference (W-4).
   */
  setFullscreenHidden(hidden: boolean): void {
    if (this.fullscreenHidden === hidden) return;
    this.fullscreenHidden = hidden;
    const win = this.getWindow();
    if (!win) return;
    if (hidden) {
      if (win.isVisible()) win.hide();
    } else if (this.prefs.visible && !win.isVisible()) {
      this.applyBoundsSync(win);
      if (typeof win.showInactive === 'function') {
        win.showInactive();
      } else {
        win.show();
      }
    }
    this.broadcastState();
  }

  /**
   * Creates the floating To-Do Bar window, registers the global shortcut,
   * binds multi-monitor, blur, powerMonitor & cursor sidestep hooks, and restores visibility.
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

    const { BrowserWindow: ElectronBrowserWindow, powerMonitor, screen } = await import(
      'electron'
    );
    const targetDisplay = resolveTargetDisplay(
      screen.getAllDisplays(),
      screen.getPrimaryDisplay(),
      this.prefs.displayId
    );
    const initialBounds = computeTodoBarBounds(
      targetDisplay.workArea,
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

    // W-4: Non-intrusive 'floating' level (never 'screen-saver' above UAC / lock screen / fullscreen video)
    win.setAlwaysOnTop(true, 'floating');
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

    // W-5 & W-2: Prevent Windows hidden system menu on Alt+Space & reset idle timer on user input
    win.webContents.on('before-input-event', (event, input) => {
      if (input.alt && (input.key === ' ' || input.code === 'Space')) {
        event.preventDefault();
      }
      if (this.expanded) {
        this.resetIdleTimer();
      }
    });

    // W-2: Auto-collapse expanded panel on outside click (window blur) unless pinned
    win.on('blur', () => {
      if (!this.expanded || this.disposed) return;
      this.clearBlurTimer();
      this.blurTimer = setTimeout(() => {
        this.blurTimer = null;
        void this.maybeCollapseAfterBlur();
      }, TODOBAR_BLUR_DEBOUNCE_MS);
    });

    win.on('focus', () => {
      this.clearBlurTimer();
      if (this.expanded) {
        this.resetIdleTimer();
      }
    });

    // W-1: Snap native drags to nearest screen edge/corner & persist target monitor displayId
    win.on('moved', () => {
      if (this.isProgrammaticMove || this.disposed) return;
      if (this.moveSnapTimer) clearTimeout(this.moveSnapTimer);
      this.moveSnapTimer = setTimeout(() => {
        this.moveSnapTimer = null;
        const cur = this.getWindow();
        if (!cur || this.isProgrammaticMove) return;
        const b = cur.getBounds();
        void this.commitWindowPosition(b.x, b.y);
      }, 140);
    });

    win.once('ready-to-show', () => {
      if (this.disposed || win.isDestroyed()) return;
      if (this.prefs.visible && !this.fullscreenHidden) {
        // W-6: Non-activating reveal so startup never steals taskbar/active app focus
        if (typeof win.showInactive === 'function') {
          win.showInactive();
        } else {
          win.show();
        }
      }
      this.scheduleSidestepPoll();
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

    if (!this.powerListenerBound && powerMonitor) {
      try {
        powerMonitor.on('resume', this.handlePowerResume);
        powerMonitor.on('unlock-screen', this.handlePowerResume);
        this.powerListenerBound = true;
      } catch {
        // Ignore in mocked/headless Electron environments
      }
    }

    if (this.options.checkForegroundFullscreen && !this.fullscreenTimer) {
      this.fullscreenTimer = setInterval(() => {
        void this.pollFullscreenState();
      }, 2_000);
    }

    await this.registerGlobalShortcut(this.prefs.shortcut);
  }

  /**
   * Registers, rebinds, or cleanly disables the global shortcut (W-5).
   * Passing `null`, `""`, or `"off"` unregisters without falling back to `Alt+Space`.
   */
  async registerGlobalShortcut(accelerator: string | null): Promise<TodoBarState> {
    const raw = accelerator === null ? '' : accelerator.trim();
    const disabling = raw.length === 0 || raw.toLowerCase() === 'off';
    const { globalShortcut } = await import('electron');

    this.stopShortcutRetry();

    if (this.activeShortcut) {
      try {
        globalShortcut.unregister(this.activeShortcut);
      } catch {
        // Ignore if already unregistered
      }
      this.activeShortcut = null;
    }

    if (disabling) {
      this.prefs = { ...this.prefs, shortcut: '' };
      saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
      this.shortcutRegistered = false;
      this.shortcutConflict = false;
      this.broadcastState();
      return this.getState();
    }

    let ok = false;
    try {
      ok = globalShortcut.register(raw, () => {
        void this.handleGlobalHotkey();
      });
    } catch {
      ok = false;
    }

    this.prefs = { ...this.prefs, shortcut: raw };
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);

    this.shortcutRegistered = ok;
    this.shortcutConflict = !ok;
    this.activeShortcut = ok ? raw : null;

    if (!ok) {
      this.startShortcutRetry(raw);
    }

    this.broadcastState();
    return this.getState();
  }

  /**
   * Invoked when the global hotkey fires (W-5: single-press collapse when already expanded).
   */
  async handleGlobalHotkey(): Promise<void> {
    const win = this.getWindow();
    if (!win) {
      await this.initialize();
    }
    const target = this.getWindow();
    if (!target) return;

    if (!target.isVisible()) {
      this.fullscreenHidden = false;
      await this.show({ activate: true });
      await this.setExpanded(true, { focusCapture: true, activate: true });
      return;
    }

    if (!this.expanded) {
      await this.setExpanded(true, { focusCapture: true, activate: true });
      return;
    }

    // W-5: Single press always collapses when expanded & visible (even if unfocused)
    await this.setExpanded(false);
  }

  async show(opts?: { activate?: boolean }): Promise<TodoBarState> {
    this.prefs = { ...this.prefs, visible: true };
    this.fullscreenHidden = false;
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);

    if (!this.getWindow()) {
      await this.initialize();
    }
    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
      const shouldActivate = opts?.activate === true || this.expanded;
      if (!shouldActivate && typeof win.showInactive === 'function') {
        win.showInactive();
      } else {
        win.show();
      }
    }

    this.scheduleSidestepPoll();
    this.options.onVisibilityChange?.(true);
    this.broadcastState();
    return this.getState();
  }

  async hide(): Promise<TodoBarState> {
    this.prefs = { ...this.prefs, visible: false };
    this.expanded = false;
    this.clearBlurTimer();
    this.clearIdleTimer();
    this.stopSidestepPolling();
    this.sidestepController.reset();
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
    return this.setExpanded(true, { focusCapture: true, activate: true });
  }

  async collapse(): Promise<TodoBarState> {
    return this.setExpanded(false);
  }

  async setExpanded(
    expanded: boolean,
    opts?: { focusCapture?: boolean; activate?: boolean }
  ): Promise<TodoBarState> {
    this.expanded = expanded;
    this.clearBlurTimer();
    this.sidestepController.reset();

    if (expanded && !this.prefs.visible) {
      this.prefs = { ...this.prefs, visible: true };
      saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
      this.options.onVisibilityChange?.(true);
    }

    if (expanded) {
      this.stopSidestepPolling();
      this.resetIdleTimer();
    } else {
      this.clearIdleTimer();
      this.scheduleSidestepPoll();
    }

    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
      if (expanded) {
        const shouldActivate = opts?.activate !== false;
        if (!win.isVisible()) {
          if (!shouldActivate && typeof win.showInactive === 'function') {
            win.showInactive();
          } else {
            win.show();
          }
        }
        if (shouldActivate) {
          win.focus();
        }
        if (opts?.focusCapture) {
          win.webContents.send(IPC_CHANNELS.TODOBAR_FOCUS_CAPTURE);
        }
      }
    }

    this.broadcastState();
    return this.getState();
  }

  async setAnchor(anchor: TodoBarAnchor, displayId?: number): Promise<TodoBarState> {
    if (!VALID_ANCHORS.has(anchor)) {
      return this.getState();
    }
    const nextPrefs: TodoBarPrefs = { ...this.prefs, anchor };
    if (typeof displayId === 'number' && Number.isFinite(displayId)) {
      nextPrefs.displayId = displayId;
    }
    this.prefs = nextPrefs;
    this.sidestepController.reset();
    saveTodoBarPrefs(this.options.prefsFilePath, this.prefs);
    this.repositionWindow();
    this.broadcastState();
    return this.getState();
  }

  /**
   * Commits a dragged window drop to the nearest anchor on the monitor where it landed (W-1).
   */
  async commitWindowPosition(x: number, y: number): Promise<TodoBarState> {
    const win = this.getWindow();
    const width = win ? win.getBounds().width : this.expanded ? TODOBAR_PANEL_WIDTH : TODOBAR_PILL_WIDTH;
    const height = win ? win.getBounds().height : this.expanded ? TODOBAR_PANEL_HEIGHT : TODOBAR_PILL_HEIGHT;

    let displayId = this.prefs.displayId;
    let workArea: Rectangle = { x: 0, y: 0, width: 1920, height: 1080 };
    try {
      const { screen } = await import('electron');
      const matched = screen.getDisplayMatching({ x: Math.round(x), y: Math.round(y), width, height });
      displayId = matched.id;
      workArea = matched.workArea;
    } catch {
      // Headless fallback
    }

    const snappedAnchor = snapPositionToNearestAnchor(
      { x, y, width, height },
      workArea,
      this.expanded
    );
    return this.setAnchor(snappedAnchor, displayId);
  }

  /**
   * Flushes any pending renderer sticky note edits (bounded by 1500ms — W-6),
   * cleans up shortcuts/timers/listeners, and destroys the floating window.
   */
  async dispose(): Promise<void> {
    this.disposed = true;
    this.clearBlurTimer();
    this.clearIdleTimer();
    this.stopShortcutRetry();
    this.stopSidestepPolling();
    if (this.moveSnapTimer) {
      clearTimeout(this.moveSnapTimer);
      this.moveSnapTimer = null;
    }
    if (this.fullscreenTimer) {
      clearInterval(this.fullscreenTimer);
      this.fullscreenTimer = null;
    }

    // W-6: Best-effort sticky note flush before destroying the BrowserWindow
    const existingWin = this.getWindow();
    if (existingWin && !existingWin.webContents.isDestroyed()) {
      await this.flushRendererBeforeQuit(existingWin);
    }

    try {
      const { globalShortcut, powerMonitor, screen } = await import('electron');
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
      if (this.powerListenerBound && powerMonitor) {
        powerMonitor.removeListener('resume', this.handlePowerResume);
        powerMonitor.removeListener('unlock-screen', this.handlePowerResume);
        this.powerListenerBound = false;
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

  private async flushRendererBeforeQuit(win: BrowserWindow): Promise<void> {
    try {
      const flushPromise = win.webContents.executeJavaScript(
        'typeof window.__woozyTodoBarFlush === "function" ? Promise.resolve(window.__woozyTodoBarFlush()) : true',
        true
      );
      await Promise.race([
        flushPromise,
        new Promise<void>((resolve) => setTimeout(resolve, TODOBAR_FLUSH_TIMEOUT_MS)),
      ]);
    } catch {
      // Non-fatal during shutdown
    }
  }

  private async syncRendererDatasetFlags(win: BrowserWindow): Promise<void> {
    if (win.isDestroyed() || win.webContents.isDestroyed()) return;
    try {
      const flags = (await win.webContents.executeJavaScript(
        `(() => {
          const d = document.documentElement && document.documentElement.dataset;
          return d ? {
            pinned: d.todobarPinned,
            stepAside: d.todobarStepAside,
            needsAttention: d.todobarNeedsAttention,
            reduceMotion: d.todobarReduceMotion
          } : null;
        })()`,
        true
      )) as {
        pinned?: string;
        stepAside?: string;
        needsAttention?: string;
        reduceMotion?: string;
      } | null;
      if (!flags) return;
      if (flags.pinned === 'true' || flags.pinned === 'false') {
        this.pinned = flags.pinned === 'true';
      }
      if (flags.stepAside === 'true' || flags.stepAside === 'false') {
        this.stepAside = flags.stepAside === 'true';
      }
      if (flags.needsAttention === 'true' || flags.needsAttention === 'false') {
        this.needsAttention = flags.needsAttention === 'true';
      }
      if (flags.reduceMotion === 'true' || flags.reduceMotion === 'false') {
        this.reduceMotion = flags.reduceMotion === 'true';
      }
    } catch {
      // Ignore if renderer hasn't loaded yet
    }
  }

  private async maybeCollapseAfterBlur(): Promise<void> {
    const win = this.getWindow();
    if (!win || !this.expanded || this.disposed) return;
    await this.syncRendererDatasetFlags(win);
    if (!this.expanded || this.pinned || win.isFocused()) return;
    await this.setExpanded(false);
  }

  private clearBlurTimer(): void {
    if (this.blurTimer) {
      clearTimeout(this.blurTimer);
      this.blurTimer = null;
    }
  }

  private clearIdleTimer(): void {
    if (this.idleTimer) {
      clearTimeout(this.idleTimer);
      this.idleTimer = null;
    }
  }

  private resetIdleTimer(): void {
    this.clearIdleTimer();
    if (!this.expanded || this.pinned || this.disposed) return;
    this.idleTimer = setTimeout(() => {
      this.idleTimer = null;
      void this.maybeCollapseAfterIdle();
    }, TODOBAR_IDLE_COLLAPSE_MS);
  }

  private async maybeCollapseAfterIdle(): Promise<void> {
    const win = this.getWindow();
    if (!win || !this.expanded || this.disposed) return;
    await this.syncRendererDatasetFlags(win);
    if (!this.expanded || this.pinned) return;
    await this.setExpanded(false);
  }

  private startShortcutRetry(accelerator: string): void {
    this.stopShortcutRetry();
    this.shortcutRetryTimer = setInterval(() => {
      if (this.disposed || !this.shortcutConflict || this.prefs.shortcut !== accelerator) {
        this.stopShortcutRetry();
        return;
      }
      void import('electron')
        .then(({ globalShortcut }) => {
          let ok = false;
          try {
            ok = globalShortcut.register(accelerator, () => {
              void this.handleGlobalHotkey();
            });
          } catch {
            ok = false;
          }
          if (ok) {
            this.shortcutRegistered = true;
            this.shortcutConflict = false;
            this.activeShortcut = accelerator;
            this.stopShortcutRetry();
            this.broadcastState();
          }
        })
        .catch(() => {
          // Retry next interval
        });
    }, TODOBAR_SHORTCUT_RETRY_MS);
  }

  private stopShortcutRetry(): void {
    if (this.shortcutRetryTimer) {
      clearInterval(this.shortcutRetryTimer);
      this.shortcutRetryTimer = null;
    }
  }

  private stopSidestepPolling(): void {
    if (this.sidestepTimer) {
      clearTimeout(this.sidestepTimer);
      this.sidestepTimer = null;
    }
  }

  private scheduleSidestepPoll(delayMs = 250): void {
    this.stopSidestepPolling();
    if (
      this.disposed ||
      this.expanded ||
      !this.prefs.visible ||
      this.fullscreenHidden ||
      !this.stepAside ||
      this.reduceMotion
    ) {
      return;
    }
    this.sidestepTimer = setTimeout(() => {
      this.sidestepTimer = null;
      this.tickSidestep();
    }, delayMs);
  }

  private tickSidestep(): void {
    const win = this.getWindow();
    if (
      this.disposed ||
      !win ||
      !win.isVisible() ||
      this.expanded ||
      !this.stepAside ||
      this.reduceMotion
    ) {
      return;
    }
    try {
      // eslint-disable-next-line @typescript-eslint/no-require-imports
      const electron = require('electron') as typeof import('electron');
      const display = this.resolveCurrentDisplaySync(electron.screen);
      const homeRect = computeTodoBarBounds(display.workArea, false, this.prefs.anchor);
      const cursor = electron.screen.getCursorScreenPoint();
      const result = this.sidestepController.step({
        cursor,
        homeRect,
        workArea: display.workArea,
        anchor: this.prefs.anchor,
        nowMs: Date.now(),
        enabled: this.stepAside && !this.reduceMotion,
        needsAttention: this.needsAttention,
      });
      if (result) {
        this.isProgrammaticMove = true;
        try {
          win.setPosition(Math.round(result.target.x), Math.round(result.target.y), false);
        } finally {
          this.isProgrammaticMove = false;
        }
      }
      const dist = distanceToRect(cursor, homeRect);
      const nextDelay = dist <= 220 || this.sidestepController.isSidestepped() ? 33 : 250;
      this.scheduleSidestepPoll(nextDelay);
    } catch {
      this.scheduleSidestepPoll(250);
    }
  }

  private restoreFromSidestep(): void {
    if (!this.sidestepController.isSidestepped()) return;
    this.sidestepController.reset();
    const win = this.getWindow();
    if (win) {
      this.applyBoundsSync(win);
    }
  }

  private async pollFullscreenState(): Promise<void> {
    if (this.disposed || !this.options.checkForegroundFullscreen) return;
    const win = this.getWindow();
    if (!win) return;
    try {
      const info = await this.options.checkForegroundFullscreen();
      if (!info.isFullscreen) {
        this.setFullscreenHidden(false);
        return;
      }
      if (!info.monitorRect) {
        this.setFullscreenHidden(true);
        return;
      }
      const b = win.getBounds();
      const m = info.monitorRect;
      const cx = b.x + b.width / 2;
      const cy = b.y + b.height / 2;
      const onSameMonitor =
        cx >= m.x && cx <= m.x + m.width && cy >= m.y && cy <= m.y + m.height;
      this.setFullscreenHidden(onSameMonitor);
    } catch {
      // Ignore transient OS probe failures
    }
  }

  private resolveCurrentDisplaySync(electronScreen: Electron.Screen): Display {
    const displays =
      typeof electronScreen.getAllDisplays === 'function'
        ? electronScreen.getAllDisplays()
        : [electronScreen.getPrimaryDisplay()];
    return resolveTargetDisplay(
      displays,
      electronScreen.getPrimaryDisplay(),
      this.prefs.displayId
    );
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
    const display = this.resolveCurrentDisplaySync(electron.screen);
    const target = computeTodoBarBounds(display.workArea, this.expanded, this.prefs.anchor);

    this.isProgrammaticMove = true;
    try {
      applyBoundsWithDpiVerification(win, target);
      win.setAlwaysOnTop(true, 'floating');
    } catch {
      // Non-fatal bounds error during window teardown
    } finally {
      this.isProgrammaticMove = false;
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
