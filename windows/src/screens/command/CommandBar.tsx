// CommandBar modal (Ctrl+K): fuzzy search across actions, themes, emails, projects, and events with full Arrow/Enter/Esc keyboard navigation.
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from 'react';
import { Dot, EmptyState, KeyCap, MailIcon, SectionHeader } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  accountDot,
  boxEdge,
  boxEdgeWidth,
  parseHex,
  projectDot,
  rgbaToCss,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk, useTheme } from '../../theme/ThemeProvider';
import { ICON_SIZE, SPACE, STROKE, type RGBA } from '../../theme/types';
import type {
  CalendarSpan,
  FreeTimesRange,
  InboxRow,
  MailFilter,
  Project,
  ThemeId,
} from '../../types/models';
import {
  addLocalDays,
  formatClock24ToLabel,
  formatIsoDate,
  pad2,
  parseCalendarQuickAdd,
  resolveCalendarQuickAdd,
  startOfLocalDay,
} from '../../utils/dateParser';
import { formatShortcut, isImeComposing, type ShortcutPlatform } from '../../utils/shortcuts';
import { computeRowSurface } from '../shell/shellChrome';

export interface CommandBarProps {
  /** Overrides AppContext `commandBarOpen` if provided. */
  readonly open?: boolean;
  /** Optional custom close callback (defaults to `app.setCommandBarOpen(false)`). */
  readonly onClose?: () => void;
  /** Optional To-Do Bar toggle callback (defaults to Electron preload `window.woozy.todoBar.toggle`). */
  readonly onToggleTodoBar?: () => void;
  /** Optional First-Time Setup replay callback (defaults to duck-typed `app.openFtue(true)` or Settings). */
  readonly onRestartFtue?: () => void;
  /** Shortcut display platform (defaults to Windows `Ctrl`/`Alt`). */
  readonly platform?: ShortcutPlatform;
  /** Optional clock override for deterministic snooze presets & tests. */
  readonly now?: Date;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export type CommandGroup =
  | 'Actions'
  | 'Mail'
  | 'Projects'
  | 'Events'
  | 'Themes'
  | 'All mail';

export interface CommandPaletteItem {
  readonly id: string;
  readonly group: CommandGroup;
  readonly label: string;
  readonly hint?: string;
  readonly hintIsKeyCap?: boolean;
  readonly searchText: string;
  readonly icon: ReactNode;
  readonly run: () => void | Promise<void>;
}

/**
 * Tokenized fuzzy subsequence + substring scorer.
 * Returns a positive relevance score if every query token matches `haystack`, or `null` otherwise.
 */
export function fuzzyMatchScore(query: string, label: string, searchText: string): number | null {
  const trimmed = query.trim().toLowerCase();
  if (!trimmed) return 1;

  const tokens = trimmed.split(/\s+/).filter(Boolean);
  const labelLower = label.toLowerCase();
  const fullLower = `${labelLower} ${searchText.toLowerCase()}`;

  let totalScore = 0;

  for (const token of tokens) {
    // 1. Prefix match on label
    if (labelLower.startsWith(token)) {
      totalScore += 120 + token.length * 4;
      continue;
    }
    // 2. Word-boundary match on label
    const wordIdx = labelLower.indexOf(` ${token}`);
    if (wordIdx !== -1) {
      totalScore += 95 + token.length * 3;
      continue;
    }
    // 3. Contiguous substring match on label
    const subLabelIdx = labelLower.indexOf(token);
    if (subLabelIdx !== -1) {
      totalScore += 75 - Math.min(30, subLabelIdx) + token.length * 2;
      continue;
    }
    // 4. Contiguous substring match on secondary search keywords
    const subFullIdx = fullLower.indexOf(token);
    if (subFullIdx !== -1) {
      totalScore += 45 + token.length;
      continue;
    }
    // 5. Ordered fuzzy subsequence match across label only (keeps long email prose from causing noisy false matches)
    const seqScore = subsequenceScore(token, labelLower);
    if (seqScore === null) return null;
    totalScore += seqScore;
  }

  return totalScore;
}

function subsequenceScore(needle: string, haystack: string): number | null {
  let ni = 0;
  let score = 0;
  let consecutive = 0;
  for (let hi = 0; hi < haystack.length && ni < needle.length; hi += 1) {
    if (haystack[hi] === needle[ni]) {
      const atBoundary = hi === 0 || haystack[hi - 1] === ' ' || haystack[hi - 1] === ':' || haystack[hi - 1] === '-';
      consecutive += 1;
      score += 4 + consecutive * 2 + (atBoundary ? 6 : 0);
      ni += 1;
    } else {
      consecutive = 0;
    }
  }
  return ni === needle.length ? score : null;
}

function rowSenderName(row: InboxRow): string {
  const msgs = row.thread.messages;
  for (let i = msgs.length - 1; i >= 0; i -= 1) {
    if (!msgs[i].isFromMe) {
      return msgs[i].from.displayName || msgs[i].from.name || msgs[i].from.email;
    }
  }
  const last = msgs[msgs.length - 1];
  return last?.from.displayName || last?.from.name || last?.from.email || row.account.label;
}

function buildSnoozePresets(
  now: Date,
  laterHours: number,
  morningHour: number,
  weekendHour: number,
  is24Hour: boolean
): Array<{ readonly id: string; readonly label: string; readonly hint: string; readonly iso: string }> {
  const later = new Date(now.getTime() + laterHours * 3_600_000);
  later.setMinutes(0, 0, 0);
  const laterClock = formatClock24ToLabel(`${pad2(later.getHours())}:00`, is24Hour);

  const tomorrow = addLocalDays(startOfLocalDay(now), 1);
  tomorrow.setHours(morningHour, 0, 0, 0);
  const morningClock = formatClock24ToLabel(`${pad2(morningHour)}:00`, is24Hour);

  // This weekend: next Saturday at weekendHour (or next Saturday if already Sat/Sun)
  const dayOfWeek = now.getDay(); // 0=Sun..6=Sat
  const daysToSaturday = dayOfWeek === 6 ? 7 : 6 - dayOfWeek;
  const weekend = addLocalDays(startOfLocalDay(now), daysToSaturday);
  weekend.setHours(weekendHour, 0, 0, 0);
  const weekendClock = formatClock24ToLabel(`${pad2(weekendHour)}:00`, is24Hour);

  // Next Monday at morningHour
  const daysToMonday = dayOfWeek === 0 ? 1 : 8 - dayOfWeek;
  const nextWeek = addLocalDays(startOfLocalDay(now), daysToMonday);
  nextWeek.setHours(morningHour, 0, 0, 0);

  return [
    {
      id: 'snooze-later',
      label: 'Snooze until later today',
      hint: laterClock,
      iso: later.toISOString(),
    },
    {
      id: 'snooze-tomorrow',
      label: 'Snooze until tomorrow morning',
      hint: `Tomorrow ${morningClock}`,
      iso: tomorrow.toISOString(),
    },
    {
      id: 'snooze-weekend',
      label: 'Snooze until this weekend',
      hint: `Sat ${weekendClock}`,
      iso: weekend.toISOString(),
    },
    {
      id: 'snooze-next-week',
      label: 'Snooze until next week',
      hint: `Mon ${morningClock}`,
      iso: nextWeek.toISOString(),
    },
  ];
}

const SECOND_TZ_PRESETS: ReadonlyArray<{
  readonly id: string;
  readonly city: string;
  readonly code: string;
}> = [
  { id: 'Europe/London', city: 'London', code: 'GMT/BST' },
  { id: 'America/New_York', city: 'New York', code: 'ET' },
  { id: 'America/Los_Angeles', city: 'San Francisco', code: 'PT' },
  { id: 'Asia/Tokyo', city: 'Tokyo', code: 'JST' },
  { id: 'Australia/Sydney', city: 'Sydney', code: 'AET' },
  { id: 'Asia/Singapore', city: 'Singapore', code: 'SGT' },
  { id: 'Europe/Berlin', city: 'Berlin', code: 'CET' },
  { id: 'Pacific/Auckland', city: 'Auckland', code: 'NZT' },
];

const FREE_TIMES_CHOICES: ReadonlyArray<{
  readonly range: FreeTimesRange;
  readonly label: string;
}> = [
  { range: 'nextThreeWorkdays', label: 'Next 3 workdays' },
  { range: 'todayAndTomorrow', label: 'Today & tomorrow' },
  { range: 'thisWeek', label: 'This week' },
  { range: 'nextWeek', label: 'Next week' },
];

const MAIL_FILTER_COMMANDS: ReadonlyArray<{
  readonly filter: MailFilter;
  readonly label: string;
}> = [
  { filter: 'left', label: 'Anything left?' },
  { filter: 'needsYou', label: 'Show needs you' },
  { filter: 'important', label: 'Show important' },
  { filter: 'starred', label: 'Show starred' },
  { filter: 'snoozed', label: 'Show snoozed' },
  { filter: 'scheduled', label: 'Show scheduled' },
  { filter: 'sent', label: 'Show sent' },
  { filter: 'archived', label: 'Show archived' },
];

const CMD_WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const CMD_MONTH_SHORT = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
] as const;

