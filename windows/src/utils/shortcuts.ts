// Platform-aware keyboard shortcut formatter (Ctrl on Windows/Linux, ⌘ on macOS preview) and global keyboard dispatcher obeying typing/IME/modal guards (audit-ui-screens.md §3).
import type { ActiveReadingPane, AppPlace } from '../types/models';

export type ShortcutPlatform = 'windows' | 'macos' | 'linux';

/** Detects runtime platform (uses preload platformName when in Electron, else navigator). */
export function detectShortcutPlatform(): ShortcutPlatform {
  const preloadPlatform =
    typeof window !== 'undefined'
      ? window.woozy?.platformName ??
        (typeof window.woozy?.platform === 'string' ? window.woozy.platform : undefined)
      : undefined;
  if (preloadPlatform === 'darwin') return 'macos';
  if (preloadPlatform === 'win32') return 'windows';
  if (preloadPlatform === 'linux') return 'linux';

  if (typeof navigator !== 'undefined') {
    const ua = `${navigator.platform ?? ''} ${navigator.userAgent ?? ''}`.toLowerCase();
    if (ua.includes('mac')) return 'macos';
    if (ua.includes('win')) return 'windows';
    if (ua.includes('linux')) return 'linux';
  }
  return 'windows';
}

export function isMacPlatform(platform: ShortcutPlatform = detectShortcutPlatform()): boolean {
  return platform === 'macos';
}

/**
 * Primary modifier check consistent across Windows/Linux (`Ctrl`) and macOS preview
 * (ergonomically accepts both `Cmd` and `Ctrl` so Windows muscle memory and tests work on macOS).
 */
export function isPrimaryMod(
  event: Pick<KeyboardEventLike, 'ctrlKey' | 'metaKey'>,
  platform: ShortcutPlatform = detectShortcutPlatform()
): boolean {
  if (platform === 'macos') {
    return (event.metaKey || event.ctrlKey) && !(event.metaKey && event.ctrlKey);
  }
  return event.ctrlKey && !event.metaKey;
}

/**
 * Formats a canonical shortcut chord (using `Mod` for Ctrl/⌘, `Alt` for Alt/⌥, `Shift`, `Enter`, `Del`, `Esc`)
 * into platform-native display keycaps.
 */
export function formatShortcut(
  chord: string,
  platform: ShortcutPlatform = detectShortcutPlatform()
): string {
  const mac = platform === 'macos';
  const parts = chord.split('+').map((p) => p.trim()).filter(Boolean);
  const mapped = parts.map((part) => {
    switch (part.toLowerCase()) {
      case 'mod':
      case 'ctrl':
        return mac ? '⌘' : 'Ctrl';
      case 'alt':
      case 'option':
        return mac ? '⌥' : 'Alt';
      case 'shift':
        return mac ? '⇧' : 'Shift';
      case 'enter':
      case 'return':
        return mac ? '↵' : 'Enter';
      case 'del':
      case 'delete':
      case 'backspace':
        return mac ? '⌫' : 'Del';
      case 'esc':
      case 'escape':
        return 'Esc';
      case 'up':
        return '↑';
      case 'down':
        return '↓';
      case 'left':
        return '←';
      case 'right':
        return '→';
      default:
        return part.length === 1 ? part.toUpperCase() : part;
    }
  });
  return mac ? mapped.join('') : mapped.join('+');
}

export type ShortcutContextGroup =
  | 'global'
  | 'home'
  | 'mailList'
  | 'openEmail'
  | 'replyPane'
  | 'compose'
  | 'calendar'
  | 'tasks';

export interface ShortcutCatalogEntry {
  id: string;
  group: ShortcutContextGroup;
  chord: string;
  description: string;
}

