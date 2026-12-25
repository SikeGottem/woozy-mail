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
 * Formats a single canonical keycap token into a clean platform-native label.
 * On Windows/Linux, NEVER emits macOS `⌘`, `⌥`, `⇧`, `⌃`, `↵`, or `⌫` glyphs —
 * always uses `Ctrl`, `Alt`, `Shift`, `Enter`, `Backspace`, `Delete`, `Space`, `Esc`.
 */
export function formatKeycap(
  rawCap: string,
  platform: ShortcutPlatform = detectShortcutPlatform()
): string {
  const mac = platform === 'macos';
  const trimmed = rawCap.trim();
  switch (trimmed.toLowerCase()) {
    case 'mod':
    case 'ctrl':
    case 'control':
    case 'cmd':
    case 'command':
    case '⌘':
    case '⌃':
      return mac ? '⌘' : 'Ctrl';
    case 'alt':
    case 'opt':
    case 'option':
    case '⌥':
      return mac ? '⌥' : 'Alt';
    case 'shift':
    case '⇧':
      return mac ? '⇧' : 'Shift';
    case 'enter':
    case 'return':
    case '↵':
      return mac ? '↵' : 'Enter';
    case 'backspace':
    case '⌫':
      return mac ? '⌫' : 'Backspace';
    case 'delete':
      return mac ? '⌫' : 'Delete';
    case 'del':
      return mac ? '⌫' : 'Del';
    case 'esc':
    case 'escape':
      return 'Esc';
    case 'space':
    case 'spacebar':
      return 'Space';
    case 'tab':
      return 'Tab';
    case 'up':
    case 'arrowup':
      return '↑';
    case 'down':
    case 'arrowdown':
      return '↓';
    case 'left':
    case 'arrowleft':
      return '←';
    case 'right':
    case 'arrowright':
      return '→';
    default:
      return trimmed.length === 1 ? trimmed.toUpperCase() : trimmed;
  }
}

/**
 * Formats an array of keycaps cleanly for the target platform (guaranteed zero `⌘`/`⌥` on Windows).
 */
export function formatKeycaps(
  caps: readonly string[],
  platform: ShortcutPlatform = detectShortcutPlatform()
): string[] {
  return caps.map((cap) => formatKeycap(cap, platform));
}

/**
 * Formats a canonical shortcut chord (using `Mod` for Ctrl/⌘, `Alt` for Alt/⌥, `Shift`, `Enter`, `Backspace`, `Delete`, `Esc`)
 * into platform-native display text. Handles slash-separated alternatives such as `"J / K"` or `"Mod+[ / Mod+]"`.
 */
export function formatShortcut(
  chord: string,
  platform: ShortcutPlatform = detectShortcutPlatform()
): string {
  const mac = platform === 'macos';
  const trimmed = chord.trim();
  if (!trimmed) return '';
  if (trimmed === '/') return '/';

  // Handle slash-separated alternatives (e.g. "J / K", "Mod+[ / Mod+]") while preserving literal "/" key
  if (trimmed.includes(' / ')) {
    return trimmed
      .split(' / ')
      .map((alt) => formatShortcut(alt, platform))
      .join(' / ');
  }

  const parts = trimmed.split('+').map((p) => p.trim()).filter(Boolean);
  const mapped = parts.map((part) => formatKeycap(part, platform));
  return mac ? mapped.join('') : mapped.join('+');
}

/**
 * Splits a shortcut chord or alternative list into discrete display badges
 * (e.g. `"J / K"` -> `["J", "K"]`, `"Mod+Shift+Enter"` -> `["Ctrl+Shift+Enter"]` on Windows).
 */