function formatFriendlyEventStart(date: Date, is24Hour: boolean): string {
  const wd = CMD_WEEKDAY_SHORT[date.getDay()];
  const mon = CMD_MONTH_SHORT[date.getMonth()];
  const clock = formatClock24ToLabel(
    `${pad2(date.getHours())}:${pad2(date.getMinutes())}`,
    is24Hour
  );
  return `${wd} ${date.getDate()} ${mon}, ${clock}`;
}

function resolveProjectColor(ink: ReturnType<typeof useInk>, project: Project): RGBA {
  if (ink.style.dots === 'ink') {
    return projectDot(ink, project.name) ?? ink.secondary;
  }
  return (
    parseHex(project.color) ??
    projectDot(ink, project.name) ??
    ink.dots[project.id % ink.dots.length] ??
    ink.accent
  );
}

/**
 * Centered modal Command Bar (`Ctrl+K`) with fuzzy search across actions, themes, emails,
 * projects, and calendar events, with full Arrow/Enter/Esc keyboard navigation.
 */
export function CommandBar({
  open: controlledOpen,
  onClose,
  onToggleTodoBar,
  onRestartFtue,
  platform = 'windows',
  now: controlledNow,
  className,
  style,
}: CommandBarProps): React.ReactElement | null {
  const ink = useInk();
  const themeCtx = useTheme();
  const app = useApp();

  const isOpen = controlledOpen !== undefined ? controlledOpen : app.commandBarOpen;
  const [query, setQuery] = useState('');
  const [selectedIndex, setSelectedIndex] = useState(0);
  const inputRef = useRef<HTMLInputElement | null>(null);
  const previousFocusRef = useRef<HTMLElement | null>(null);
  const rowRefs = useRef<Map<string, HTMLButtonElement>>(new Map());
  const now = useMemo(() => controlledNow ?? new Date(), [controlledNow, isOpen]);

  const closeBar = useCallback(
    (restoreFocus = true) => {
      if (onClose) {
        onClose();
      } else {
        app.setCommandBarOpen(false);
      }
      if (restoreFocus) {
        const prev = previousFocusRef.current;
        previousFocusRef.current = null;
        if (prev && prev.isConnected && typeof prev.focus === 'function') {
          requestAnimationFrame(() => {
            if (prev.isConnected) prev.focus();
          });
        }
      } else {
        previousFocusRef.current = null;
      }
    },
    [onClose, app]
  );

  // Reset search, capture previous focus, and focus input each time the bar opens.
  useEffect(() => {
    if (!isOpen) return;
    if (typeof document !== 'undefined' && document.activeElement instanceof HTMLElement) {
      previousFocusRef.current = document.activeElement;
    }
    setQuery('');
    setSelectedIndex(0);
    const raf = requestAnimationFrame(() => {
      inputRef.current?.focus();
    });
    return () => cancelAnimationFrame(raf);
  }, [isOpen]);

  const handleToggleTodoBar = useCallback(() => {
    if (onToggleTodoBar) {
      onToggleTodoBar();
      return;
    }
    const todoApi = typeof window !== 'undefined' ? window.woozy?.todoBar : undefined;
    if (todoApi?.toggle) {
      void todoApi.toggle().catch(() => {});
    } else {
      app.pushToast({
        text: 'To-Do Bar is available in the desktop app (Alt+Space).',
        tone: 'note',
      });
    }
  }, [onToggleTodoBar, app]);

  const is24Hour = app.preferences.clock === 'twentyFourHour';

  // Build full catalog of available commands, emails, projects, events, and themes.
  const allItems = useMemo<CommandPaletteItem[]>(() => {
    const items: CommandPaletteItem[] = [];
    const activeThreadKey = app.openThreadKey ?? app.selectedMailKey;
    const inboxOrSnoozedRow = activeThreadKey
      ? app.mailRows.find((r) => r.id === activeThreadKey) ??
        app.snoozedRows.find((r) => r.id === activeThreadKey) ??
        null
      : null;
    const archivedRow =
      activeThreadKey && !inboxOrSnoozedRow
        ? app.archivedRows.find((r) => r.id === activeThreadKey) ?? null
        : null;
    const activeRow = inboxOrSnoozedRow ?? archivedRow;
    const isArchivedRow = archivedRow !== null;

    // Use `currentColor` on standard icons so inverted selection rows (Noir/Terminal/Riso) flip icon contrast cleanly (UX-053).
    const iconColor = 'currentColor';

    // 1. Contextual thread actions when an email is open or selected in Mail
    if (activeRow) {
      items.push({
        id: 'act-reply',
        group: 'Actions',
        label: 'Reply',
        hint: 'R',
        hintIsKeyCap: true,
        searchText: 'reply draft answer respond email',
        icon: <MailIcon icon="arrowshape.turn.up.left" size={ICON_SIZE.control} color={iconColor} />,
        run: async () => {
          app.setActivePlace('mail');
          if (app.openThreadKey !== activeRow.id) {
            await app.selectThread(activeRow.id);
          }
          app.startReply(activeRow.id);
        },
      });

      if (isArchivedRow) {
        items.push({
          id: 'act-unarchive',
          group: 'Actions',
          label: 'Move back to inbox',
          searchText: 'unarchive restore inbox move back archived',
          icon: <MailIcon icon="archivebox" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.unarchiveThread(activeRow.id),
        });
      } else {
        items.push({
          id: 'act-archive',
          group: 'Actions',
          label: 'Archive',
          hint: 'E',
          hintIsKeyCap: true,
          searchText: 'archive done remove inbox clear',
          icon: <MailIcon icon="archivebox" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.archiveThread(activeRow.id),
        });

        const snoozeOptions = buildSnoozePresets(
          now,
          app.preferences.snoozeLaterHours,
          app.preferences.snoozeMorningHour,
          app.preferences.snoozeWeekendHour ?? 9,
          is24Hour
        );
        for (const opt of snoozeOptions) {
          items.push({
            id: `act-${opt.id}`,
            group: 'Actions',
            label: opt.label,
            hint: opt.hint,
            searchText: 'snooze later defer hide remind email weekend',
            icon: <MailIcon icon="clock" size={ICON_SIZE.control} color={iconColor} />,
            run: () => app.snoozeThread(activeRow.id, opt.iso),
          });
        }
      }

      items.push({
        id: 'act-forward',
        group: 'Actions',
        label: 'Forward',
        hint: 'F',
        hintIsKeyCap: true,
        searchText: 'forward send on fwd email',
        icon: <MailIcon icon="arrowshape.turn.up.right" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          const lastMsg = activeRow.thread.messages[activeRow.thread.messages.length - 1];
          const subject = activeRow.thread.subject.startsWith('Fwd:')
            ? activeRow.thread.subject
            : `Fwd: ${activeRow.thread.subject}`;
          const body = lastMsg
            ? `\n\n---------- Forwarded message ----------\nFrom: ${lastMsg.from.displayName} <${lastMsg.from.email}>\nSubject: ${lastMsg.subject}\n\n${lastMsg.bodyText}`
            : '';
          app.setActivePlace('mail');
          app.openCompose({
            accountId: activeRow.account.id,
            subject,
            body,
          });
        },
      });

      if (app.openThreadKey === activeRow.id) {
        items.push({
          id: 'act-back-inbox',
          group: 'Actions',
          label: 'Back to inbox',
          hint: formatShortcut('Esc', platform),
          hintIsKeyCap: true,
          searchText: 'back close email thread inbox list',
          icon: <MailIcon icon="chevron.left" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.closeThread(),
        });
      }

      items.push({
        id: 'act-labels',
        group: 'Actions',
        label: 'Labels…',
        hint: 'L',
        hintIsKeyCap: true,
        searchText: 'labels tag categorize organize email thread',
        icon: <MailIcon icon="tag" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.setActivePlace('mail');
          app.openLabelPicker(activeRow.id);
        },
      });

      items.push({
        id: 'act-star',
        group: 'Actions',
        label: activeRow.thread.isStarred ? 'Remove star' : 'Star',
        hint: 'S',
        hintIsKeyCap: true,
        searchText: 'star unstar flag favourite favorite',
        icon: (
          <MailIcon
            icon={activeRow.thread.isStarred ? 'star.fill' : 'star'}
            size={ICON_SIZE.control}
            color={iconColor}
          />
        ),
        run: () => app.toggleStarred(activeRow.id),
      });

      items.push({
        id: 'act-handled',
        group: 'Actions',
        label: activeRow.isHandled ? 'Mark as not handled' : 'Mark as handled',
        hint: 'H',
        hintIsKeyCap: true,
        searchText: 'handled dismiss no reply needed',
        icon: <MailIcon icon="text.badge.checkmark" size={ICON_SIZE.control} color={iconColor} />,
        run: () => app.toggleHandled(activeRow.id),
      });

      items.push({
        id: 'act-unread',
        group: 'Actions',
        label: activeRow.thread.isUnread ? 'Mark as read' : 'Mark as unread',
        hint: 'U',
        hintIsKeyCap: true,
        searchText: 'read unread toggle new mail',
        icon: <MailIcon icon="envelope.badge" size={ICON_SIZE.control} color={iconColor} />,
        run: () =>
          activeRow.thread.isUnread
            ? app.markThreadRead(activeRow.id)
            : app.markThreadUnread(activeRow.id),
      });

      if (!activeRow.link) {
        items.push({
          id: 'act-make-task',
          group: 'Actions',
          label: 'Add task from this email',
          hint: 'T',
          hintIsKeyCap: true,
          searchText: 'todo task woozy create',
          icon: <MailIcon icon="checklist" size={ICON_SIZE.control} color={iconColor} />,
          run: () => {
            const title =
              activeRow.brief?.task?.title?.trim() ||
              activeRow.brief?.ask?.trim() ||
              activeRow.thread.subject?.trim() ||
              'Follow up';
            return app.makeTaskFromThread(activeRow.id, {
              title,
              project: activeRow.brief?.task?.project ?? null,
            });
          },
        });
      }
    }

    // 2. Parked reply drafts
    for (const key of Object.keys(app.parkedDrafts)) {
      const row = app.mailRows.find((r) => r.id === key);
      if (!row) continue;
      const sender = rowSenderName(row);
      items.push({
        id: `act-resume-${key}`,
        group: 'Actions',
        label: `Go on with your reply to ${sender}`,
        hint: 'Draft',
        searchText: `draft reply resume ${sender} ${row.thread.subject}`,
        icon: <MailIcon icon="pencil.line" size={ICON_SIZE.control} color={iconColor} />,
        run: async () => {
          await app.openThreadInMail(key);
          app.startReply(key);
        },
      });
    }

    // 3. Core Global & Workspace Actions (every required prompt action included!)
    const hasComposeWords = Boolean(
      app.composeDraft.to.trim() || app.composeDraft.subject.trim() || app.composeDraft.body.trim()
    );
    items.push({
      id: 'act-compose',
      group: 'Actions',
      label: hasComposeWords ? 'Go on with your new email' : 'Compose new email',
      hint: formatShortcut('Mod+N', platform),
      hintIsKeyCap: true,
      searchText: 'compose write new email message draft',
      icon: <MailIcon icon="square.and.pencil" size={ICON_SIZE.control} color={iconColor} />,
      run: () => {
        app.setActivePlace('mail');
        app.openCompose();
      },
    });

    if (app.preferences.showsCalendar) {
      items.push({
        id: 'act-new-event',
        group: 'Actions',
        label: 'New event',
        hint: formatShortcut('Mod+Shift+N', platform),
        hintIsKeyCap: true,
        searchText: 'calendar meeting schedule add event',
        icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.setActivePlace('calendar');
          app.openNewEventForm();
        },
      });
    }

    items.push({
      id: 'act-refresh',
      group: 'Actions',
      label: 'Refresh',
      hint: formatShortcut('Mod+R', platform),
      hintIsKeyCap: true,
      searchText: 'refresh sync fetch reload check mail calendar tasks',
      icon: <MailIcon icon="arrow.clockwise" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.refreshActivePlace(),
    });

    // Navigation places
    if (app.uiSettings.homeShown) {
      items.push({
        id: 'act-go-home',
        group: 'Actions',
        label: 'Go to Home',
        hint: formatShortcut('Mod+0', platform),
        hintIsKeyCap: true,
        searchText: 'home dashboard today overview',
        icon: <MailIcon icon="house" size={ICON_SIZE.control} color={iconColor} />,
        run: () => app.setActivePlace('home'),
      });
    }

    items.push({
      id: 'act-go-mail',
      group: 'Actions',
      label: 'Go to Mail',
      hint: formatShortcut('Mod+1', platform),
      hintIsKeyCap: true,
      searchText: 'mail inbox messages switch place',
      icon: <MailIcon icon="envelope" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.setActivePlace('mail'),
    });

    if (app.preferences.showsCalendar) {
      items.push({
        id: 'act-go-calendar',
        group: 'Actions',
        label: 'Go to Calendar',
        hint: formatShortcut('Mod+2', platform),
        hintIsKeyCap: true,
        searchText: 'calendar schedule week day month events',
        icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color={iconColor} />,
        run: () => app.setActivePlace('calendar'),
      });
    }

    if (app.preferences.showsTasks) {
      items.push({
        id: 'act-go-tasks',
        group: 'Actions',
        label: 'Go to Tasks',
        hint: formatShortcut('Mod+3', platform),
        hintIsKeyCap: true,
        searchText: 'tasks projects tree board table todo',
        icon: <MailIcon icon="checklist" size={ICON_SIZE.control} color={iconColor} />,
        run: () => app.setActivePlace('tasks'),
      });
    }

    // Toggle Home screen on/off
    items.push({
      id: 'act-toggle-home',
      group: 'Actions',
      label: app.uiSettings.homeShown ? 'Hide Home' : 'Show Home',
      hint: app.uiSettings.homeShown ? 'On' : 'Off',
      searchText: 'toggle home dashboard enable disable screen',
      icon: <MailIcon icon="circle" size={ICON_SIZE.control} color={iconColor} />,
      run: async () => {
        const next = !app.uiSettings.homeShown;
        await app.updateUiSettings({ homeShown: next });
        if (!next && app.activePlace === 'home') {
          app.setActivePlace('mail');
        } else if (next) {
          app.setActivePlace('home');
        }
      },
    });

    // Tree Direction actions
    items.push({
      id: 'act-tree-horizontal',
      group: 'Actions',
      label: 'Tree: left to right',
      hint: app.flowAxis === 'horizontal' ? 'Current' : undefined,
      searchText: 'tree direction horizontal flow axis left right tasks',
      icon: <MailIcon icon="arrow.right" size={ICON_SIZE.control} color={iconColor} />,
      run: async () => {
        await app.setFlowAxis('horizontal');
        if (app.preferences.showsTasks) app.setActivePlace('tasks');
      },
    });

    items.push({
      id: 'act-tree-vertical',
      group: 'Actions',
      label: 'Tree: top to bottom',
      hint: app.flowAxis === 'vertical' ? 'Current' : undefined,
      searchText: 'tree direction vertical flow axis top down tasks',
      icon: <MailIcon icon="arrow.down" size={ICON_SIZE.control} color={iconColor} />,
      run: async () => {
        await app.setFlowAxis('vertical');
        if (app.preferences.showsTasks) app.setActivePlace('tasks');
      },
    });

    // Settings, AI Connections, FTUE, Accent, Mail Accounts, To-Do Bar, Shortcuts
    items.push({
      id: 'act-settings',
      group: 'Actions',
      label: 'Settings',
      hint: formatShortcut('Mod+,', platform),
      hintIsKeyCap: true,
      searchText: 'settings preferences configuration options appearance',
      icon: <MailIcon icon="gearshape" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.openSettings(),
    });

    items.push({
      id: 'act-ai-connections',
      group: 'Actions',
      label: 'AI Connections & Models',
      searchText: 'ai connections models providers claude gemini groq openai ollama lm studio scanner writer',
      icon: <MailIcon icon="sparkles" size={ICON_SIZE.control} color={iconColor} />,
      run: () => {
        app.openSettings('ai');
      },
    });

    items.push({
      id: 'act-accent-colour',
      group: 'Actions',
      label: 'Accent colour…',
      hint: themeCtx.customAccent ?? undefined,
      searchText: 'accent colour color wheel picker tint highlight theme appearance',
      icon: <MailIcon icon="eyedropper" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.openSettings('appearance'),
    });

    items.push({
      id: 'act-restart-ftue',
      group: 'Actions',
      label: 'Restart First-Time Setup…',
      searchText: 'ftue onboarding welcome wizard setup guide run setup restart tutorial walkthrough tour',
      icon: <MailIcon icon="sparkles" size={ICON_SIZE.control} color={iconColor} />,
      run: () => {
        if (onRestartFtue) {
          onRestartFtue();
          return;
        }
        app.openFtue(true);
      },
    });

    items.push({
      id: 'act-accounts',
      group: 'Actions',
      label: 'Mail Accounts',
      hint: app.accounts.length > 0 ? `${app.accounts.length}` : undefined,
      searchText: 'mail accounts gmail outlook imap connect add remove',
      icon: <MailIcon icon="at" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.setAccountsModalOpen(true),
    });

    items.push({
      id: 'act-todobar',
      group: 'Actions',
      label: 'Show To-Do Bar',
      hint: formatShortcut('Alt+Space', platform),
      hintIsKeyCap: true,
      searchText: 'todo bar floating pill sticky capture toggle',
      icon: <MailIcon icon="checklist" size={ICON_SIZE.control} color={iconColor} />,
      run: handleToggleTodoBar,
    });

    items.push({
      id: 'act-shortcuts',
      group: 'Actions',
      label: 'Keyboard shortcuts',
      hint: '?',
      hintIsKeyCap: true,
      searchText: 'keys shortcuts help hotkeys reference',
      icon: <MailIcon icon="keyboard" size={ICON_SIZE.control} color={iconColor} />,
      run: () => app.setShortcutsOpen(true),
    });

    // Quick mail filters & bulk fold/archive
    items.push({
      id: 'act-filter-unread',
      group: 'Actions',
      label: app.mailFilter === 'unread' ? 'Show all mail' : 'Show only unread',
      searchText: 'filter unread all inbox',
      icon: <MailIcon icon="line.3.horizontal.decrease" size={ICON_SIZE.control} color={iconColor} />,
      run: () => {
        app.setActivePlace('mail');
        app.setMailFilter(app.mailFilter === 'unread' ? 'all' : 'unread');
      },
    });

    for (const entry of MAIL_FILTER_COMMANDS) {
      if (entry.filter === app.mailFilter) continue;
      items.push({
        id: `act-filter-${entry.filter}`,
        group: 'Actions',
        label: entry.label,
        searchText:
          entry.filter === 'left'
            ? 'anything left waiting on you reply owe unanswered no reply unsent drafts loose ends inbox zero filter list'
            : `filter mail list ${entry.filter} ${entry.label}`,
        icon: <MailIcon icon="line.3.horizontal.decrease" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.setActivePlace('mail');
          app.setMailFilter(entry.filter);
        },
      });
    }

    // User-managed email label filter commands
    const commandLabels = app.accountFilter
      ? app.userLabels.filter((l) => l.accountId === app.accountFilter)
      : app.userLabels;
    for (const lbl of commandLabels) {
      items.push({
        id: `act-filter-label-${lbl.key}`,
        group: 'Actions',
        label: `Filter by label: ${lbl.name}`,
        hint: app.activeUserLabelKey === lbl.key ? 'Active' : undefined,
        searchText: `label tag filter mail ${lbl.name} ${lbl.id}`,
        icon: <MailIcon icon="tag" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.setActivePlace('mail');
          app.setActiveUserLabelKey(lbl.key);
        },
      });
    }

    if (app.visibleBulkKeys ? app.visibleBulkKeys.size > 0 : app.mailRows.some((r) => r.thread.isBulk)) {
      items.push({
        id: 'act-toggle-bulk',
        group: 'Actions',
        label: app.bulkFolded
          ? 'Show receipts and newsletters'
          : 'Hide receipts and newsletters',
        searchText: 'bulk receipts newsletters fold expand',
        icon: <MailIcon icon="tray" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.setActivePlace('mail');
          app.toggleBulkFold();
        },
      });
      items.push({
        id: 'act-archive-bulk',
        group: 'Actions',
        label: 'Archive all receipts and newsletters',
        searchText: 'archive all bulk receipts newsletters clear',
        icon: <MailIcon icon="archivebox" size={ICON_SIZE.control} color={iconColor} />,
        run: () => app.archiveAllBulk(),
      });
    }

    // Reply Snippets
    for (const snippet of app.snippets) {
      items.push({
        id: `act-snippet-${snippet.id}`,
        group: 'Actions',
        label: `Copy snippet: ${snippet.name}`,
        hint: snippet.shortcut,
        searchText: `snippet template blurb copy insert ${snippet.name} ${snippet.shortcut}`,
        icon: <MailIcon icon="text.quote" size={ICON_SIZE.control} color={iconColor} />,
        run: async () => {
          try {
            await navigator.clipboard?.writeText(snippet.body);
            app.pushToast({ text: `Copied snippet “${snippet.name}”.`, tone: 'done' });
          } catch {
            app.pushToast({ text: `Snippet: ${snippet.name}`, tone: 'note' });
          }
        },
      });
    }

    // Calendar view jumps, span switches, calendars, sets, free times, & second time zone (AppModel+Calendar.swift:95-152)
    if (app.preferences.showsCalendar) {
      items.push({
        id: 'act-cal-today',
        group: 'Actions',
        label: 'Calendar: Go to today',
        hint: 'T',
        hintIsKeyCap: true,
        searchText: 'calendar today now',
        icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.goToCalendarToday();
          app.setActivePlace('calendar');
        },
      });

      const spanOptions: ReadonlyArray<{ readonly span: CalendarSpan; readonly label: string; readonly key: string }> = [
        { span: 'day', label: 'Calendar: Day view', key: 'D' },
        { span: 'threeDay', label: 'Calendar: 3 days view', key: '' },
        { span: 'week', label: 'Calendar: Week view', key: 'W' },
        { span: 'month', label: 'Calendar: Month view', key: 'M' },
      ];
      for (const sp of spanOptions) {
        items.push({
          id: `act-cal-span-${sp.span}`,
          group: 'Actions',
          label: sp.label,
          hint: sp.key || (app.calendarSpan === sp.span ? 'Current' : undefined),
          hintIsKeyCap: Boolean(sp.key),
          searchText: `calendar span view ${sp.label}`,
          icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color={iconColor} />,
          run: () => {
            app.setCalendarSpan(sp.span);
            app.setActivePlace('calendar');
          },
        });
      }

      items.push({
        id: 'act-cal-next',
        group: 'Actions',
        label: 'Calendar: Next period',
        hint: 'J',
        hintIsKeyCap: true,
        searchText: 'calendar next week day month forward later',
        icon: <MailIcon icon="chevron.right" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.stepCalendarPeriod(1);
          app.setActivePlace('calendar');
        },
      });

      items.push({
        id: 'act-cal-prev',
        group: 'Actions',
        label: 'Calendar: Previous period',
        hint: 'K',
        hintIsKeyCap: true,
        searchText: 'calendar previous week day month back earlier',
        icon: <MailIcon icon="chevron.left" size={ICON_SIZE.control} color={iconColor} />,
        run: () => {
          app.stepCalendarPeriod(-1);
          app.setActivePlace('calendar');
        },
      });

      const hiddenSet = new Set(app.hiddenCalendarIds);
      for (const cal of app.calendars) {
        const isHidden = hiddenSet.has(cal.id);
        items.push({
          id: `act-cal-toggle-${cal.id}`,
          group: 'Actions',
          label: isHidden ? `Show calendar: ${cal.title}` : `Hide calendar: ${cal.title}`,
          searchText: `calendar toggle show hide ${cal.title}`,
          icon: <MailIcon icon={isHidden ? 'eye' : 'eye.slash'} size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.toggleCalendarVisibility(cal.id),
        });
      }

      for (const calSet of app.calendarSets) {
        items.push({
          id: `act-calset-${calSet.id}`,
          group: 'Actions',
          label: `Calendar set: ${calSet.name}`,
          hint: app.activeCalendarSetId === calSet.id ? 'Current' : undefined,
          searchText: `calendar set focus view ${calSet.name}`,
          icon: <MailIcon icon="square.stack" size={ICON_SIZE.control} color={iconColor} />,
          run: async () => {
            await app.applyCalendarSet(calSet.id);
            app.setActivePlace('calendar');
          },
        });
      }

      if (app.hiddenCalendarIds.length > 0) {
        items.push({
          id: 'act-calset-all',
          group: 'Actions',
          label: 'Show all calendars',
          searchText: 'calendar set show all visible',
          icon: <MailIcon icon="square.stack" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.showAllCalendars(),
        });
      }

      for (const choice of FREE_TIMES_CHOICES) {
        items.push({
          id: `act-free-${choice.range}`,
          group: 'Actions',
          label: `Copy free times: ${choice.label}`,
          searchText: `availability free times slots schedule share copy calendar ${choice.label}`,
          icon: <MailIcon icon="calendar.badge.clock" size={ICON_SIZE.control} color={iconColor} />,
          run: async () => {
            const res = await app.loadFreeTimes(choice.range);
            const text = res?.formattedText?.trim();
            if (text) {
              try {
                await navigator.clipboard?.writeText(text);
              } catch {
                // Clipboard unavailable in headless test environments
              }
              app.pushToast({ text: `Copied free times (${choice.label}).`, tone: 'done' });
            } else if (res?.outcome === 'notLoaded') {
              app.pushToast({ text: 'Open Calendar first to load your schedule.', tone: 'note' });
            } else {
              app.pushToast({ text: 'No open slots found for that range.', tone: 'note' });
            }
          },
        });
      }

      if (app.preferences.secondTimeZone && app.preferences.secondTimeZone !== 'off') {
        items.push({
          id: 'act-tz-off',
          group: 'Actions',
          label: 'Hide second time zone',
          hint: app.preferences.secondTimeZone,
          searchText: 'time zone timezone world clock hide off',
          icon: <MailIcon icon="globe" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.updatePreferences({ secondTimeZone: 'off' }),
        });
      }

      for (const preset of SECOND_TZ_PRESETS) {
        if (app.preferences.secondTimeZone === preset.id) continue;
        items.push({
          id: `act-tz-${preset.id}`,
          group: 'Actions',
          label: `Second time zone: ${preset.city}`,
          hint: preset.code,
          searchText: `time zone timezone world clock ${preset.city} ${preset.code} ${preset.id}`,
          icon: <MailIcon icon="globe" size={ICON_SIZE.control} color={iconColor} />,
          run: async () => {
            await app.updatePreferences({ secondTimeZone: preset.id });
            app.setActivePlace('calendar');
          },
        });
      }
    }

    // 4. Emails (Mail group — include sender emails, snippets, and body previews so local search matches body/company names too)
    for (const row of app.mailRows) {
      const sender = rowSenderName(row);
      const label = row.brief?.ask?.trim() || `${sender}: ${row.thread.subject}`;
      const bodyPreview = row.thread.messages
        .slice(-3)
        .map((m) =>
          [m.from.displayName, m.from.name, m.from.email, m.snippet, m.bodyText.slice(0, 280)]
            .filter(Boolean)
            .join(' ')
        )
        .join(' ');
      items.push({
        id: `mail-${row.id}`,
        group: 'Mail',
        label,
        hint: sender,
        searchText: `${sender} ${row.thread.subject} ${row.account.label} ${row.brief?.ask ?? ''} ${row.brief?.want ?? ''} ${row.brief?.task?.title ?? ''} ${bodyPreview}`,
        icon: <Dot color={accountDot(ink, row.account.colorIndex)} size={8} />,
        run: () => app.openThreadInMail(row.id),
      });
    }

    // 5. Projects (Projects group)
    if (app.preferences.showsTasks) {
      for (const project of app.projects) {
        const hint = project.nowTitle
          ? `Doing: ${project.nowTitle}`
          : project.canStartCount > 0
            ? `${project.canStartCount} can start`
            : project.status === 'done'
              ? 'Done'
              : project.status === 'on_hold'
                ? 'On hold'
                : undefined;
        items.push({
          id: `project-${project.id}`,
          group: 'Projects',
          label: project.name,
          hint,
          searchText: `project task tree ${project.name} ${project.nowTitle ?? ''} ${project.status}`,
          icon: <Dot color={resolveProjectColor(ink, project)} size={8} />,
          run: () => app.openProjectInTasks(project.id),
        });
      }
    }

    // 6. Calendar events (Events group)
    if (app.preferences.showsCalendar) {
      const hidden = new Set(app.hiddenCalendarIds);
      const visible = app.calendarEvents
        .filter((e) => !hidden.has(e.calendarId))
        .slice(0, 20);
      for (const ev of visible) {
        const start = new Date(ev.start);
        const when = ev.isAllDay
          ? 'All day'
          : Number.isFinite(start.getTime())
            ? formatFriendlyEventStart(start, is24Hour)
            : '';
        items.push({
          id: `event-${ev.id}`,
          group: 'Events',
          label: ev.title,
          hint: when,
          searchText: `event calendar meeting ${ev.title} ${ev.location ?? ''}`,
          icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color={iconColor} />,
          run: () => app.openEventInCalendar(ev.id),
        });
      }
    }

    // 7. All 20 Themes (Switch Theme)
    for (const theme of themeCtx.themes) {
      const isCurrent = theme.id === themeCtx.themeId;
      const previewInk = theme.makeInk(ink.isDark, false, ink.face);
      items.push({
        id: `theme-${theme.id}`,
        group: 'Themes',
        label: `Switch theme: ${theme.name}`,
        hint: isCurrent ? 'Current' : theme.summary,
        searchText: `switch theme look appearance ${theme.name} ${theme.id} ${theme.summary} ${theme.category}`,
        icon: <Dot color={previewInk.accent} size={8} />,
        run: async () => {
          themeCtx.setThemeId(theme.id);
          await app.updateAppearance({ theme: theme.id as ThemeId });
          app.pushToast({ text: `Theme set to ${theme.name}`, tone: 'done' });
        },
      });
    }

    return items;
  }, [app, ink, themeCtx, now, is24Hour, platform, handleToggleTodoBar, onRestartFtue]);

  // Filter & rank items based on fuzzy query, plus quick-add event, jump-to-date, and trailing Search All Mail.
  const filteredItems = useMemo<CommandPaletteItem[]>(() => {
    const trimmed = query.trim();

    if (!trimmed) {
      // Curated rest order: core Actions (capped so secondary filters/timezones don't crowd the initial list), top 6 Mail rows, active Projects, and Switch theme preview entries
      const quietPrefix = /^(act-filter-(?!unread)|act-cal-toggle-|act-calset-|act-free-|act-tz-|act-snippet-|act-cal-span-|act-cal-next|act-cal-prev)/;
      const actions = allItems.filter((i) => i.group === 'Actions' && !quietPrefix.test(i.id));
      const mail = allItems.filter((i) => i.group === 'Mail').slice(0, 6);
      const projects = allItems.filter((i) => i.group === 'Projects').slice(0, 6);
      const themes = allItems.filter((i) => i.group === 'Themes').slice(0, 5);
      return [...actions, ...mail, ...projects, ...themes];
    }

    const scored: Array<{ readonly item: CommandPaletteItem; readonly score: number }> = [];
    for (const item of allItems) {
      const score = fuzzyMatchScore(trimmed, item.label, item.searchText);
      if (score !== null) {
        scored.push({ item, score });
      }
    }

    // Order groups dynamically by their strongest match so exact matches (e.g. "theme noir", "Nadia", "Campfire") always land at index 0
    const baseOrder: CommandGroup[] = ['Actions', 'Mail', 'Projects', 'Events', 'Themes', 'All mail'];
    const buckets = new Map<
      CommandGroup,
      { items: Array<{ readonly item: CommandPaletteItem; readonly score: number }>; best: number }
    >();
    for (const entry of scored) {
      let bucket = buckets.get(entry.item.group);
      if (!bucket) {
        bucket = { items: [], best: entry.score };
        buckets.set(entry.item.group, bucket);
      }
      bucket.items.push(entry);
      if (entry.score > bucket.best) bucket.best = entry.score;
    }

    const orderedGroups = Array.from(buckets.entries())
      .sort((a, b) => {
        if (b[1].best !== a[1].best) return b[1].best - a[1].best;
        return baseOrder.indexOf(a[0]) - baseOrder.indexOf(b[0]);
      })
      .map(([, bucket]) =>
        bucket.items.sort((a, b) => b.score - a.score).map((entry) => entry.item)
      );

    const result: CommandPaletteItem[] = [];
    for (const groupItems of orderedGroups) {
      result.push(...groupItems);
    }

    // Offer natural-language jump-to-day or quick-add event if typed query mentions a date/time
    if (app.preferences.showsCalendar) {
      const parsed = parseCalendarQuickAdd(trimmed, now);
      if (parsed.saysWhen) {
        const resolved = resolveCalendarQuickAdd(parsed, { now });
        if (parsed.title.trim().length > 0) {
          result.push({
            id: 'quick-add-event',
            group: 'Events',
            label: `New event: ${resolved.title}`,
            hint: resolved.previewText,
            searchText: trimmed,
            icon: <MailIcon icon="calendar.badge.plus" size={ICON_SIZE.control} color="currentColor" />,
            run: () => {
              app.setActivePlace('calendar');
              app.openNewEventForm({
                title: resolved.title,
                start: resolved.start.toISOString(),
                end: resolved.end.toISOString(),
                isAllDay: resolved.isAllDay,
                repeatRule: resolved.repeatRule,
              });
            },
          });
        } else {
          const targetIso = formatIsoDate(resolved.start);
          const friendly = `${CMD_WEEKDAY_SHORT[resolved.start.getDay()]} ${resolved.start.getDate()} ${CMD_MONTH_SHORT[resolved.start.getMonth()]}`;
          result.unshift({
            id: 'cal-goto-day',
            group: 'Events',
            label: `Go to ${friendly}`,
            hint: formatShortcut('Enter', platform),
            hintIsKeyCap: true,
            searchText: trimmed,
            icon: <MailIcon icon="calendar" size={ICON_SIZE.control} color="currentColor" />,
            run: () => {
              app.setCalendarAnchorDate(targetIso);
              app.setActivePlace('calendar');
            },
          });
        }
      }
    }

    // Trailing "Search all mail for …" always available when query is non-empty
    result.push({
      id: 'act-search-all-mail',
      group: 'All mail',
      label: `Search all mail for “${trimmed}”`,
      hint: formatShortcut('Enter', platform),
      hintIsKeyCap: true,
      searchText: trimmed,
      icon: <MailIcon icon="magnifyingglass" size={ICON_SIZE.control} color="currentColor" />,
      run: async () => {
        app.setActivePlace('mail');
        app.setSearchOpen(true);
        app.setSearchQuery(trimmed);
        await app.searchAllMail(trimmed);
      },
    });

    return result;
  }, [allItems, query, app, ink, now, platform]);

  // Keep selected index within bounds as query filters the list.
  useEffect(() => {
    setSelectedIndex((prev) => {
      if (filteredItems.length === 0) return 0;
      return Math.min(prev, filteredItems.length - 1);
    });
  }, [filteredItems.length]);

  // Scroll selected row into view smoothly on keyboard moves.
  useEffect(() => {
    if (!isOpen) return;
    const activeItem = filteredItems[selectedIndex];
    if (!activeItem) return;
    const node = rowRefs.current.get(activeItem.id);
    if (node && typeof node.scrollIntoView === 'function') {
      node.scrollIntoView({ block: 'nearest' });
    }
  }, [isOpen, selectedIndex, filteredItems]);

  const executeItem = useCallback(
    (item: CommandPaletteItem) => {
      closeBar(false);
      void Promise.resolve(item.run());
    },
    [closeBar]
  );

  // Full Arrow / Enter / Esc / Home / End keyboard navigation while modal is open.
  useEffect(() => {
    if (!isOpen) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (isImeComposing(event)) return;

      if (event.key === 'Escape') {
        event.preventDefault();
        event.stopPropagation();
        closeBar(true);
        return;
      }

      if (event.key === 'ArrowDown') {
        event.preventDefault();
        setSelectedIndex((prev) => Math.min(Math.max(0, filteredItems.length - 1), prev + 1));
        return;
      }

      if (event.key === 'ArrowUp') {
        event.preventDefault();
        setSelectedIndex((prev) => Math.max(0, prev - 1));
        return;
      }

      // Allow Home / End to move the text caret inside the search input when query is non-empty (UX-028).
      const editingQuery = event.target === inputRef.current && query.length > 0;
      if (event.key === 'Home' && !editingQuery) {
        event.preventDefault();
        setSelectedIndex(0);
        return;
      }

      if (event.key === 'End' && !editingQuery) {
        event.preventDefault();
        setSelectedIndex(Math.max(0, filteredItems.length - 1));
        return;
      }

      if (event.key === 'Enter') {
        const chosen = filteredItems[selectedIndex];
        if (chosen) {
          event.preventDefault();
          event.stopPropagation();
          executeItem(chosen);
        }
      }
    };

    window.addEventListener('keydown', onKeyDown, true);
    return () => window.removeEventListener('keydown', onKeyDown, true);
  }, [isOpen, filteredItems, selectedIndex, query.length, closeBar, executeItem]);

  if (!isOpen) return null;

  const inputTypo = resolveRoleTypography(ink, 'title', 400, 'body');
  const rowTitleTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const rowHintTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const modalRadius = ink.style.squareShapes ? 0 : ink.radius.modal;
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeWidth = boxEdgeWidth(ink, STROKE.edge(ink));
  const placeholder = app.activePlace === 'calendar'
    ? 'Search events or run a command'
    : app.activePlace === 'tasks'
      ? 'Find a project or run a command'
      : 'Search mail or run a command';

  const activeItemId = filteredItems[selectedIndex]?.id;

  return (
    <div
      role="presentation"
      data-testid="command-bar-backdrop"
      onMouseDown={(event) => {
        if (event.target === event.currentTarget) closeBar();
      }}
      className={className}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 150,
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'flex-start',
        paddingTop: 'clamp(16px, 14vh, 96px)',
        paddingLeft: SPACE.l,
        paddingRight: SPACE.l,
        paddingBottom: SPACE.l,
        boxSizing: 'border-box',
        backgroundColor:
          !ink.isDark && ink.style.loud === null
            ? 'rgba(15, 23, 42, 0.22)'
            : rgbaToCss(ink.veil),
        backdropFilter: themeCtx.reduceTransparency ? undefined : 'blur(3px)',
        WebkitBackdropFilter: themeCtx.reduceTransparency ? undefined : 'blur(3px)',
        ...style,
      }}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="Command bar"
        data-testid="command-bar-modal"
        className="woozy-animate-modal"
        style={{
          width: '100%',
          maxWidth: 560,
          display: 'flex',
          flexDirection: 'column',
          maxHeight: '100%',
          borderRadius: modalRadius,
          backgroundColor: rgbaToCss(ink.raised),
          border: `${edgeWidth}px solid ${rgbaToCss(edgeColor)}`,
          boxShadow: shadowsToCss(ink.modalShadows),
          overflow: 'hidden',
          color: rgbaToCss(ink.primary),
        }}
      >
        {/* Search Input Header */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.m,
            paddingLeft: SPACE.s + SPACE.m,
            paddingRight: SPACE.s + SPACE.m,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.l,
          }}
        >
          <span
            aria-hidden="true"
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              justifyContent: 'center',
              width: ICON_SIZE.control + 4,
              flexShrink: 0,
            }}
          >
            <MailIcon
              icon="magnifyingglass"
              size={ICON_SIZE.control}
              weight={600}
              color={rgbaToCss(ink.secondary)}
            />
          </span>

          <input
            ref={inputRef}
            type="text"
            role="combobox"
            aria-expanded="true"
            aria-controls="woozy-command-listbox"
            aria-activedescendant={activeItemId ? `cmd-opt-${activeItemId}` : undefined}
            aria-label={placeholder}
            data-testid="command-bar-input"
            value={query}
            onChange={(e) => {
              setQuery(e.target.value);
              setSelectedIndex(0);
            }}
            placeholder={placeholder}
            autoComplete="off"
            spellCheck={false}
            style={{
              flex: 1,
              minWidth: 0,
              border: 'none',
              outline: 'none',
              background: 'transparent',
              color: rgbaToCss(ink.primary),
              fontFamily: inputTypo.fontFamily,
              fontSize: inputTypo.fontSizePx,
              fontWeight: inputTypo.fontWeight,
              letterSpacing: inputTypo.letterSpacingPx,
              lineHeight: inputTypo.lineHeightCss,
            }}
          />
        </div>

        {/* Hairline Divider */}
        <div
          aria-hidden="true"
          style={{
            height: 'var(--ink-hairline)',
            backgroundColor: rgbaToCss(ink.rule),
            flexShrink: 0,
          }}
        />

        {/* Results List */}
        <div
          id="woozy-command-listbox"
          role="listbox"
          aria-label="Command results"
          style={{
            flex: 1,
            maxHeight: 'min(46vh, calc(100vh - 150px))',
            minHeight: 0,
            overflowY: 'auto',
            padding: SPACE.s,
          }}
        >
          {filteredItems.length === 0 ? (
            <div style={{ padding: SPACE.m }}>
              <EmptyState
                title={query.trim() ? `No results for “${query.trim()}”` : 'Nothing to show'}
                detail="Try a different name or a shorter command."
              />
            </div>
          ) : (
            filteredItems.map((item, index) => {
              const showHeader = index === 0 || filteredItems[index - 1].group !== item.group;
              const isSelected = index === selectedIndex;
              const surface = computeRowSurface(ink, {
                open: isSelected,
                hovering: false,
                radius: ink.radius.control,
                openFill: ink.selection,
              });
              const fgCss = surface.foregroundOverride
                ? rgbaToCss(surface.foregroundOverride)
                : rgbaToCss(ink.primary);
              const hintCss = surface.foregroundOverride
                ? rgbaToCss(surface.foregroundOverride)
                : rgbaToCss(ink.secondary);

              return (
                <React.Fragment key={item.id}>
                  {showHeader && (
                    <SectionHeader
                      title={item.group}
                      style={{
                        paddingLeft: SPACE.m + ICON_SIZE.control + 4 + SPACE.m,
                        paddingTop: index === 0 ? SPACE.xs : SPACE.m,
                        paddingBottom: SPACE.xs,
                      }}
                    />
                  )}
                  <button
                    ref={(el) => {
                      if (el) rowRefs.current.set(item.id, el);
                      else rowRefs.current.delete(item.id);
                    }}
                    id={`cmd-opt-${item.id}`}
                    type="button"
                    role="option"
                    aria-selected={isSelected}
                    title={item.label}
                    data-testid={`command-item-${item.id}`}
                    onClick={() => executeItem(item)}
                    onMouseEnter={() => {
                      if (selectedIndex !== index) setSelectedIndex(index);
                    }}
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: SPACE.m,
                      width: '100%',
                      minHeight: 40,
                      paddingLeft: SPACE.m,
                      paddingRight: SPACE.m,
                      textAlign: 'left',
                      cursor: 'pointer',
                      color: fgCss,
                      transition: 'background-color 100ms ease-out',
                      ...surface.style,
                    }}
                  >
                    <span
                      aria-hidden="true"
                      style={{
                        display: 'inline-flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        width: ICON_SIZE.control + 4,
                        flexShrink: 0,
                        color: surface.foregroundOverride
                          ? rgbaToCss(surface.foregroundOverride)
                          : item.id === 'quick-add-event'
                            ? rgbaToCss(ink.accentText)
                            : rgbaToCss(ink.secondary),
                      }}
                    >
                      {item.icon}
                    </span>

                    <span
                      style={{
                        flex: 1,
                        minWidth: 0,
                        fontFamily: rowTitleTypo.fontFamily,
                        fontSize: rowTitleTypo.fontSizePx,
                        fontWeight: rowTitleTypo.fontWeight,
                        lineHeight: rowTitleTypo.lineHeightCss,
                        color: fgCss,
                        whiteSpace: 'nowrap',
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                      }}
                    >
                      {item.label}
                    </span>

                    {item.hint &&
                      (item.hintIsKeyCap ? (
                        <KeyCap
                          text={item.hint}
                          variant="badge"
                          style={
                            surface.foregroundOverride
                              ? {
                                  color: hintCss,
                                  backgroundColor: 'transparent',
                                  borderColor: hintCss,
                                  boxShadow: 'none',
                                }
                              : undefined
                          }
                        />
                      ) : (
                        <span
                          style={{
                            fontFamily: rowHintTypo.fontFamily,
                            fontSize: rowHintTypo.fontSizePx,
                            fontWeight: rowHintTypo.fontWeight,
                            lineHeight: rowHintTypo.lineHeightCss,
                            color: hintCss,
                            whiteSpace: 'nowrap',
                            flexShrink: 0,
                            maxWidth: 180,
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                          }}
                        >
                          {item.hint}
                        </span>
                      ))}
                  </button>
                </React.Fragment>
              );
            })
          )}
        </div>
        <CommandBarFooter hasResults={filteredItems.length > 0} />
      </div>
    </div>
  );
}

function CommandBarFooter({ hasResults }: { readonly hasResults: boolean }): React.ReactElement {
  const ink = useInk();
  const hintTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const hint = (key: string, label: string): React.ReactElement => (
    <span style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.xs, whiteSpace: 'nowrap' }}>
      <KeyCap text={key} variant="badge" />
      <span
        style={{
          fontFamily: hintTypo.fontFamily,
          fontSize: hintTypo.fontSizePx,
          fontWeight: hintTypo.fontWeight,
          lineHeight: hintTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
    </span>
  );

  const label = hasResults
    ? 'Use Up and Down to move, Enter to select, Escape to close'
    : 'Escape to close';
  return (
    <div
      aria-label={label}
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: SPACE.m,
        padding: `${SPACE.s}px ${SPACE.l}px`,
        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        flexShrink: 0,
      }}
    >
      {hasResults && hint('↑ ↓', 'move')}
      {hasResults && hint('Enter', 'select')}
      <span style={{ flex: 1 }} />
      {hint('Esc', 'close')}
    </div>
  );
}