/** Authoritative shortcut catalog matching audit-ui-screens.md §3.2 for Key Sheet (`?`) & Settings › Shortcuts. */
export const SHORTCUT_CATALOG: readonly ShortcutCatalogEntry[] = [
  // Global
  { id: 'command-bar', group: 'global', chord: 'Mod+K', description: 'Open Command Bar' },
  { id: 'find', group: 'global', chord: 'Mod+F', description: 'Find in current view' },
  { id: 'refresh', group: 'global', chord: 'Mod+R', description: 'Refresh active view' },
  { id: 'undo', group: 'global', chord: 'Mod+Z', description: 'Undo latest action' },
  { id: 'settings', group: 'global', chord: 'Mod+,', description: 'Open Settings' },
  { id: 'place-home', group: 'global', chord: 'Mod+0', description: 'Switch to Home' },
  { id: 'place-mail', group: 'global', chord: 'Mod+1', description: 'Switch to Mail' },
  { id: 'place-calendar', group: 'global', chord: 'Mod+2', description: 'Switch to Calendar' },
  { id: 'place-tasks', group: 'global', chord: 'Mod+3', description: 'Switch to Tasks' },
  { id: 'new-primary', group: 'global', chord: 'Mod+N', description: 'New email (or event in Calendar)' },
  { id: 'new-secondary', group: 'global', chord: 'Mod+Shift+N', description: 'New event (or email in Calendar)' },
  { id: 'print', group: 'global', chord: 'Mod+P', description: 'Print open email' },
  { id: 'shortcuts', group: 'global', chord: '?', description: 'Toggle keyboard shortcuts' },

  // Home
  { id: 'home-nav', group: 'home', chord: 'J / K', description: 'Move through Needs you cards' },
  { id: 'home-open', group: 'home', chord: 'Enter', description: 'Open focused card in Mail' },
  { id: 'home-esc', group: 'home', chord: 'Esc', description: 'Clear focus or switch to Mail' },

  // Mail List
  { id: 'mail-nav', group: 'mailList', chord: 'J / K', description: 'Select next / previous thread' },
  { id: 'mail-open', group: 'mailList', chord: 'Enter', description: 'Open selected thread' },
  { id: 'mail-search', group: 'mailList', chord: '/', description: 'Focus inbox search' },
  { id: 'mail-next', group: 'mailList', chord: 'N', description: 'Open next email needing you' },
  { id: 'mail-archive', group: 'mailList', chord: 'E', description: 'Archive thread (never deletes)' },
  { id: 'mail-star', group: 'mailList', chord: 'S', description: 'Star / unstar thread' },
  { id: 'mail-unread', group: 'mailList', chord: 'U', description: 'Mark unread' },
  { id: 'mail-snooze', group: 'mailList', chord: 'B', description: 'Snooze thread' },
  { id: 'mail-handled', group: 'mailList', chord: 'H', description: 'Mark handled' },
  { id: 'mail-followup', group: 'mailList', chord: 'W', description: 'Remind me if no reply' },

  // Open Email
  { id: 'email-reply', group: 'openEmail', chord: 'R', description: 'Reply to thread' },
  { id: 'email-forward', group: 'openEmail', chord: 'F', description: 'Forward thread' },
  { id: 'email-task', group: 'openEmail', chord: 'T', description: 'Add task from email' },
  { id: 'email-close', group: 'openEmail', chord: 'Esc', description: 'Close reply pane or thread' },

  // Reply / Compose
  { id: 'send-now', group: 'replyPane', chord: 'Mod+Enter', description: 'Send reply or new email' },
  { id: 'send-later', group: 'replyPane', chord: 'Mod+Shift+Enter', description: 'Open Send later menu' },
  { id: 'compose-close', group: 'compose', chord: 'Esc', description: 'Close and keep draft' },

  // Calendar
  { id: 'cal-step', group: 'calendar', chord: 'J / K', description: 'Next / previous period' },
  { id: 'cal-today', group: 'calendar', chord: 'T', description: 'Jump to Today' },
  { id: 'cal-day', group: 'calendar', chord: 'D', description: 'Day view' },
  { id: 'cal-week', group: 'calendar', chord: 'W', description: 'Week view' },
  { id: 'cal-month', group: 'calendar', chord: 'M', description: 'Month view' },
  { id: 'cal-new', group: 'calendar', chord: 'N', description: 'New event' },
  { id: 'cal-save', group: 'calendar', chord: 'Mod+Enter', description: 'Save open event form' },
  { id: 'cal-dup', group: 'calendar', chord: 'Mod+D', description: 'Duplicate selected event' },
  { id: 'cal-delete', group: 'calendar', chord: 'Del', description: 'Delete selected editable event' },

  // Tasks
  { id: 'tasks-esc', group: 'tasks', chord: 'Esc', description: 'Close step inspector or preview' },
];

export interface KeyboardEventLike {
  key: string;
  code?: string;
  ctrlKey: boolean;
  metaKey: boolean;
  altKey: boolean;
  shiftKey: boolean;
  isComposing?: boolean;
  keyCode?: number;
  target?: EventTarget | null;
  preventDefault: () => void;
  stopPropagation?: () => void;
}