export function formatShortcutBadges(
  chords: string | readonly string[],
  platform: ShortcutPlatform = detectShortcutPlatform()
): string[] {
  const list: readonly string[] =
    typeof chords === 'string'
      ? chords.includes(' / ')
        ? chords.split(' / ')
        : [chords]
      : chords;
  return list.map((c: string) => formatShortcut(c, platform)).filter(Boolean);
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

export type ShortcutCategory =
  | 'all'
  | 'everywhere'
  | 'home'
  | 'mail'
  | 'calendar'
  | 'tasks';

export interface ShortcutCatalogEntry {
  id: string;
  group: ShortcutContextGroup;
  chord: string;
  description: string;
}

export interface SettingsShortcutRow {
  id: string;
  /** Canonical chords (using `Mod`, `Alt`, `Shift`, `Enter`, `Backspace`). Alternatives are separate array items. */
  chords: readonly string[];
  /** Platform-formatted keycap labels (e.g. `['Ctrl+K']` or `['J', 'K', '↓', '↑']`). */
  caps: readonly string[];
  description: string;
}

export interface SettingsShortcutGroup {
  id: string;
  title: string;
  category: Exclude<ShortcutCategory, 'all'>;
  icon: string;
  subtitle: string;
  rows: readonly SettingsShortcutRow[];
}

/** Authoritative shortcut catalog matching macOS SettingsShortcuts.swift & KeyHelp.swift 1:1. */
export const SHORTCUT_CATALOG: readonly ShortcutCatalogEntry[] = [
  // Global / Everywhere
  { id: 'settings', group: 'global', chord: 'Mod+,', description: 'Settings' },
  { id: 'new-primary', group: 'global', chord: 'Mod+N', description: 'New email, or a new event while the calendar is on show' },
  { id: 'new-secondary', group: 'global', chord: 'Mod+Shift+N', description: 'New event, or a new email while the calendar is on show' },
  { id: 'command-bar', group: 'global', chord: 'Mod+K', description: 'Command bar' },
  { id: 'find', group: 'global', chord: 'Mod+F', description: 'Find: mail, an event or a project, by what is on show' },
  { id: 'refresh', group: 'global', chord: 'Mod+R', description: 'Refresh what is on show' },
  { id: 'undo', group: 'global', chord: 'Mod+Z', description: 'Undo, while a note offers it' },
  { id: 'place-home', group: 'global', chord: 'Mod+0', description: 'Show home, when Home is on' },
  { id: 'place-mail', group: 'global', chord: 'Mod+1', description: 'Show mail' },
  { id: 'place-calendar', group: 'global', chord: 'Mod+2', description: 'Show the calendar' },
  { id: 'place-tasks', group: 'global', chord: 'Mod+3', description: 'Show tasks' },
  { id: 'cal-prev-global', group: 'global', chord: 'Mod+[', description: 'Previous day, week or month in the calendar' },
  { id: 'cal-next-global', group: 'global', chord: 'Mod+]', description: 'Next day, week or month in the calendar' },
  { id: 'print', group: 'global', chord: 'Mod+P', description: 'Print open email (Save as PDF is in the menu)' },
  { id: 'shortcuts', group: 'global', chord: '?', description: 'The keys for what is on show' },
  { id: 'todobar-global', group: 'global', chord: 'Alt+Space', description: 'Show or hide the To-Do Bar, from any app' },

  // Home
  { id: 'home-nav', group: 'home', chord: 'J / K / Down / Up', description: 'Next and previous email that needs you' },
  { id: 'home-open', group: 'home', chord: 'Enter', description: 'Open it in Mail' },
  { id: 'home-tab', group: 'home', chord: 'Tab', description: 'Move through every item' },
  { id: 'home-esc', group: 'home', chord: 'Esc', description: 'Let go of the picked email, then go to Mail' },

  // Mail List
  { id: 'mail-nav', group: 'mailList', chord: 'J / K / Down / Up', description: 'Next and previous email' },
  { id: 'mail-open', group: 'mailList', chord: 'Enter', description: 'Open selected thread' },
  { id: 'mail-search', group: 'mailList', chord: '/', description: 'Search the list' },
  { id: 'mail-next', group: 'mailList', chord: 'N', description: 'Open the next one that needs you' },
  { id: 'mail-archive', group: 'mailList', chord: 'E', description: 'Archive the picked email (never deletes)' },
  { id: 'mail-labels', group: 'mailList', chord: 'L', description: 'Labels' },
  { id: 'mail-star', group: 'mailList', chord: 'S', description: 'Star or unstar it' },
  { id: 'mail-unread', group: 'mailList', chord: 'U', description: 'Mark it read or unread' },
  { id: 'mail-forward', group: 'mailList', chord: 'F', description: 'Forward it' },
  { id: 'mail-snooze', group: 'mailList', chord: 'B', description: 'Snooze it' },
  { id: 'mail-followup', group: 'mailList', chord: 'W', description: 'Remind me if no reply' },
  { id: 'mail-handled', group: 'mailList', chord: 'H', description: 'Mark it as handled, or not handled' },
  { id: 'mail-esc', group: 'mailList', chord: 'Esc', description: 'Clear the search' },

  // Open Email
  { id: 'email-answers', group: 'openEmail', chord: '1 / 2 / 3 / 4', description: 'Start that answer as a draft' },
  { id: 'email-reply', group: 'openEmail', chord: 'R', description: 'Write your own reply' },
  { id: 'email-labels', group: 'openEmail', chord: 'L', description: 'Labels' },
  { id: 'email-forward', group: 'openEmail', chord: 'F', description: 'Forward' },
  { id: 'email-task', group: 'openEmail', chord: 'T', description: 'Add a task from it' },
  { id: 'email-task-confirm', group: 'openEmail', chord: 'Enter', description: 'Add the task, in the task strip' },
  { id: 'email-print', group: 'openEmail', chord: 'Mod+P', description: 'Print it (Save as PDF is in the menu)' },
  { id: 'email-close', group: 'openEmail', chord: 'Esc', description: 'Back to the list' },

  // Reply / Compose
  { id: 'send-now', group: 'replyPane', chord: 'Mod+Enter', description: 'Send' },
  { id: 'send-later', group: 'replyPane', chord: 'Mod+Shift+Enter', description: 'Send later' },
  { id: 'reply-close', group: 'replyPane', chord: 'Esc', description: 'Close it. The reply is kept' },
  { id: 'compose-send', group: 'compose', chord: 'Mod+Enter', description: 'Send' },
  { id: 'compose-send-later', group: 'compose', chord: 'Mod+Shift+Enter', description: 'Send later' },
  { id: 'compose-close', group: 'compose', chord: 'Esc', description: 'Close it. What you wrote is kept' },

  // Calendar
  { id: 'cal-step', group: 'calendar', chord: 'J / K / Mod+] / Mod+[', description: 'Next and previous period' },
  { id: 'cal-day-move', group: 'calendar', chord: 'Left / Right', description: 'Previous and next day' },
  { id: 'cal-event-move', group: 'calendar', chord: 'Up / Down', description: 'Previous and next event, or week in Month' },
  { id: 'cal-today', group: 'calendar', chord: 'T', description: 'Today' },
  { id: 'cal-views', group: 'calendar', chord: 'D / W / M', description: 'Day, week or month' },
  { id: 'cal-new', group: 'calendar', chord: 'N', description: 'New event, filled in from an email beside it that states one' },
  { id: 'cal-edit', group: 'calendar', chord: 'Enter', description: 'Change the open event' },
  { id: 'cal-delete', group: 'calendar', chord: 'Delete / Backspace', description: 'Delete the open event, with Undo' },
  { id: 'cal-dup', group: 'calendar', chord: 'Mod+D', description: 'Duplicate the open event' },
  { id: 'cal-save', group: 'calendar', chord: 'Mod+Enter', description: 'Save the event form' },
  { id: 'cal-esc', group: 'calendar', chord: 'Esc', description: 'Call off a drag, close the form or the event' },

  // Tasks
  { id: 'tasks-add-step', group: 'tasks', chord: 'Enter', description: 'Add the step typed in a line' },
  { id: 'tasks-esc', group: 'tasks', chord: 'Esc', description: 'Close the step card, then the Sort with AI preview' },
];

interface RawShortcutGroupDef {
  id: string;
  title: string;
  category: Exclude<ShortcutCategory, 'all'>;
  icon: string;
  subtitle: string;
  rows: ReadonlyArray<{ id: string; chords: readonly string[]; description: string }>;
}

const RAW_SETTINGS_SHORTCUT_GROUPS: readonly RawShortcutGroupDef[] = [
  {
    id: 'everywhere',
    title: 'Everywhere',
    category: 'everywhere',
    icon: 'command',
    subtitle: 'Menus and global shortcuts that work anywhere in the app.',
    rows: [
      { id: 'ev-settings', chords: ['Mod+,'], description: 'Settings' },
      { id: 'ev-new-primary', chords: ['Mod+N'], description: 'New email, or a new event while the calendar is on show' },
      { id: 'ev-new-secondary', chords: ['Mod+Shift+N'], description: 'New event, or a new email while the calendar is on show' },
      { id: 'ev-cmd', chords: ['Mod+K'], description: 'Command bar' },
      { id: 'ev-find', chords: ['Mod+F'], description: 'Find: mail, an event or a project, by what is on show' },
      { id: 'ev-refresh', chords: ['Mod+R'], description: 'Refresh what is on show' },
      { id: 'ev-undo', chords: ['Mod+Z'], description: 'Undo, while a note offers it' },
      { id: 'ev-home', chords: ['Mod+0'], description: 'Show home, when Home is on' },
      { id: 'ev-mail', chords: ['Mod+1'], description: 'Show mail' },
      { id: 'ev-cal', chords: ['Mod+2'], description: 'Show the calendar' },
      { id: 'ev-tasks', chords: ['Mod+3'], description: 'Show tasks' },
      { id: 'ev-cal-prev', chords: ['Mod+['], description: 'Previous day, week or month in the calendar' },
      { id: 'ev-cal-next', chords: ['Mod+]'], description: 'Next day, week or month in the calendar' },
      { id: 'ev-keys', chords: ['?'], description: 'The keys for what is on show' },
      { id: 'ev-todobar', chords: ['Alt+Space'], description: 'Show or hide the To-Do Bar, from any app' },
    ],
  },
  {
    id: 'home',
    title: 'Home',
    category: 'home',
    icon: 'house',
    subtitle: 'Navigate items that need you on the Home overview.',
    rows: [
      { id: 'home-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email that needs you' },
      { id: 'home-open', chords: ['Enter'], description: 'Open it in Mail' },
      { id: 'home-tab', chords: ['Tab'], description: 'Move through every item' },
      { id: 'home-esc', chords: ['Esc'], description: 'Let go of the picked email, then go to Mail' },
    ],
  },
  {
    id: 'mail-list',
    title: 'The list',
    category: 'mail',
    icon: 'tray.full',
    subtitle: 'Move through and triage emails in your inbox list.',
    rows: [
      { id: 'ml-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email' },
      { id: 'ml-open', chords: ['Enter'], description: 'Open it' },
      { id: 'ml-archive', chords: ['E'], description: 'Archive the picked email' },
      { id: 'ml-labels', chords: ['L'], description: 'Labels' },
      { id: 'ml-star', chords: ['S'], description: 'Star or unstar it' },
      { id: 'ml-unread', chords: ['U'], description: 'Mark it read or unread' },
      { id: 'ml-fwd', chords: ['F'], description: 'Forward it' },
      { id: 'ml-snooze', chords: ['B'], description: 'Snooze it' },
      { id: 'ml-followup', chords: ['W'], description: 'Remind me if no reply' },
      { id: 'ml-handled', chords: ['H'], description: 'Mark it as handled, or not handled' },
      { id: 'ml-next', chords: ['N'], description: 'Open the next one that needs you' },
      { id: 'ml-esc', chords: ['Esc'], description: 'Clear the search' },
    ],
  },
  {
    id: 'anywhere-mail',
    title: 'Anywhere in mail',
    category: 'mail',
    icon: 'envelope',
    subtitle: 'Quick search from anywhere inside Mail.',
    rows: [
      { id: 'am-search', chords: ['/', 'Mod+F'], description: 'Search the list' },
    ],
  },
  {
    id: 'open-email',
    title: 'An open email',
    category: 'mail',
    icon: 'envelope.open',
    subtitle: 'Reply, triage, or create a task from an open message.',
    rows: [
      { id: 'oe-answers', chords: ['1', '2', '3', '4'], description: 'Start that answer as a draft' },
      { id: 'oe-reply', chords: ['R'], description: 'Write your own reply' },
      { id: 'oe-fwd', chords: ['F'], description: 'Forward' },
      { id: 'oe-task', chords: ['T'], description: 'Add a task from it' },
      { id: 'oe-archive', chords: ['E'], description: 'Archive' },
      { id: 'oe-labels', chords: ['L'], description: 'Labels' },
      { id: 'oe-snooze', chords: ['B'], description: 'Snooze' },
      { id: 'oe-followup', chords: ['W'], description: 'Remind me if no reply' },
      { id: 'oe-star', chords: ['S'], description: 'Star or unstar' },
      { id: 'oe-unread', chords: ['U'], description: 'Mark as unread and go back' },
      { id: 'oe-handled', chords: ['H'], description: 'Mark as handled, or not handled' },
      { id: 'oe-nav', chords: ['J', 'K', 'Down', 'Up'], description: 'Next and previous email' },
      { id: 'oe-next', chords: ['N'], description: 'Open the next one that needs you' },
      { id: 'oe-print', chords: ['Mod+P'], description: 'Print it. Save as PDF is in the ⋯ menu' },
      { id: 'oe-add-task', chords: ['Enter'], description: 'Add the task, in the task strip' },
      { id: 'oe-esc', chords: ['Esc'], description: 'Back to the list' },
    ],
  },
  {
    id: 'reply-pane',
    title: 'The reply',
    category: 'mail',
    icon: 'arrowshape.turn.up.left',
    subtitle: 'Send, schedule, or tuck away an inline reply.',
    rows: [
      { id: 'rp-send', chords: ['Mod+Enter'], description: 'Send' },
      { id: 'rp-later', chords: ['Mod+Shift+Enter'], description: 'Send later' },
      { id: 'rp-esc', chords: ['Esc'], description: 'Close it. The reply is kept' },
    ],
  },
  {
    id: 'compose',
    title: 'A new email',
    category: 'mail',
    icon: 'square.and.pencil',
    subtitle: 'Send or close while composing a new email.',
    rows: [
      { id: 'co-send', chords: ['Mod+Enter'], description: 'Send' },
      { id: 'co-later', chords: ['Mod+Shift+Enter'], description: 'Send later' },
      { id: 'co-esc', chords: ['Esc'], description: 'Close it. What you wrote is kept' },
    ],
  },
  {
    id: 'calendar-nav',
    title: 'Moving around the calendar',
    category: 'calendar',
    icon: 'calendar',
    subtitle: 'Jump across days, weeks, months, and calendar views.',
    rows: [
      { id: 'cn-period', chords: ['J', 'K', 'Mod+]', 'Mod+['], description: 'Next and previous period' },
      { id: 'cn-day', chords: ['Left', 'Right'], description: 'Previous and next day' },
      { id: 'cn-event', chords: ['Up', 'Down'], description: 'Previous and next event, or week in Month' },
      { id: 'cn-today', chords: ['T'], description: 'Today' },
      { id: 'cn-views', chords: ['D', 'W', 'M'], description: 'Day, week or month' },
    ],
  },
  {
    id: 'calendar-events',
    title: 'Calendar events',
    category: 'calendar',
    icon: 'calendar.badge.clock',
    subtitle: 'Create, edit, duplicate, or remove events.',
    rows: [
      { id: 'ce-new', chords: ['N'], description: 'New event, filled in from an email beside it that states one' },
      { id: 'ce-edit', chords: ['Enter'], description: 'Change the open event' },
      { id: 'ce-del', chords: ['Delete', 'Backspace'], description: 'Delete the open event, with Undo' },
      { id: 'ce-dup', chords: ['Mod+D'], description: 'Duplicate the open event' },
      { id: 'ce-save', chords: ['Mod+Enter'], description: 'Save the event form' },
      { id: 'ce-esc', chords: ['Esc'], description: 'Call off a drag, close the form or the event' },
    ],
  },
  {
    id: 'email-beside-week',
    title: 'An email beside the week',
    category: 'calendar',
    icon: 'rectangle.split.2x1',
    subtitle: 'Act on an email open alongside your calendar.',
    rows: [
      { id: 'eb-reply', chords: ['R'], description: 'Reply, beside the week' },
      { id: 'eb-archive', chords: ['E'], description: 'Archive it' },
      { id: 'eb-star', chords: ['S'], description: 'Star it' },
      { id: 'eb-unread', chords: ['U'], description: 'Mark it as unread' },
      { id: 'eb-fwd', chords: ['F'], description: 'Forward it' },
      { id: 'eb-snooze', chords: ['B'], description: 'Snooze it' },
    ],
  },
  {
    id: 'tasks',
    title: 'Tasks',
    category: 'tasks',
    icon: 'checklist',
    subtitle: 'Add steps and review AI sorting in your projects.',
    rows: [
      { id: 'tk-esc', chords: ['Esc'], description: 'Close the step card, then the Sort with AI preview' },
      { id: 'tk-add', chords: ['Enter'], description: 'Add the step typed in a line' },
    ],
  },
];

/**
 * Returns every Settings › Shortcuts group formatted cleanly for the active platform
 * (on Windows: strictly `Ctrl`, `Alt`, `Shift`, `Enter`, `Backspace`, `Delete` — zero `⌘`/`⌥`).
 */
export function getSettingsShortcutGroups(
  platform: ShortcutPlatform = detectShortcutPlatform()
): SettingsShortcutGroup[] {
  return RAW_SETTINGS_SHORTCUT_GROUPS.map((group) => ({
    id: group.id,
    title: group.title,
    category: group.category,
    icon: group.icon,
    subtitle: group.subtitle,
    rows: group.rows.map((row) => ({
      id: row.id,
      chords: row.chords,
      caps: formatShortcutBadges(row.chords, platform),
      description: row.description,
    })),
  }));
}

/** Pre-computed Windows-native shortcut groups matching macOS SettingsShortcuts.swift 1:1. */
export const SETTINGS_SHORTCUT_GROUPS: readonly SettingsShortcutGroup[] =
  getSettingsShortcutGroups('windows');

function shortcutKeyAliases(cap: string): string {
  const parts = [cap];
  const lower = cap.toLowerCase();
  if (lower.includes('ctrl') || cap.includes('⌘')) parts.push('ctrl control command cmd');
  if (lower.includes('alt') || cap.includes('⌥')) parts.push('alt option opt');
  if (lower.includes('shift') || cap.includes('⇧')) parts.push('shift');
  if (lower.includes('enter') || cap.includes('↵')) parts.push('enter return');
  if (lower.includes('backspace') || lower.includes('delete') || lower.includes('del') || cap.includes('⌫')) {
    parts.push('backspace delete del');
  }
  if (lower === 'esc') parts.push('escape esc');
  if (lower.includes('space')) parts.push('space spacebar');
  if (cap === '↑') parts.push('up arrow');
  if (cap === '↓') parts.push('down arrow');
  if (cap === '←') parts.push('left arrow');
  if (cap === '→') parts.push('right arrow');
  if (cap === '/') parts.push('slash search');
  if (cap === '?') parts.push('question help keys');
  return parts.join(' ');
}

/**
 * Filters Settings › Shortcuts groups by category and live search query (with modifier alias expansion).
 */
export function filterShortcutGroups(
  groups: readonly SettingsShortcutGroup[],
  query: string,
  category: ShortcutCategory = 'all'
): SettingsShortcutGroup[] {
  const tokens = query
    .trim()
    .toLowerCase()
    .split(/\s+/)
    .filter(Boolean);

  const out: SettingsShortcutGroup[] = [];
  for (const group of groups) {
    if (category !== 'all' && group.category !== category) continue;
    if (tokens.length === 0) {
      out.push(group);
      continue;
    }
    const matchingRows = group.rows.filter((row) => {
      const joined = row.caps.join(' ');
      const expanded = row.caps.map(shortcutKeyAliases).join(' ');
      const haystack = `${row.description} ${group.title} ${group.category} ${joined} ${expanded}`.toLowerCase();
      return tokens.every((t) => haystack.includes(t));
    });
    if (matchingRows.length > 0) {
      out.push({ ...group, rows: matchingRows });
    }
  }
  return out;
}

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
    if (
      lower === 'p' &&
      !event.shiftKey &&
      !ctx.composeOpen &&
      ctx.activePlace === 'mail' &&
      ctx.openThreadKey
    ) {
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