/** True when keyboard focus is inside a text input, textarea, select, or contenteditable field. */
export function isTypingTarget(target: EventTarget | null | undefined): boolean {
  if (!target || typeof target !== 'object') return false;
  const el = target as {
    tagName?: string;
    isContentEditable?: boolean;
    getAttribute?: (name: string) => string | null;
    closest?: (selector: string) => unknown;
  };
  const tag = (el.tagName ?? '').toUpperCase();
  if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT') return true;
  if (el.isContentEditable) return true;
  const role = el.getAttribute?.('role');
  if (role === 'textbox' || role === 'combobox' || role === 'searchbox') return true;
  if (typeof el.closest === 'function') {
    if (el.closest('[contenteditable="true"], [contenteditable=""], input, textarea, select')) {
      return true;
    }
  }
  return false;
}

/** True when keyboard focus sits on an interactive button/link/tab/menu control where bare Enter must activate the focused control instead of triggering global shortcuts. */
export function isInteractiveElementTarget(target: EventTarget | null | undefined): boolean {
  if (!target || typeof target !== 'object') return false;
  const el = target as {
    tagName?: string;
    getAttribute?: (name: string) => string | null;
    closest?: (selector: string) => unknown;
  };
  const tag = (el.tagName ?? '').toUpperCase();
  if (tag === 'BUTTON' || tag === 'A') return true;
  const role = el.getAttribute?.('role');
  if (
    role === 'button' ||
    role === 'link' ||
    role === 'tab' ||
    role === 'radio' ||
    role === 'menuitem' ||
    role === 'menuitemradio' ||
    role === 'option' ||
    role === 'switch'
  ) {
    return true;
  }
  if (typeof el.closest === 'function') {
    if (
      el.closest(
        'button, a, [role="button"], [role="link"], [role="tab"], [role="radio"], [role="menuitem"], [role="menuitemradio"], [role="option"], [role="switch"]'
      )
    ) {
      return true;
    }
  }
  return false;
}

/** True during IME composition (CJK / dead-key entry) where every shortcut must yield. */
export function isImeComposing(event: KeyboardEventLike): boolean {
  return Boolean(event.isComposing) || event.keyCode === 229;
}

export interface ShortcutDispatchContext {
  platform?: ShortcutPlatform;
  activePlace: AppPlace;
  setupOpen: boolean;
  linkWarningOpen: boolean;
  settingsOpen: boolean;
  accountsModalOpen: boolean;
  shortcutsOpen: boolean;
  commandBarOpen: boolean;
  composeOpen: boolean;
  openThreadKey: string | null;
  hasMailCursor: boolean;
  activeReadingPane: ActiveReadingPane;
  calendarFormOpen: boolean;
  calendarEventSelected: boolean;
  hasUndoableToast: boolean;
}

export type ShortcutAction =
  | { type: 'dismissLinkWarning' }
  | { type: 'closeSettings' }
  | { type: 'closeAccountsModal' }
  | { type: 'toggleShortcuts' }
  | { type: 'closeShortcuts' }
  | { type: 'toggleCommandBar' }
  | { type: 'closeCommandBar' }
  | { type: 'contextFind' }
  | { type: 'refreshActive' }
  | { type: 'undoToast' }
  | { type: 'openSettings' }
  | { type: 'switchPlace'; place: AppPlace }
  | { type: 'newEmail' }
  | { type: 'newEvent' }
  | { type: 'printEmail' }
  | { type: 'sendActiveDraft' }
  | { type: 'toggleSendLater' }
  | { type: 'closeCompose' }
  | { type: 'homeMove'; delta: 1 | -1 }
  | { type: 'homeOpenFocused' }
  | { type: 'homeEscape' }
  | { type: 'mailMove'; delta: 1 | -1 }
  | { type: 'mailOpenSelected' }
  | { type: 'mailFocusSearch' }
  | { type: 'mailOpenNextNeed' }
  | { type: 'mailReply' }
  | { type: 'mailForward' }
  | { type: 'mailArchive' }
  | { type: 'mailToggleStar' }
  | { type: 'mailMarkUnread' }
  | { type: 'mailAddTask' }
  | { type: 'mailOpenSnooze' }
  | { type: 'mailToggleHandled' }
  | { type: 'mailOpenFollowUp' }
  | { type: 'mailEscape' }
  | { type: 'calendarStep'; delta: 1 | -1 }
  | { type: 'calendarDayMove'; delta: 1 | -1 }
  | { type: 'calendarVerticalMove'; delta: 1 | -1 }
  | { type: 'calendarToday' }
  | { type: 'calendarSpan'; span: 'day' | 'week' | 'month' }
  | { type: 'calendarSaveForm' }
  | { type: 'calendarDuplicateEvent' }
  | { type: 'calendarDeleteEvent' }
  | { type: 'calendarEditSelected' }
  | { type: 'calendarEscape' }
  | { type: 'tasksEscape' };

/**
 * Pure keyboard event router implementing the exact priority dispatch chain from
 * `audit-ui-screens.md` §3.1 (`AppModel.swift:2962-3074`).
 * Returns the resolved `ShortcutAction` (or `null` if the event should pass through untouched).
 */
export function resolveShortcutAction(
  event: KeyboardEventLike,
  ctx: ShortcutDispatchContext
): ShortcutAction | null {
  if (isImeComposing(event)) return null;

  // 1. Setup card owns the window completely
  if (ctx.setupOpen) return null;

  const platform = ctx.platform ?? detectShortcutPlatform();
  const mod = isPrimaryMod(event, platform);
  const typing = isTypingTarget(event.target);
  const interactive = isInteractiveElementTarget(event.target);
  const key = event.key;
  const lower = key.toLowerCase();

  // 2. Link phishing warning modal
  if (ctx.linkWarningOpen) {
    return key === 'Escape' ? { type: 'dismissLinkWarning' } : null;
  }

  // 3. Settings / Accounts modals block background shortcuts; Esc closes them
  if (ctx.settingsOpen) {
    if (key === 'Escape') return { type: 'closeSettings' };
    if (mod && key === ',') return { type: 'closeSettings' };
    return null;
  }
  if (ctx.accountsModalOpen) {
    return key === 'Escape' ? { type: 'closeAccountsModal' } : null;
  }

  // 4. Key Sheet (`?`)
  if (ctx.shortcutsOpen) {
    if (key === 'Escape' || (!typing && key === '?')) {
      return { type: 'closeShortcuts' };
    }
    return null;
  }

  // 5. `?` opens Key Sheet when not typing
  if (!typing && !mod && !event.altKey && key === '?') {
    return { type: 'toggleShortcuts' };
  }

  // 6. Command Bar owns Esc & blocks single-key shortcuts while open
  if (ctx.commandBarOpen) {
    if (key === 'Escape') return { type: 'closeCommandBar' };
    if (mod && lower === 'k') return { type: 'toggleCommandBar' };
    return null;
  }

  // 7. Global Mod chords (work even while typing, except Mod+Z!)
  if (mod && !event.altKey) {
    if (lower === 'k' && !event.shiftKey) return { type: 'toggleCommandBar' };
    if (lower === 'f' && !event.shiftKey) return { type: 'contextFind' };
    if (lower === 'r' && !event.shiftKey) return { type: 'refreshActive' };
    if (key === ',' && !event.shiftKey) return { type: 'openSettings' };
    if (key === '0' && !event.shiftKey) return { type: 'switchPlace', place: 'home' };
    if (key === '1' && !event.shiftKey) return { type: 'switchPlace', place: 'mail' };
    if (key === '2' && !event.shiftKey) return { type: 'switchPlace', place: 'calendar' };
    if (key === '3' && !event.shiftKey) return { type: 'switchPlace', place: 'tasks' };
    if (lower === 'n') {
      if (ctx.activePlace === 'calendar') {
        return event.shiftKey ? { type: 'newEmail' } : { type: 'newEvent' };
      }
      return event.shiftKey ? { type: 'newEvent' } : { type: 'newEmail' };
    }
    if (lower === 'p' && !event.shiftKey && ctx.activePlace === 'mail' && ctx.openThreadKey) {
      return { type: 'printEmail' };
    }
    // Mod+Z ONLY triggers app undo when NOT inside a text input and an undoable toast exists!
    if (lower === 'z' && !event.shiftKey && !typing && ctx.hasUndoableToast) {
      return { type: 'undoToast' };
    }
    if (key === 'Enter') {
      if (ctx.composeOpen || ctx.activeReadingPane === 'draft') {
        return event.shiftKey ? { type: 'toggleSendLater' } : { type: 'sendActiveDraft' };
      }
      if (ctx.activePlace === 'calendar' && ctx.calendarFormOpen && !event.shiftKey) {
        return { type: 'calendarSaveForm' };
      }
    }
    if (ctx.activePlace === 'calendar') {
      if (key === '[' && !event.shiftKey) return { type: 'calendarStep', delta: -1 };
      if (key === ']' && !event.shiftKey) return { type: 'calendarStep', delta: 1 };
      if (lower === 'd' && !event.shiftKey && (ctx.calendarEventSelected || ctx.calendarFormOpen)) {
        return { type: 'calendarDuplicateEvent' };
      }
    }
    return null;
  }

  // Escape works even from inside inputs/panes (when not IME composing)
  if (key === 'Escape' && !event.altKey) {
    if (ctx.composeOpen) return { type: 'closeCompose' };
    switch (ctx.activePlace) {
      case 'home':
        return { type: 'homeEscape' };
      case 'mail':
        return { type: 'mailEscape' };
      case 'calendar':
        return { type: 'calendarEscape' };
      case 'tasks':
        return { type: 'tasksEscape' };
    }
  }

  // Compose blocks all single-key mail shortcuts
  if (ctx.composeOpen) return null;

  // Never fire single-key shortcuts while typing or holding Alt
  if (typing || event.altKey) return null;

  // 8. Mode-specific single-key shortcuts
  if (ctx.activePlace === 'home') {
    if (lower === 'j' || key === 'ArrowDown') return { type: 'homeMove', delta: 1 };
    if (lower === 'k' || key === 'ArrowUp') return { type: 'homeMove', delta: -1 };
    if (key === 'Enter' && !interactive) return { type: 'homeOpenFocused' };
    return null;
  }

  if (ctx.activePlace === 'mail') {
    if (key === '/' && !event.shiftKey) return { type: 'mailFocusSearch' };
    if (lower === 'n' && !event.shiftKey) return { type: 'mailOpenNextNeed' };

    if (ctx.activeReadingPane === 'none') {
      if (lower === 'j' || key === 'ArrowDown') return { type: 'mailMove', delta: 1 };
      if (lower === 'k' || key === 'ArrowUp') return { type: 'mailMove', delta: -1 };
      if (key === 'Enter' && !ctx.openThreadKey && !interactive) return { type: 'mailOpenSelected' };
    }

    const canActOnThread = ctx.openThreadKey !== null || ctx.hasMailCursor;
    if (!canActOnThread || ctx.activeReadingPane !== 'none') return null;

    switch (lower) {
      case 'r':
        return ctx.openThreadKey ? { type: 'mailReply' } : null;
      case 'f':
        return { type: 'mailForward' };
      case 'e':
        return { type: 'mailArchive' };
      case 's':
        return { type: 'mailToggleStar' };
      case 'u':
        return { type: 'mailMarkUnread' };
      case 't':
        return ctx.openThreadKey ? { type: 'mailAddTask' } : null;
      case 'b':
        return { type: 'mailOpenSnooze' };
      case 'h':
        return { type: 'mailToggleHandled' };
      case 'w':
        return { type: 'mailOpenFollowUp' };
      default:
        return null;
    }
  }

  if (ctx.activePlace === 'calendar') {
    if (lower === 'j') return { type: 'calendarStep', delta: 1 };
    if (lower === 'k') return { type: 'calendarStep', delta: -1 };
    if (key === 'ArrowLeft') return { type: 'calendarDayMove', delta: -1 };
    if (key === 'ArrowRight') return { type: 'calendarDayMove', delta: 1 };
    if (key === 'ArrowUp') return { type: 'calendarVerticalMove', delta: -1 };
    if (key === 'ArrowDown') return { type: 'calendarVerticalMove', delta: 1 };
    if (lower === 't') return { type: 'calendarToday' };
    if (lower === 'd') return { type: 'calendarSpan', span: 'day' };
    if (lower === 'w') return { type: 'calendarSpan', span: 'week' };
    if (lower === 'm') return { type: 'calendarSpan', span: 'month' };
    if (lower === 'n') return { type: 'newEvent' };
    if (key === 'Enter' && ctx.calendarEventSelected && !interactive) return { type: 'calendarEditSelected' };
    if ((key === 'Delete' || key === 'Backspace') && (ctx.calendarEventSelected || ctx.calendarFormOpen)) {
      return { type: 'calendarDeleteEvent' };
    }
    return null;
  }

  return null;
}

/** Convenience window-level listener factory that wires `resolveShortcutAction` and prevents default on matched shortcuts. */
export function attachGlobalShortcutListener(
  getContext: () => ShortcutDispatchContext,
  onAction: (action: ShortcutAction) => void,
  target: Pick<Window, 'addEventListener' | 'removeEventListener'> = window
): () => void {
  const handler = (event: KeyboardEvent): void => {
    if (event.defaultPrevented) return;
    const action = resolveShortcutAction(event, getContext());
    if (action) {
      event.preventDefault();
      onAction(action);
    }
  };
  target.addEventListener('keydown', handler);
  return () => target.removeEventListener('keydown', handler);
}
