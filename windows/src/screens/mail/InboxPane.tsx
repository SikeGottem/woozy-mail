// Mail Inbox left column: responsive date header, operator-aware BoxField search + progressive streaming search, TabRow filters + Smart Auto-Sort categories, AI Health banner, Promo Auto-Fold guardrail, Waiting Reply badges, Not Sorted Yet & Last Checked footer, full Snooze/FollowUp context menus, and keyboard nav.
import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { AlertCircle, CheckCheck, Inbox as InboxIcon } from 'lucide-react';
import {
  Banner,
  BoxField,
  Dot,
  EmptyState,
  FloatingCard,
  IconButton,
  KeyCap,
  MailIcon,
  MenuWord,
  ProgressDot,
  SectionHeader,
  TabRow,
  TextButton,
  type MenuOption,
  type TabItem,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  accentGlyph,
  accountDot,
  deadlineToneColor,
  doneMark,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { FloodPane, InkScope, useInk } from '../../theme/ThemeProvider';
import { EDGE, ICON_SIZE, SPACE } from '../../theme/types';
import type { InboxRow, MailFilter, MailLabel, ScheduledSend } from '../../types/models';
import { sameValues } from '../../utils/keepUnchanged';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { useStableCallback } from '../../utils/useStableCallback';
import { AIHealthAlertBanner } from '../compose/AIHealthAlertBanner';
import { buildForwardPrefill } from '../compose/composeHelpers';
import { ScheduledListView } from '../compose/ScheduledListView';
import {
  getV14Prefs,
  type AIHealthAlert,
  type BriefLabel,
} from '../compose/v14WritingBridge';
import { computeRowSurface } from '../shell/shellChrome';
import { LeftDraftList, LeftHeadView, OwedActions } from './AnythingLeft';
import { buildLeftHead, type LeftDraft } from './looseEnds';
import { resolveLabelSwatchColor, resolveLabelsForRow } from './labelPalette';
import { MailLabelPill } from './MailLabelPill';
import { MailLabelsSection } from './MailLabelsSection';
import {
  buildAccountStatusBanners,
  computeFollowUpPresets,
  computeSnoozePresets,
  formatCheckedTooltip,
  formatDeadlineInfo,
  formatInboxDateHeader,
  formatLastCheckedFooter,
  formatRowTime,
  formatSnoozeUntil,
  formatTimeOfDay,
  getFreshBrief,
  getRowImportance,
  getSmartLabelMeta,
  groupInboxRows,
  groupLeftRows,
  is24HourClock,
  isPromoAutoFoldedRow,
  noReplyWords,
  openExternalUrlSafely,
  rowPrimaryAddress,
  rowSenderDisplay,
  SMART_LABEL_CATALOG,
} from './mailHelpers';
import {
  buildScopedRemoteSearchQuery,
  isMailQueryEmpty,
  matchesMailQuery,
  parseMailQuery,
} from './mailQuery';

/** The rows actually on screen, including operator searches, streaming results, and local category filters. */
export interface VisibleInbox {
  readonly rows: readonly InboxRow[];
  readonly scope: string | null;
  readonly searching: boolean;
}

export interface InboxPaneProps {
  readonly onVisibleInboxChange?: (view: VisibleInbox) => void;
  /** Whether the Today strip is currently shown beside Mail (hides redundant next-event strip). */
  readonly todayStripShown?: boolean;
  /** Available pixel width of this pane for responsive date header formatting. */
  readonly width?: number;
  /** Optional callback to open snooze popover for a thread key. */
  readonly onRequestSnooze?: (threadKey: string) => void;
  /** Optional callback to open follow-up reminder popover for a thread key. */
  readonly onRequestFollowUp?: (threadKey: string) => void;
  /** Attach J/K/Enter/E/R/S/U/H keyboard listener directly when rendered standalone (MailScreen passes false to avoid double-handling). */
  readonly enableKeyboardNav?: boolean;
  /** Ref callback exposing the inline search input focus trigger. */
  readonly searchFocusTrigger?: number;
  /** Optional v0.14 AI health alert override (Phase 4 forward compat). */
  readonly aiHealthAlert?: AIHealthAlert | null;
  /** Optional Smart Auto-Sort override (defaults to `preferences.smartAutoSort ?? true`). */
  readonly smartAutoSort?: boolean;
  /** Optional Promo Auto-Fold override (defaults to `preferences.promoAutoFold ?? true`). */
  readonly promoAutoFold?: boolean;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

const FILTER_TABS: readonly TabItem[] = [
  { id: 'all', title: 'All', help: 'Your inbox' },
  {
    id: 'left',
    title: 'Anything left?',
    help: "Who's waiting on you, who hasn't replied, and drafts never sent",
  },
  { id: 'needsYou', title: 'Needs you', help: 'Emails waiting on you' },
  { id: 'unread', title: 'Unread', help: 'Show unread mail' },
  { id: 'important', title: 'Important', help: 'Show important mail' },
  { id: 'starred', title: 'Starred', help: 'Show starred mail' },
  { id: 'snoozed', title: 'Snoozed', help: 'Show snoozed mail' },
  { id: 'scheduled', title: 'Scheduled', help: 'Show scheduled sends' },
  { id: 'sent', title: 'Sent', help: 'Show sent mail' },
  { id: 'archived', title: 'Archived', help: 'Show archived mail' },
];

type InboxRowSection =
  | 'owed'
  | 'noReply'
  | 'needsYou'
  | 'waiting'
  | 'reading'
  | 'notSortedYet'
  | 'bulk'
  | 'handled'
  | 'flat';

/** Computes the exact visible row ordering in the inbox for deterministic J/K keyboard stepping. */
export function getOrderedInboxRows(params: {
  filter: MailFilter;
  filteredRows: readonly InboxRow[];
  remoteRows: readonly InboxRow[] | null;
  searchQuery: string;
  bulkFolded: boolean;
  followUps: Record<string, { threadKey: string; due: string; since: string }>;
  smartAutoSort?: boolean;
  promoAutoFold?: boolean;
  flat?: boolean;
}): InboxRow[] {
  const {
    filter,
    filteredRows,
    remoteRows,
    searchQuery,
    bulkFolded,
    followUps,
    smartAutoSort = true,
    promoAutoFold = true,
  } = params;
  if (filter === 'scheduled') return [];

  const out: InboxRow[] = [];
  const seen = new Set<string>();
  const pushUnique = (list: readonly InboxRow[]): void => {
    for (const r of list) {
      if (!seen.has(r.id)) {
        seen.add(r.id);
        out.push(r);
      }
    }
  };

  if (searchQuery.trim() && remoteRows && remoteRows.length > 0) {
    const localIds = new Set(filteredRows.map((r) => r.id));
    pushUnique(remoteRows.filter((r) => !localIds.has(r.id)));
  }

  if (filter === 'all' && !params.flat) {
    const groups = groupInboxRows(filteredRows, followUps, { smartAutoSort, promoAutoFold });
    pushUnique(groups.noReply);
    pushUnique(groups.needsYou);
    pushUnique(groups.waiting);
    pushUnique(groups.reading);
    pushUnique(groups.notSortedYet);
    if (!bulkFolded) {
      pushUnique(groups.everythingElse);
    }
    pushUnique(groups.handled);
    return out;
  }

  pushUnique(filteredRows);
  return out;
}

interface ContextMenuState {
  readonly x: number;
  readonly y: number;
  readonly row: InboxRow;
}

export function InboxPane({
  onVisibleInboxChange,
  todayStripShown = false,
  width = 380,
  onRequestSnooze,
  onRequestFollowUp,
  enableKeyboardNav = true,
  searchFocusTrigger = 0,
  aiHealthAlert,
  smartAutoSort: smartAutoSortProp,
  promoAutoFold: promoAutoFoldProp,
  className,
  style,
}: InboxPaneProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const {
    bridge,
    accounts,
    accountErrors,
    engineStatus,
    status,
    lastMailSync,
    olderNotFetched,
    mailRows,
    snoozedRows,
    archivedRows,
    filteredMailRows,
    looseEnds,
    looseEndsLooking,
    looseEndsFailure,
    lookForLeft,
    noReplyNeeded,
    draftNotNeeded,
    composeDraft,
    followUps,
    openThreadKey,
    selectedMailKey,
    setSelectedMailKey,
    mailFilter,
    setMailFilter,
    accountFilter,
    setAccountFilter,
    searchQuery,
    setSearchQuery,
    searchOpen,
    setSearchOpen,
    remoteSearchRows,
    isSearchingRemote,
    searchAllMail,
    clearRemoteSearch,
    bulkFolded: inboxBulkFolded,
    toggleBulkFold: toggleInboxBulk,
    setVisibleBulkKeys,
    predrafts,
    parkedDrafts,
    scheduledSends,
    selectThread,
    refreshMail,
    archiveThread,
    unarchiveThread,
    archiveAllBulk,
    markThreadRead,
    markThreadUnread,
    toggleStarred,
    toggleHandled,
    snoozeThread,
    unsnoozeThread,
    setFollowUp,
    clearFollowUp,
    setSenderRule,
    setActiveReadingPane,
    startReply,
    openCompose,
    calendarEvents,
    hiddenCalendarIds,
    openEventInCalendar,
    openSettings,
    pushToast,
    preferences,
    isBootstrapping,
    userLabels,
    activeUserLabelKey,
    setActiveUserLabelKey,
    userLabelRows,
    loadingUserLabelKey,
    openLabelPicker,
  } = app;

  const v14Prefs = getV14Prefs(preferences);
  const smartAutoSort = smartAutoSortProp ?? v14Prefs.smartAutoSort ?? true;
  const promoAutoFold = promoAutoFoldProp ?? v14Prefs.promoAutoFold ?? true;
  const is24 = is24HourClock(preferences);

  const [now, setNow] = useState<Date>(() => new Date());
  const [searchFocused, setSearchFocused] = useState(false);
  const [activeLabelFilter, setActiveLabelFilter] = useState<BriefLabel | null>(null);
  // Reveal matches inside the fold without altering the normal inbox's saved preference.
  const [matchesFolded, setMatchesFolded] = useState(false);
  const revealMatches = Boolean(searchQuery.trim() || activeLabelFilter);
  const bulkFolded = revealMatches ? matchesFolded : inboxBulkFolded;
  const toggleBulkFold = revealMatches ? () => setMatchesFolded((folded) => !folded) : toggleInboxBulk;
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null);
  const [contextSubmenu, setContextSubmenu] = useState<'none' | 'snooze' | 'followup'>('none');
  const [streamingRows, setStreamingRows] = useState<InboxRow[] | null>(null);
  const [searchPartialErrors, setSearchPartialErrors] = useState<Record<string, string>>({});
  const [isStreamingSearch, setIsStreamingSearch] = useState(false);

  const scrollRef = useRef<HTMLDivElement | null>(null);
  const searchBoxWrapRef = useRef<HTMLDivElement | null>(null);
  const rowRefs = useRef<Map<string, HTMLDivElement>>(new Map());
  const contextMenuRef = useRef<HTMLDivElement | null>(null);
  const activeSearchIdRef = useRef<string | null>(null);

  // Minute tick so relative timestamps & "Last checked" stay accurate
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  // Reset label filter when switching main tabs
  useEffect(() => {
    setActiveLabelFilter(null);
  }, [mailFilter, smartAutoSort]);

  // Subscribe to v0.14 progressive `mail.searchBatch` push notifications
  useEffect(() => {
    const unsub = bridge.on('mail.searchBatch', (ev) => {
      if (!activeSearchIdRef.current || ev.searchId !== activeSearchIdRef.current) return;
      if (Array.isArray(ev.rows) && ev.rows.length > 0) {
        setStreamingRows((prev) => {
          const map = new Map<string, InboxRow>();
          for (const r of prev ?? []) map.set(r.id, r);
          for (const r of ev.rows) map.set(r.id, r);
          return Array.from(map.values());
        });
      }
      if (ev.done) {
        setIsStreamingSearch(false);
      }
    });
    return unsub;
  }, [bridge]);

  // Progressive remote search with cancellation + active tab scope (skipping Scheduled tab!)
  const runScopedRemoteSearch = useCallback(
    async (raw?: string) => {
      const target = (raw ?? searchQuery).trim();
      if (!target || mailFilter === 'scheduled') return;
      const scoped = buildScopedRemoteSearchQuery(target, mailFilter);
      const searchId = `search-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
      activeSearchIdRef.current = searchId;
      setStreamingRows([]);
      setSearchPartialErrors({});
      setIsStreamingSearch(true);
      try {
        const res = await bridge.mail.search(scoped, {
          limit: 40,
          progressive: true,
          searchId,
        });
        if (activeSearchIdRef.current !== searchId) return;
        setStreamingRows(res.rows);
        setSearchPartialErrors(res.partialErrors ?? {});
      } catch {
        // Fallback to AppContext searchAllMail
        if (activeSearchIdRef.current === searchId) {
          setStreamingRows(null);
          await searchAllMail(scoped);
        }
      } finally {
        if (activeSearchIdRef.current === searchId) {
          setIsStreamingSearch(false);
        }
      }
    },
    [searchQuery, mailFilter, bridge.mail, searchAllMail]
  );

  // Invalidate the previous batch before paint, including when the new query is too short to search remotely.
  useLayoutEffect(() => {
    activeSearchIdRef.current = null;
    setStreamingRows(null);
    setSearchPartialErrors({});
    setIsStreamingSearch(false);
    clearRemoteSearch();
  }, [searchQuery, mailFilter, clearRemoteSearch]);

  useLayoutEffect(() => {
    setMatchesFolded(false);
    if (scrollRef.current) scrollRef.current.scrollTop = 0;
  }, [searchQuery, mailFilter, accountFilter, activeUserLabelKey, activeLabelFilter]);

  // Debounced remote search (500ms when >= 3 chars and NOT on Scheduled tab)
  useEffect(() => {
    const trimmed = searchQuery.trim();
    if (trimmed.length < 3 || mailFilter === 'scheduled') return;
    const timer = setTimeout(() => {
      void runScopedRemoteSearch(trimmed);
    }, 500);
    return () => clearTimeout(timer);
  }, [searchQuery, mailFilter, runScopedRemoteSearch]);

  const focusSearchInput = useCallback(() => {
    setSearchOpen(true);
    requestAnimationFrame(() => {
      const input = searchBoxWrapRef.current?.querySelector('input');
      input?.focus();
    });
  }, [setSearchOpen]);

  useEffect(() => {
    if (searchFocusTrigger > 0) {
      focusSearchInput();
    }
  }, [searchFocusTrigger, focusSearchInput]);

  // Close context menu on outside click or Esc
  useEffect(() => {
    if (!contextMenu) return;
    setContextSubmenu('none');
    const onDown = (e: MouseEvent): void => {
      if (contextMenuRef.current && !contextMenuRef.current.contains(e.target as Node)) {
        setContextMenu(null);
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setContextMenu(null);
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey, true);
    };
  }, [contextMenu]);

  // Keep selected row scrolled smoothly into view on keyboard navigation
  useEffect(() => {
    if (!selectedMailKey) return;
    const el = rowRefs.current.get(selectedMailKey);
    if (el && typeof el.scrollIntoView === 'function') {
      el.scrollIntoView({ block: 'nearest' });
    }
  }, [selectedMailKey]);

  // Operator-aware local filtering (fixes `from:`, `has:attachment`, `after:`, `is:unread`, `label:`, `"phrase"`, `-negation`)
  const parsedQuery = useMemo(() => parseMailQuery(searchQuery), [searchQuery]);

  const labelNamesByID = useMemo(() => {
    const map: Record<string, string> = {};
    for (const l of userLabels) {
      map[l.key] = l.name;
      if (!map[l.id]) map[l.id] = l.name;
    }
    return map;
  }, [userLabels]);

  const activeUserLabel = useMemo(
    () =>
      activeUserLabelKey ? userLabels.find((l) => l.key === activeUserLabelKey) ?? null : null,
    [activeUserLabelKey, userLabels]
  );

  const userLabelBaseRows = useMemo<InboxRow[] | null>(() => {
    if (!activeUserLabelKey || !activeUserLabel) return null;
    const byId = new Map<string, InboxRow>();
    for (const r of userLabelRows[activeUserLabelKey] ?? []) {
      byId.set(r.id, r);
    }
    for (const r of [...mailRows, ...snoozedRows, ...archivedRows]) {
      if (
        r.account.id === activeUserLabel.accountId &&
        (r.thread.labelIds ?? []).includes(activeUserLabel.id)
      ) {
        byId.set(r.id, r);
      } else if (byId.has(r.id)) {
        byId.delete(r.id);
      }
    }
    let merged = Array.from(byId.values());
    if (accountFilter) {
      merged = merged.filter((r) => r.account.id === accountFilter);
    }
    merged.sort((a, b) => Date.parse(b.thread.lastDate) - Date.parse(a.thread.lastDate));
    return merged;
  }, [
    activeUserLabelKey,
    activeUserLabel,
    userLabelRows,
    mailRows,
    snoozedRows,
    archivedRows,
    accountFilter,
  ]);

  const tabBaseRows = useMemo(() => {
    let source: readonly InboxRow[];
    switch (mailFilter) {
      case 'snoozed':
        source = snoozedRows;
        break;
      case 'archived':
        source = archivedRows;
        break;
      case 'left':
        source = [...(looseEnds?.owed ?? []), ...(looseEnds?.silent ?? [])];
        break;
      case 'needsYou':
        source = mailRows.filter(
          (r) =>
            !(r.thread.isBulk && !r.thread.isStarred) &&
            !isPromoAutoFoldedRow(r, promoAutoFold) &&
            !r.thread.isReplied &&
            !r.isHandled &&
            getFreshBrief(r)?.kind === 'needsYou'
        );
        break;
      case 'unread':
        source = mailRows.filter((r) => r.thread.isUnread);
        break;
      case 'important':
        source = mailRows.filter(
          (r) => r.thread.isImportant || getRowImportance(r) === 'high'
        );
        break;
      case 'starred':
        source = mailRows.filter((r) => r.thread.isStarred);
        break;
      case 'sent':
        source = mailRows.filter(
          (r) => r.thread.isReplied || r.thread.messages.some((m) => m.isFromMe)
        );
        break;
      case 'all':
      default:
        source = mailRows;
        break;
    }
    if (accountFilter) {
      return source.filter((r) => r.account.id === accountFilter);
    }
    return [...source];
  }, [mailFilter, snoozedRows, archivedRows, mailRows, looseEnds, accountFilter, promoAutoFold]);

  const operatorAwareRows = useMemo(() => {
    const trimmed = searchQuery.trim();
    if (userLabelBaseRows !== null) {
      if (!trimmed) return userLabelBaseRows;
      if (parsedQuery.hasOperators && !isMailQueryEmpty(parsedQuery)) {
        return userLabelBaseRows.filter((r) =>
          matchesMailQuery(r, parsedQuery, { inInbox: null, now, labelNamesByID })
        );
      }
      const lower = trimmed.toLowerCase();
      return userLabelBaseRows.filter((r) => {
        const hay = `${r.thread.subject} ${r.brief?.ask ?? ''} ${r.thread.messages
          .map((m) => `${m.from.displayName} ${m.from.email} ${m.snippet}`)
          .join(' ')}`.toLowerCase();
        return lower.split(/\s+/).every((term) => hay.includes(term));
      });
    }
    if (!trimmed) {
      return mailFilter === 'needsYou' ? tabBaseRows : filteredMailRows;
    }
    if (parsedQuery.hasOperators && !isMailQueryEmpty(parsedQuery)) {
      const inInbox = mailFilter === 'left' ? null : mailFilter !== 'archived' && mailFilter !== 'sent';
      return tabBaseRows.filter((r) =>
        matchesMailQuery(r, parsedQuery, { inInbox, now, labelNamesByID })
      );
    }
    return filteredMailRows;
  }, [
    searchQuery,
    userLabelBaseRows,
    mailFilter,
    tabBaseRows,
    filteredMailRows,
    parsedQuery,
    now,
    labelNamesByID,
  ]);

  // Count categories before applying the selection, so changing it remains possible.
  const availableSmartLabels = useMemo(() => {
    if (!smartAutoSort || mailFilter === 'scheduled') return [];
    const counts = new Map<BriefLabel, number>();
    for (const r of operatorAwareRows) {
      const meta = getSmartLabelMeta(r);
      if (meta) {
        counts.set(meta.id, (counts.get(meta.id) ?? 0) + 1);
      }
    }
    return (Object.keys(SMART_LABEL_CATALOG) as BriefLabel[])
      .filter((id) => (counts.get(id) ?? 0) > 0)
      .map((id) => ({
        ...SMART_LABEL_CATALOG[id],
        count: counts.get(id) ?? 0,
      }));
  }, [smartAutoSort, mailFilter, operatorAwareRows]);

  const displayRows = useMemo(() => {
    if (!activeLabelFilter) return operatorAwareRows;
    return operatorAwareRows.filter((r) => getSmartLabelMeta(r)?.id === activeLabelFilter);
  }, [operatorAwareRows, activeLabelFilter]);

  // A batch may include mail from another account, category or user label.
  const effectiveRemoteRows = useMemo(() => {
    const remote = streamingRows ?? remoteSearchRows;
    if (!remote) return null;
    return remote.filter((r) =>
      (!accountFilter || r.account.id === accountFilter) &&
      (!activeLabelFilter || getSmartLabelMeta(r)?.id === activeLabelFilter) &&
      (!activeUserLabel || (r.account.id === activeUserLabel.accountId && r.thread.labelIds?.includes(activeUserLabel.id)))
    );
  }, [streamingRows, remoteSearchRows, accountFilter, activeLabelFilter, activeUserLabel]);
  const effectiveSearchingRemote = isStreamingSearch || isSearchingRemote;

  const isArchivedRow = useCallback(
    (row: InboxRow): boolean =>
      !mailRows.some((r) => r.id === row.id) && archivedRows.some((r) => r.id === row.id),
    [mailRows, archivedRows]
  );

  const orderedRows = useMemo(
    () =>
      getOrderedInboxRows({
        filter: mailFilter,
        filteredRows: displayRows,
        flat: Boolean(activeUserLabel),
        remoteRows: effectiveRemoteRows,
        searchQuery,
        bulkFolded,
        followUps,
        smartAutoSort,
        promoAutoFold,
      }),
    [
      mailFilter,
      displayRows,
      activeUserLabel,
      effectiveRemoteRows,
      searchQuery,
      bulkFolded,
      followUps,
      smartAutoSort,
      promoAutoFold,
    ]
  );

  // Standalone keyboard navigation (`J`/`K`/`Enter`/`E`/`R`/`S`/`U`/`H`/`/`/`Esc`)
  useEffect(() => {
    if (!enableKeyboardNav) return;
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.defaultPrevented || isImeComposing(event)) return;
      if (event.ctrlKey || event.metaKey || event.altKey) return;

      const typing = isTypingTarget(event.target);
      if (event.key === 'Escape') {
        if (contextMenu) {
          event.preventDefault();
          setContextMenu(null);
          return;
        }
        if (searchOpen && !searchQuery.trim()) {
          event.preventDefault();
          setSearchOpen(false);
          return;
        }
        return;
      }
      if (typing) return;

      const lower = event.key.toLowerCase();
      if (event.key === '/' && !event.shiftKey) {
        event.preventDefault();
        focusSearchInput();
        return;
      }

      if (lower === 'j' || event.key === 'ArrowDown' || lower === 'k' || event.key === 'ArrowUp') {
        if (orderedRows.length === 0) return;
        event.preventDefault();
        const delta = lower === 'j' || event.key === 'ArrowDown' ? 1 : -1;
        const currentKey = selectedMailKey ?? openThreadKey;
        const idx = currentKey ? orderedRows.findIndex((r) => r.id === currentKey) : -1;
        const nextIdx =
          idx === -1
            ? delta > 0
              ? 0
              : orderedRows.length - 1
            : Math.min(orderedRows.length - 1, Math.max(0, idx + delta));
        const nextRow = orderedRows[nextIdx];
        if (nextRow) setSelectedMailKey(nextRow.id);
        return;
      }

      if (event.key === 'Enter') {
        const targetEl = event.target as HTMLElement | null;
        if (
          typeof targetEl?.closest === 'function' &&
          targetEl.closest(
            'button, a, [role="button"], [role="tab"], [role="radio"], [role="menuitem"], [role="option"], [role="switch"]'
          )
        ) {
          return;
        }
        const targetKey = orderedRows.find((r) => r.id === selectedMailKey)?.id ?? orderedRows[0]?.id;
        if (targetKey) {
          event.preventDefault();
          void selectThread(targetKey);
        }
        return;
      }

      const targetKey = selectedMailKey ?? openThreadKey;
      if (!targetKey) return;
      const targetRow = orderedRows.find((r) => r.id === targetKey);
      if (!targetRow) return;

      if (lower === 'e') {
        event.preventDefault();
        if (mailFilter === 'left' && !mailRows.some((r) => r.id === targetKey)) return;
        if (targetRow && isArchivedRow(targetRow)) void unarchiveThread(targetKey);
        else void archiveThread(targetKey);
      } else if (lower === 'r') {
        event.preventDefault();
        void selectThread(targetKey).then(() => startReply(targetKey));
      } else if (lower === 's') {
        event.preventDefault();
        void toggleStarred(targetKey);
      } else if (lower === 'u') {
        event.preventDefault();
        if (targetRow?.thread.isUnread) void markThreadRead(targetKey);
        else void markThreadUnread(targetKey);
      } else if (lower === 'h') {
        event.preventDefault();
        void toggleHandled(targetKey);
      } else if (lower === 'l') {
        event.preventDefault();
        openLabelPicker(targetKey, rowRefs.current.get(targetKey)?.getBoundingClientRect() ?? null);
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    enableKeyboardNav,
    contextMenu,
    searchOpen,
    searchQuery,
    setSearchOpen,
    focusSearchInput,
    orderedRows,
    selectedMailKey,
    openThreadKey,
    setSelectedMailKey,
    selectThread,
    isArchivedRow,
    mailFilter,
    mailRows,
    archiveThread,
    unarchiveThread,
    startReply,
    toggleStarred,
    markThreadRead,
    markThreadUnread,
    toggleHandled,
    openLabelPicker,
  ]);

  const dateStrings = useMemo(() => formatInboxDateHeader(now), [now]);
  const headerDateText =
    width >= 390 ? dateStrings.long : width >= 300 ? dateStrings.medium : dateStrings.short;

  const refreshTooltip = `${formatCheckedTooltip(lastMailSync, now, is24)}, Ctrl+R`;
  const showSearchField = searchOpen || searchQuery.length > 0;
  const showAccountDotOnRows = accounts.length > 1 && !accountFilter;

  const accountOptions = useMemo<MenuOption[]>(() => {
    const all: MenuOption = { value: '__all__', label: 'All accounts' };
    return [
      all,
      ...accounts.map((acc) => ({
        value: acc.id,
        label: acc.label,
        dot: accountDot(ink, acc.colorIndex),
      })),
    ];
  }, [accounts, ink]);

  const activeAccountObj = accountFilter
    ? accounts.find((a) => a.id === accountFilter) ?? null
    : null;

  // Publish one ordering for the preview, keyboard navigation and row actions. A parent
  // rebuilding this list from filteredMailRows alone would miss local filters and live batches.
  const scope = searchQuery.trim()
    ? 'Search results'
    : activeLabelFilter
      ? SMART_LABEL_CATALOG[activeLabelFilter].displayName
      : activeUserLabel?.name ??
        (mailFilter !== 'all' ? FILTER_TABS.find((tab) => tab.id === mailFilter)?.title : activeAccountObj?.label) ?? null;
  useLayoutEffect(() => {
    onVisibleInboxChange?.({ rows: orderedRows, scope, searching: effectiveSearchingRemote });
  }, [onVisibleInboxChange, orderedRows, scope, effectiveSearchingRemote]);

  // Next upcoming calendar event today (shown compactly when TodayStrip is hidden)
  const nextTodayEvent = useMemo(() => {
    if (todayStripShown) return null;
    const hidden = new Set(hiddenCalendarIds);
    const nowMs = now.getTime();
    const endOfToday = new Date(now.getFullYear(), now.getMonth(), now.getDate(), 23, 59, 59, 999).getTime();
    return (
      calendarEvents
        .filter((ev) => {
          if (hidden.has(ev.calendarId) || ev.isAllDay || ev.myResponse === 'declined') return false;
          const s = Date.parse(ev.start);
          const e = Date.parse(ev.end);
          return Number.isFinite(s) && Number.isFinite(e) && e > nowMs && s <= endOfToday;
        })
        .sort((a, b) => Date.parse(a.start) - Date.parse(b.start))[0] ?? null
    );
  }, [todayStripShown, hiddenCalendarIds, calendarEvents, now]);

  const scheduledByThread = useMemo(() => {
    const map = new Map<string, ScheduledSend>();
    for (const s of scheduledSends) {
      if (s.threadKey) map.set(s.threadKey, s);
    }
    return map;
  }, [scheduledSends]);

  const groups = useMemo(
    () => groupInboxRows(displayRows, followUps, { smartAutoSort, promoAutoFold }),
    [displayRows, followUps, smartAutoSort, promoAutoFold]
  );

  const promoFoldedCount = useMemo(
    () => groups.everythingElse.filter((r) => isPromoAutoFoldedRow(r, promoAutoFold)).length,
    [groups.everythingElse, promoAutoFold]
  );

  const showsLeft = mailFilter === 'left' && !activeUserLabel;
  const leftOwedKeys = useMemo(() => new Set((looseEnds?.owed ?? []).map((r) => r.id)), [looseEnds]);
  const { owed: leftOwed, silent: leftSilent } = groupLeftRows(showsLeft ? displayRows : [], leftOwedKeys);

  // Unsent writing: here first, then the mailboxes'. A reply left on an email already listed is marked on its row instead.
  const leftDrafts = useMemo<LeftDraft[]>(() => {
    if (!showsLeft || activeLabelFilter) return [];
    const mine = (id: string): boolean => !accountFilter || id === accountFilter;
    const listed = new Set([...(looseEnds?.owed ?? []), ...(looseEnds?.silent ?? [])].map((r) => r.id));
    const out: LeftDraft[] = [];
    const written =
      composeDraft.to.trim() || composeDraft.subject.trim() || composeDraft.body.trim() || composeDraft.files.length > 0;
    if (written && mine(composeDraft.accountId)) {
      const to = composeDraft.to.trim();
      out.push({
        kind: 'newEmail',
        id: 'new-email',
        name: to ? `To ${to}` : 'New email',
        subject: composeDraft.subject.trim() || 'No subject',
      });
    }
    for (const key of Object.keys(parkedDrafts)) {
      if (listed.has(key) || scheduledByThread.has(key)) continue;
      const row = [...mailRows, ...snoozedRows, ...archivedRows].find((r) => r.id === key);
      if (!row || !mine(row.account.id)) continue;
      out.push({
        kind: 'reply',
        id: `reply-${key}`,
        name: `To ${rowPrimaryAddress(row).displayName}`,
        subject: row.thread.subject || 'No subject',
        row,
      });
    }
    for (const draft of looseEnds?.drafts ?? []) {
      if (!mine(draft.accountId)) continue;
      out.push({
        kind: 'mailbox',
        id: draft.id,
        name: draft.to.length > 0 ? `To ${draft.to.join(', ')}` : 'To no one yet',
        subject: draft.subject || 'No subject',
        draft,
        account: accounts.find((a) => a.id === draft.accountId) ?? null,
      });
    }
    const words = searchQuery.trim().toLowerCase().split(/\s+/).filter(Boolean);
    return out.filter((d) => words.every((w) => `${d.name} ${d.subject}`.toLowerCase().includes(w)));
  }, [
    showsLeft,
    activeLabelFilter,
    accountFilter,
    looseEnds,
    composeDraft,
    parkedDrafts,
    scheduledByThread,
    mailRows,
    snoozedRows,
    archivedRows,
    accounts,
    searchQuery,
  ]);

  const leftHead = buildLeftHead({
    check: looseEnds,
    failure: looseEndsFailure,
    looking: looseEndsLooking,
    accounts,
    accountFilter,
    owed: leftOwed.length,
    silent: leftSilent.length,
    drafts: leftDrafts.length,
  });

  const openLeftDraft = useCallback(
    (draft: LeftDraft) => {
      if (draft.kind === 'newEmail') openCompose();
      else if (draft.kind === 'reply') {
        const key = draft.row.id;
        void selectThread(key).then(() => startReply(key));
      } else if (draft.draft.webUrl) void openExternalUrlSafely(draft.draft.webUrl);
    },
    [openCompose, selectThread, startReply]
  );

  const filterTabs = useMemo<readonly TabItem[]>(
    () =>
      FILTER_TABS.map((tab) =>
        tab.id === 'left'
          ? { ...tab, busy: mailFilter === 'left' && looseEndsLooking && Boolean(looseEnds?.lookedAt) }
          : tab
      ),
    [mailFilter, looseEndsLooking, looseEnds?.lookedAt]
  );

  const remoteExtraRows = useMemo(() => {
    if (!searchQuery.trim() || !effectiveRemoteRows) return [];
    const localIds = new Set(displayRows.map((r) => r.id));
    return effectiveRemoteRows.filter((r) => !localIds.has(r.id));
  }, [searchQuery, effectiveRemoteRows, displayRows]);

  const searchPlaceholder =
    mailFilter === 'all' || mailFilter === 'unread'
      ? 'Search inbox'
      : mailFilter === 'left'
        ? "Search what's left"
        : `Search ${mailFilter === 'needsYou' ? 'needs you' : mailFilter}`;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const accountBanners = useMemo(
    () =>
      buildAccountStatusBanners({
        accountErrors,
        accounts,
        isBootstrapping,
        statusMode: status.mode,
      }),
    [accountErrors, accounts, isBootstrapping, status.mode]
  );
  const partialSearchErrorEntries = Object.entries(searchPartialErrors);
  const engineWarnInfo = useMemo(() => {
    if (engineStatus.state === 'signedOut') {
      return {
        text: 'AI writer is signed out. Plain mail works as usual.',
        actionTitle: engineStatus.fix ? 'Copy sign-in' : 'Fix AI',
        onAction: () => {
          if (engineStatus.fix && navigator.clipboard?.writeText) {
            void navigator.clipboard.writeText(engineStatus.fix);
            pushToast({ text: `Copied "${engineStatus.fix}"`, tone: 'done' });
          } else {
            openSettings('ai');
          }
        },
      };
    }
    if (engineStatus.state === 'missing') {
      return {
        text: 'No AI provider connected yet. Plain mail works as usual.',
        actionTitle: 'Fix AI',
        onAction: () => openSettings('ai'),
      };
    }
    if (engineStatus.state === 'failing') {
      return {
        text: engineStatus.message || 'AI briefs are unavailable right now.',
        actionTitle: 'Fix AI',
        onAction: () => openSettings('ai'),
      };
    }
    return null;
  }, [engineStatus, openSettings, pushToast]);

  const emptyWords = useMemo(() => {
    if (isBootstrapping) return 'Getting your mail';
    if (searchQuery.trim()) return `Nothing here matches “${searchQuery.trim()}”.`;
    if (activeUserLabel) {
      return `No emails labelled “${activeUserLabel.name}”.`;
    }
    if (activeLabelFilter) {
      return `No ${SMART_LABEL_CATALOG[activeLabelFilter].displayName.toLowerCase()} emails here.`;
    }
    switch (mailFilter) {
      case 'all':
        return accounts.length === 0 ? 'No mail account yet.' : 'All clear.';
      case 'left':
        return 'Nothing left.';
      case 'needsYou':
        return 'Nobody is waiting on you.';
      case 'unread':
        return 'Nothing unread.';
      case 'important':
        return 'Nothing marked important.';
      case 'starred':
        return 'Nothing starred.';
      case 'snoozed':
        return 'Nothing snoozed.';
      case 'scheduled':
        return 'Nothing scheduled.';
      case 'sent':
        return 'Nothing sent recently.';
      case 'archived':
        return 'Nothing archived.';
    }
  }, [isBootstrapping, searchQuery, activeUserLabel, activeLabelFilter, mailFilter, accounts.length]);

  const handleOpenRow = useCallback(
    (row: InboxRow) => {
      setSelectedMailKey(row.id);
      void selectThread(row.id);
    },
    [setSelectedMailKey, selectThread]
  );

  // The command palette uses the same group as the Archive all button. A flat label
  // or non-inbox tab has no such group, so it publishes an empty set.
  useLayoutEffect(() => {
    const bulk = mailFilter === 'all' && !activeUserLabel ? groups.everythingElse : [];
    setVisibleBulkKeys(new Set(bulk.map((row) => row.id)));
    return () => setVisibleBulkKeys(null);
  }, [mailFilter, activeUserLabel, groups.everythingElse, setVisibleBulkKeys]);

  const lastCheckedFooter = useMemo(
    () => formatLastCheckedFooter(lastMailSync, now, is24),
    [lastMailSync, now, is24]
  );
  const sortingCount = useMemo(
    () => groups.notSortedYet.filter((r) => !r.thread.isReplied).length,
    [groups.notSortedYet]
  );

  // One callback that never changes for every row and everything a row does, so a row is drawn again only when it says something new.
  const actOnRow = useStableCallback((row: InboxRow, action: InboxRowAction): void => {
    switch (action.do) {
      case 'mount':
        if (action.element) rowRefs.current.set(row.id, action.element);
        else rowRefs.current.delete(row.id);
        return;
      case 'open':
        return handleOpenRow(row);
      case 'archive':
        return void (isArchivedRow(row) ? unarchiveThread(row.id) : archiveThread(row.id));
      case 'star':
        return void toggleStarred(row.id);
      case 'handled':
        return void toggleHandled(row.id);
      case 'wake':
        return void unsnoozeThread(row.id);
      case 'nudge':
        return void selectThread(row.id).then(() => startReply(row.id));
      case 'doneWaiting':
        return void clearFollowUp(row.id);
      case 'noReplyNeeded':
        return void noReplyNeeded(row.id);
      case 'alwaysShowSender':
        return void setSenderRule(rowPrimaryAddress(row).email, 'show');
      case 'menu':
        return setContextMenu({
          x: Math.max(8, Math.min(action.x, window.innerWidth - 246)),
          y: Math.max(8, Math.min(action.y, window.innerHeight - 400)),
          row,
        });
    }
  });

  const renderRow = (row: InboxRow, section: InboxRowSection): React.ReactElement => {
    const isOpen = openThreadKey === row.id;
    const isSelected = selectedMailKey === row.id;
    const hasDraft = Boolean(parkedDrafts[row.id] || predrafts[row.id]);
    const scheduled = scheduledByThread.get(row.id) ?? null;
    const followUp = row.followUp ?? followUps[row.id] ?? null;
    const archivedRow = isArchivedRow(row);
    // Found in Sent, or past the newest the inbox holds: not a row the list can archive.
    const foundOnly = mailFilter === 'left' && !archivedRow && !mailRows.some((r) => r.id === row.id);
    const promoFolded = section === 'bulk' && isPromoAutoFoldedRow(row, promoAutoFold);
    const rowUserLabels = resolveLabelsForRow(row, userLabels);

    return (
      <InboxListRow
        key={row.id}
        act={actOnRow}
        row={row}
        section={section}
        filter={mailFilter}
        isArchivedRow={archivedRow}
        canArchive={!foundOnly && !(mailFilter === 'left' && archivedRow)}
        isOpen={isOpen}
        isSelected={isSelected}
        showAccountDot={showAccountDotOnRows}
        showSecondLine={preferences.secondLine}
        smartAutoSort={smartAutoSort}
        isPromoAutoFolded={promoFolded}
        userLabels={rowUserLabels}
        hasDraft={hasDraft}
        scheduled={scheduled}
        followUp={followUp}
        now={now}
        is24Hour={is24}
      />
    );
  };

  const marginLeft = EDGE.text - EDGE.box; // 22px
  const hasGmailAccount = accounts.some((a) => a.kind === 'gmail');
  const hasOutlookAccount = accounts.some((a) => a.kind === 'outlook');

  return (
    <FloodPane
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        height: '100%',
        minWidth: 0,
        overflow: 'hidden',
        ...style,
      }}
    >
      {/* Sticky Inbox Header */}
      <div
        style={{
          flexShrink: 0,
          paddingTop: SPACE.l,
          paddingBottom: SPACE.s,
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.m,
        }}
      >
        {/* Date Header + Search / New Email / Refresh */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.xs,
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
          }}
        >
          <h1
            className="woozy-type-title"
            style={{
              margin: 0,
              flex: 1,
              minWidth: 0,
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {headerDateText}
          </h1>

          <IconButton
            icon="magnifyingglass"
            label="Search inbox"
            help="Search inbox, /"
            on={showSearchField}
            onClick={() => {
              if (showSearchField && !searchQuery.trim()) {
                setSearchOpen(false);
              } else {
                focusSearchInput();
              }
            }}
          />
          <IconButton
            icon="square.and.pencil"
            label="New email"
            help="New email, Ctrl+N or C"
            glyph={accentGlyph(ink)}
            onClick={() => openCompose()}
          />
          <IconButton
            icon="arrow.clockwise"
            label="Refresh mail"
            help={refreshTooltip}
            busy={status.syncing}
            onClick={() => void refreshMail()}
          />
        </div>

        {/* Next event strip when TodayStrip isn't open */}
        {nextTodayEvent && (
          <div
            style={{
              paddingLeft: EDGE.text,
              paddingRight: EDGE.box + SPACE.xs,
              marginTop: -SPACE.xs,
            }}
          >
            <button
              type="button"
              onClick={() => openEventInCalendar(nextTodayEvent.id)}
              className="woozy-focusable"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.xs,
                maxWidth: '100%',
                padding: '2px 0',
                border: 'none',
                background: 'none',
                cursor: 'pointer',
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
                textAlign: 'left',
              }}
            >
              <MailIcon icon="calendar" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
              <span
                style={{
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                Next:{' '}
                <strong style={{ fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                  {nextTodayEvent.title}
                </strong>{' '}
                · {formatTimeOfDay(new Date(nextTodayEvent.start), is24)}
              </span>
            </button>
          </div>
        )}

        {/* TabRow Filter Bar + Trailing Account Filter MenuWord */}
        <div
          style={{
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
            marginTop: -SPACE.xs,
            marginBottom: -SPACE.xs,
          }}
        >
          <TabRow
            label="Mail filters"
            items={filterTabs}
            value={mailFilter}
            onChange={(id) => setMailFilter(id as MailFilter)}
            spacing={SPACE.xs}
            trailing={
              accounts.length > 1 ? (
                <MenuWord
                  label="Account filter"
                  value={accountFilter ?? '__all__'}
                  title={activeAccountObj ? activeAccountObj.label : 'All accounts'}
                  dot={activeAccountObj ? accountDot(ink, activeAccountObj.colorIndex) : undefined}
                  options={accountOptions}
                  align="end"
                  className="woozy-role-label"
                  onChange={(val) => setAccountFilter(val === '__all__' ? null : val)}
                />
              ) : undefined
            }
          />
        </div>

        {/* Inline Search BoxField (shown ONLY while active or non-empty) */}
        {showSearchField && (
          <div
            ref={searchBoxWrapRef}
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs,
              paddingLeft: EDGE.box,
              paddingRight: EDGE.box,
            }}
          >
            <BoxField
              label={searchPlaceholder}
              value={searchQuery}
              onChange={(val) => setSearchQuery(val)}
              placeholder={searchPlaceholder}
              typeStyle="note"
              autoFocus={searchOpen}
              onFocus={() => setSearchFocused(true)}
              onBlur={() => {
                setSearchFocused(false);
                if (!searchQuery.trim()) setSearchOpen(false);
              }}
              onKeyDown={(e) => {
                if (isImeComposing(e.nativeEvent)) return;
                if (e.key === 'ArrowDown' && searchQuery.trim() && orderedRows[0]) {
                  e.preventDefault();
                  setSelectedMailKey(orderedRows[0].id);
                  e.currentTarget.blur();
                } else if (e.key === 'Enter') {
                  e.preventDefault();
                  void runScopedRemoteSearch();
                } else if (e.key === 'Escape') {
                  e.preventDefault();
                  if (searchQuery) {
                    setSearchQuery('');
                    clearRemoteSearch();
                    setStreamingRows(null);
                  } else {
                    setSearchOpen(false);
                  }
                }
              }}
              leading={
                <MailIcon
                  icon="magnifyingglass"
                  size={ICON_SIZE.control}
                  color={rgbaToCss(ink.secondary)}
                />
              }
              trailing={
                searchQuery.length > 0 ? (
                  <IconButton
                    icon="xmark"
                    label="Clear search"
                    help="Clear search, Esc"
                    onClick={() => {
                      setSearchQuery('');
                      clearRemoteSearch();
                      setStreamingRows(null);
                    }}
                  />
                ) : undefined
              }
            />
            {searchFocused && (
              <div
                style={{
                  paddingLeft: marginLeft,
                  paddingRight: SPACE.xs,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                }}
              >
                {searchQuery.trim() && orderedRows.length > 0 ? '↓ Select first result' : 'Try from: or has:attachment'}
              </div>
            )}
          </div>
        )}

        {/* Status / Offline / Account Error / AI Health Banners */}
        <div
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs,
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box,
          }}
        >
          <AIHealthAlertBanner alert={aiHealthAlert} variant="compact" />
          {status.isOffline && (
            <Banner tone="amber" text="Offline. Showing saved mail." inMargin />
          )}
          {accountBanners.map((item) => (
            <div
              key={item.key}
              data-testid={
                item.key === 'accounts'
                  ? 'no-account-banner'
                  : `account-error-banner-${item.key}`
              }
              data-tone={item.tone}
            >
              <Banner
                tone={item.tone}
                text={item.text}
                actionTitle={item.actionTitle}
                onAction={() => openSettings('accounts')}
                inMargin
              />
            </div>
          ))}
          {engineWarnInfo && (
            <Banner
              tone="amber"
              text={engineWarnInfo.text}
              actionTitle={engineWarnInfo.actionTitle}
              onAction={engineWarnInfo.onAction}
              inMargin
            />
          )}
        </div>
      </div>

      {/* Only the date, scope and search field stay pinned. Labels and their editors scroll with the mail. */}
      <div ref={scrollRef} style={{ flex: 1, minHeight: 0, overflowY: 'auto', paddingBottom: SPACE.xl }}>
        {mailFilter !== 'scheduled' && (
          <MailLabelsSection
            style={{ marginBottom: SPACE.s }}
            categoryFilter={smartAutoSort && (availableSmartLabels.length > 0 || activeLabelFilter) ? (
              <MenuWord
                label="Filter by category"
                align="end"
                colour={activeLabelFilter ? ink.accentText : ink.secondary}
                value={activeLabelFilter ?? 'all'}
                title={activeLabelFilter ? SMART_LABEL_CATALOG[activeLabelFilter].displayName : 'All categories'}
                options={[
                  { value: 'all', label: 'All categories' },
                  ...availableSmartLabels.map((category) => ({
                    value: category.id, label: category.displayName, tail: `  (${category.count})`,
                  })),
                ]}
                onChange={(value) => setActiveLabelFilter(value === 'all' ? null : value as BriefLabel)}
              />
            ) : undefined}
          />
        )}
        <div
          role="list"
          aria-label="Mail threads"
          style={{ paddingInline: EDGE.box, display: 'flex', flexDirection: 'column', gap: SPACE.hair }}
        >
          {/* Progressive All-Mail Search Banner */}
          {searchQuery.trim().length > 0 && mailFilter !== 'scheduled' &&
            (partialSearchErrorEntries.length > 0 || effectiveSearchingRemote || effectiveRemoteRows === null || remoteExtraRows.length > 0) && (
            <div
              data-testid="progressive-search-banner"
              style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs, marginBottom: SPACE.xs }}
            >
              {partialSearchErrorEntries.length > 0 && (
                <div style={{ paddingLeft: marginLeft, paddingRight: SPACE.s }}>
                  <Banner
                    tone="amber"
                    text={`Couldn't search ${partialSearchErrorEntries.map(([k]) => k).join(', ')}.`}
                    inMargin
                  />
                </div>
              )}
              {effectiveSearchingRemote ? (
                <div style={{ paddingLeft: marginLeft, paddingTop: SPACE.xs }}>
                  <EmptyState title="Looking through all mail" busy />
                </div>
              ) : null}
              {!effectiveSearchingRemote && effectiveRemoteRows === null ? (
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    paddingLeft: marginLeft,
                    paddingRight: SPACE.m,
                    paddingTop: SPACE.xs,
                  }}
                >
                  <TextButton
                    title={`Search all mail for “${searchQuery.trim()}”`}
                    tone="accent"
                    cuts
                    help="Look through all mail, not just the inbox, Enter"
                    onClick={() => void runScopedRemoteSearch()}
                  />
                  <div style={{ flex: 1 }} />
                  <KeyCap text="Enter" />
                </div>
              ) : remoteExtraRows.length > 0 ? (
                <>
                  <SectionHeader
                    title="From all mail"
                    count={remoteExtraRows.length}
                    style={{ paddingLeft: marginLeft, paddingTop: SPACE.m }}
                  />
                  {remoteExtraRows.map((row) => renderRow(row, 'flat'))}
                </>
              ) : null}
            </div>
          )}

          {/* Active User Label Filter Banner */}
          {activeUserLabel && (
            <div
              data-testid="active-user-label-banner"
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.s,
                padding: `${SPACE.xs + 2}px ${SPACE.s}px ${SPACE.xs + 2}px ${marginLeft}px`,
                marginBottom: SPACE.xs,
                borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
              }}
            >
              <Dot color={resolveLabelSwatchColor(activeUserLabel.colorHex, ink)} size={7} />
              <span
                style={{
                  flex: 1,
                  minWidth: 0,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 12,
                  fontWeight: 600,
                  color: rgbaToCss(ink.primary),
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                Label: {activeUserLabel.name}
              </span>
              {loadingUserLabelKey === activeUserLabel.key && <ProgressDot decorative />}
              <IconButton
                icon="xmark"
                label="Clear label filter"
                help="Clear label filter"
                size="compact"
                data-testid="clear-user-label-filter"
                onClick={() => setActiveUserLabelKey(null)}
              />
            </div>
          )}

          {/* Scheduled Filter View */}
          {mailFilter === 'scheduled' ? (
            <div style={{ paddingTop: SPACE.s }}>
              <ScheduledListView
                now={now}
                onOpenThread={(key) => void selectThread(key)}
              />
            </div>
          ) : displayRows.length === 0 && remoteExtraRows.length === 0 && effectiveSearchingRemote ? null
            : showsLeft && !(searchQuery.trim() && displayRows.length === 0 && leftDrafts.length === 0) && !activeLabelFilter ? (
            <>
              {!searchQuery.trim() && (
                <LeftHeadView head={leftHead} onTryAgain={() => void lookForLeft(true)} />
              )}
              {leftOwed.length > 0 && (
                <>
                  <SectionHeader
                    title="Waiting on you"
                    count={leftOwed.length}
                    style={{ paddingLeft: marginLeft, paddingTop: SPACE.m }}
                  />
                  {leftOwed.map((row) => renderRow(row, 'owed'))}
                </>
              )}
              {leftSilent.length > 0 && (
                <>
                  <SectionHeader
                    title="Haven't replied"
                    count={leftSilent.length}
                    style={{ paddingLeft: marginLeft, paddingTop: SPACE.m }}
                  />
                  {leftSilent.map((row) => renderRow(row, 'noReply'))}
                </>
              )}
              <LeftDraftList
                drafts={leftDrafts}
                now={now}
                is24Hour={is24}
                onOpen={openLeftDraft}
                onNotNeeded={(id) => void draftNotNeeded(id)}
              />
            </>
          ) : displayRows.length === 0 && remoteExtraRows.length === 0 ? (
            <div style={{ paddingLeft: marginLeft, paddingRight: SPACE.m, paddingTop: SPACE.l }}>
              <EmptyState
                title={emptyWords}
                busy={
                  isBootstrapping ||
                  (activeUserLabelKey !== null && loadingUserLabelKey === activeUserLabelKey)
                }
                actionTitle={
                  accounts.length === 0 && mailFilter === 'all' && !searchQuery.trim()
                    ? 'Add a mail account'
                    : activeUserLabel
                      ? 'Clear label filter'
                      : activeLabelFilter
                        ? 'Show all categories'
                        : undefined
                }
                onAction={
                  accounts.length === 0 && mailFilter === 'all' && !searchQuery.trim()
                    ? () => openSettings('accounts')
                    : activeUserLabel
                      ? () => setActiveUserLabelKey(null)
                      : activeLabelFilter
                        ? () => setActiveLabelFilter(null)
                        : undefined
                }
              />
            </div>
          ) : activeUserLabel ? (
            <>
              {displayRows.map((row) => renderRow(row, 'flat'))}
            </>
          ) : mailFilter === 'all' ? (
            <>
              {/* Section 0: No reply yet (active follow-ups lead the inbox) */}
              {groups.noReply.length > 0 && (
                <>
                  <SectionHeader
                    title="No reply yet"
                    count={groups.noReply.length}
                    style={{ paddingLeft: marginLeft, paddingTop: SPACE.m }}
                  />
                  {groups.noReply.map((row) => renderRow(row, 'noReply'))}
                </>
              )}

              {/* Section 1: Needs you (high-importance floated first when Smart Auto-Sort is enabled) */}
              {groups.needsYou.length > 0 && (
                <>
                  <SectionHeader
                    title="Needs you"
                    count={groups.needsYou.length}
                    style={{ paddingLeft: marginLeft, paddingTop: SPACE.m }}
                  />
                  {groups.needsYou.map((row) => renderRow(row, 'needsYou'))}
                </>
              )}

              {/* Section 2: Waiting (replied threads awaiting answer) */}
              {groups.waiting.length > 0 && (
                <>
                  <SectionHeader
                    title="Waiting"
                    count={groups.waiting.length}
                    style={{ paddingLeft: marginLeft }}
                  />
                  {groups.waiting.map((row) => renderRow(row, 'waiting'))}
                </>
              )}

              {/* Section 3: Just for reading */}
              {groups.reading.length > 0 && (
                <>
                  <SectionHeader
                    title="Just for reading"
                    count={groups.reading.length}
                    style={{ paddingLeft: marginLeft }}
                  />
                  {groups.reading.map((row) => renderRow(row, 'reading'))}
                </>
              )}

              {/* Section 4: Not sorted yet (unbriefed / stale brief — never inflates Needs you!) */}
              {groups.notSortedYet.length > 0 && (
                <>
                  <SectionHeader
                    title="Not sorted yet"
                    count={groups.notSortedYet.length}
                    style={{ paddingLeft: marginLeft }}
                  />
                  {groups.notSortedYet.map((row) => renderRow(row, 'notSortedYet'))}
                </>
              )}

              {/* Section 5: Everything else (bulk + promo auto-folded guardrail fold, starred NEVER folded!) */}
              {groups.everythingElse.length > 0 && (
                <>
                  <SectionHeader
                    title="Everything else"
                    count={groups.everythingElse.length}
                    fold={{ open: !bulkFolded, toggle: toggleBulkFold }}
                    trailing={
                      <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
                        {promoFoldedCount > 0 && (
                          <span
                            data-testid="promo-autofold-indicator"
                            title={`${promoFoldedCount} promotional ${promoFoldedCount === 1 ? 'email' : 'emails'} auto-folded out of Needs you`}
                            style={{
                              fontFamily: smallTypo.fontFamily,
                              fontSize: 11,
                              color: rgbaToCss(ink.secondary),
                              whiteSpace: 'nowrap',
                            }}
                          >
                            {promoFoldedCount} promo folded
                          </span>
                        )}
                        <TextButton
                          title="Archive all"
                          tone="accent"
                          help="Archive every receipt, newsletter, and auto-folded promo shown here. Starred emails are never archived and nothing is deleted."
                          onClick={() => void archiveAllBulk()}
                        />
                      </div>
                    }
                    style={{ paddingLeft: marginLeft, paddingRight: SPACE.m }}
                  />
                  {!bulkFolded &&
                    groups.everythingElse.map((row) => renderRow(row, 'bulk'))}
                </>
              )}

              {/* Section 6: Handled */}
              {groups.handled.length > 0 && (
                <>
                  <SectionHeader
                    title="Handled"
                    count={groups.handled.length}
                    style={{ paddingLeft: marginLeft }}
                  />
                  {groups.handled.map((row) => renderRow(row, 'handled'))}
                </>
              )}
            </>
          ) : (
            <>
              {displayRows.map((row) =>
                renderRow(
                  row,
                  mailFilter === 'needsYou'
                    ? 'needsYou'
                    : showsLeft
                      ? leftOwedKeys.has(row.id)
                        ? 'owed'
                        : 'noReply'
                      : 'flat'
                )
              )}

              {/* Snoozed PC-only calm disclaimer */}
              {mailFilter === 'snoozed' && (
                <div
                  data-testid="snoozed-disclaimer"
                  style={{
                    padding: `${SPACE.m}px ${SPACE.m}px ${SPACE.xs}px ${marginLeft}px`,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    lineHeight: smallTypo.lineHeightCss,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Snoozed mail is hidden on this PC only — it stays in your inbox on other devices.
                </div>
              )}

              {/* Archived provider link */}
              {mailFilter === 'archived' && (hasGmailAccount || hasOutlookAccount) && (
                <div
                  style={{
                    padding: `${SPACE.m}px ${SPACE.m}px ${SPACE.xs}px ${marginLeft}px`,
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.m,
                  }}
                >
                  {hasGmailAccount && (
                    <TextButton
                      title="Open All Mail in Gmail"
                      tone="quiet"
                      leaves
                      onClick={() =>
                        void openExternalUrlSafely('https://mail.google.com/mail/u/0/#all')
                      }
                    />
                  )}
                  {hasOutlookAccount && (
                    <TextButton
                      title="Open Archive in Outlook"
                      tone="quiet"
                      leaves
                      onClick={() =>
                        void openExternalUrlSafely('https://outlook.office.com/mail/archive')
                      }
                    />
                  )}
                </div>
              )}
            </>
          )}
        </div>
      </div>

      {/* Quiet Freshness & Sorting Footer (shows Last checked [amber if >15m stale], Sorting N, or olderNotFetched) */}
      {(olderNotFetched > 0 || sortingCount > 0 || lastCheckedFooter) && (
        <div
          data-testid="inbox-list-footer"
          style={{
            flexShrink: 0,
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
            paddingTop: SPACE.s,
            paddingBottom: SPACE.m,
            borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(lastCheckedFooter?.isStale ? ink.amber : ink.secondary),
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.s,
            flexWrap: 'wrap',
          }}
        >
          <span>
            {sortingCount > 0
              ? `Sorting ${sortingCount} new ${sortingCount === 1 ? 'email' : 'emails'}`
              : lastCheckedFooter?.text ?? ''}
          </span>
          {olderNotFetched > 0 && (
            <span style={{ color: rgbaToCss(ink.secondary) }}>
              {olderNotFetched} older not shown
            </span>
          )}
        </div>
      )}

      {/* Right-click Row Context Menu (portalled outside FloodPane; NEVER Delete/Trash!) */}
      {contextMenu &&
        typeof document !== 'undefined' &&
        createPortal(
          <InkScope ink={ink}>
            <div
              ref={contextMenuRef}
              style={{
                position: 'fixed',
                left: contextMenu.x,
                top: contextMenu.y,
                zIndex: 145,
              }}
            >
              <FloatingCard width={232} role="menu" aria-label="Email actions" style={{ padding: SPACE.xs }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                  {contextSubmenu === 'snooze' ? (
                    <>
                      <ContextMenuItem
                        label="← Back"
                        onClick={() => setContextSubmenu('none')}
                      />
                      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />
                      {computeSnoozePresets(now, preferences).map((preset) => (
                        <ContextMenuItem
                          key={preset.id}
                          label={preset.label}
                          shortcut={preset.hint}
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void snoozeThread(r.id, preset.iso);
                          }}
                        />
                      ))}
                      {onRequestSnooze && (
                        <ContextMenuItem
                          label="Pick date & time…"
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            onRequestSnooze(r.id);
                          }}
                        />
                      )}
                    </>
                  ) : contextSubmenu === 'followup' ? (
                    <>
                      <ContextMenuItem
                        label="← Back"
                        onClick={() => setContextSubmenu('none')}
                      />
                      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />
                      {computeFollowUpPresets(now).map((preset) => (
                        <ContextMenuItem
                          key={preset.id}
                          label={preset.label}
                          shortcut={preset.hint}
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void setFollowUp(r.id, preset.iso);
                          }}
                        />
                      ))}
                      {(contextMenu.row.followUp || followUps[contextMenu.row.id]) && (
                        <ContextMenuItem
                          label="Done waiting"
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void clearFollowUp(r.id);
                          }}
                        />
                      )}
                    </>
                  ) : (
                    <>
                      <ContextMenuItem
                        label="Open"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          handleOpenRow(r);
                        }}
                      />
                      <ContextMenuItem
                        label="Reply"
                        shortcut="R"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          void selectThread(r.id).then(() => startReply(r.id));
                        }}
                      />
                      <ContextMenuItem
                        label="Forward"
                        shortcut="F"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          openCompose(buildForwardPrefill(r));
                        }}
                      />
                      {!contextMenu.row.link && (
                        <ContextMenuItem
                          label="Add task"
                          shortcut="T"
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void selectThread(r.id).then(() => setActiveReadingPane('task'));
                          }}
                        />
                      )}
                      {mailFilter === 'left' && leftOwedKeys.has(contextMenu.row.id) && (
                        <ContextMenuItem
                          label="No reply needed"
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void noReplyNeeded(r.id);
                          }}
                        />
                      )}
                      {(() => {
                        const rowArchived = isArchivedRow(contextMenu.row);
                        if (mailFilter === 'left' && !mailRows.some((r) => r.id === contextMenu.row.id)) return null;
                        return (
                          <ContextMenuItem
                            label={rowArchived ? 'Move to inbox' : 'Archive'}
                            shortcut={rowArchived ? undefined : 'E'}
                            onClick={() => {
                              const r = contextMenu.row;
                              setContextMenu(null);
                              if (rowArchived) void unarchiveThread(r.id);
                              else void archiveThread(r.id);
                            }}
                          />
                        );
                      })()}
                      <ContextMenuItem
                        label="Labels…"
                        shortcut="L"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          openLabelPicker(
                            r.id,
                            rowRefs.current.get(r.id)?.getBoundingClientRect() ?? null
                          );
                        }}
                      />

                      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />

                      <ContextMenuItem
                        label={contextMenu.row.thread.isStarred ? 'Remove star' : 'Star'}
                        shortcut="S"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          void toggleStarred(r.id);
                        }}
                      />
                      <ContextMenuItem
                        label={contextMenu.row.thread.isUnread ? 'Mark as read' : 'Mark as unread'}
                        shortcut="U"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          if (r.thread.isUnread) void markThreadRead(r.id);
                          else void markThreadUnread(r.id);
                        }}
                      />
                      <ContextMenuItem
                        label={contextMenu.row.isHandled ? 'Mark as not handled' : 'Mark handled'}
                        shortcut="H"
                        onClick={() => {
                          const r = contextMenu.row;
                          setContextMenu(null);
                          void toggleHandled(r.id);
                        }}
                      />

                      {mailFilter === 'snoozed' ? (
                        <ContextMenuItem
                          label="Wake now"
                          onClick={() => {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            void unsnoozeThread(r.id);
                          }}
                        />
                      ) : !isArchivedRow(contextMenu.row) &&
                        (mailFilter !== 'left' || mailRows.some((r) => r.id === contextMenu.row.id)) ? (
                        <ContextMenuItem
                          label="Snooze…"
                          shortcut="B"
                          onClick={() => setContextSubmenu('snooze')}
                        />
                      ) : null}

                      <ContextMenuItem
                        label="Remind me if no reply…"
                        shortcut="W"
                        onClick={() => {
                          if (onRequestFollowUp) {
                            const r = contextMenu.row;
                            setContextMenu(null);
                            onRequestFollowUp(r.id);
                          } else {
                            setContextSubmenu('followup');
                          }
                        }}
                      />

                      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />

                      {contextMenu.row.thread.webUrl && (
                        <ContextMenuItem
                          label={
                            contextMenu.row.account.kind === 'gmail'
                              ? 'Open in Gmail'
                              : 'Open in Outlook'
                          }
                          onClick={() => {
                            const url = contextMenu.row.thread.webUrl!;
                            setContextMenu(null);
                            void openExternalUrlSafely(url);
                          }}
                        />
                      )}
                      <ContextMenuItem
                        label={
                          contextMenu.row.senderRule === 'show'
                            ? 'Stop always showing sender'
                            : contextMenu.row.senderRule === 'fold'
                              ? 'Stop always folding sender'
                              : contextMenu.row.thread.isBulk ||
                                  isPromoAutoFoldedRow(contextMenu.row, promoAutoFold)
                                ? 'Always show this sender'
                                : 'Always fold this sender'
                        }
                        onClick={() => {
                          const r = contextMenu.row;
                          const email = rowPrimaryAddress(r).email;
                          const currentlyFolded =
                            r.thread.isBulk || isPromoAutoFoldedRow(r, promoAutoFold);
                          const nextRule =
                            r.senderRule !== null ? null : currentlyFolded ? 'show' : 'fold';
                          setContextMenu(null);
                          void setSenderRule(email, nextRule);
                        }}
                      />
                      <ContextMenuItem
                        label="Copy address"
                        onClick={() => {
                          const email = rowPrimaryAddress(contextMenu.row).email;
                          setContextMenu(null);
                          if (navigator.clipboard?.writeText) {
                            void navigator.clipboard.writeText(email);
                          }
                          pushToast({ text: `Copied ${email}`, tone: 'done' });
                        }}
                      />
                    </>
                  )}
                </div>
              </FloatingCard>
            </div>
          </InkScope>,
          document.body
        )}
    </FloodPane>
  );
}

// MARK: - InboxRowItem (DESIGN.md §Rows + macOS v0.14.2 Smart Auto-Sort badges & Promo Auto-Fold guardrail)

interface InboxRowItemProps {
  readonly row: InboxRow;
  readonly section: InboxRowSection;
  readonly filter: MailFilter;
  readonly isArchivedRow: boolean;
  readonly canArchive: boolean;
  readonly isOpen: boolean;
  readonly isSelected: boolean;
  readonly showAccountDot: boolean;
  readonly showSecondLine: boolean;
  readonly smartAutoSort: boolean;
  readonly isPromoAutoFolded: boolean;
  readonly userLabels: readonly MailLabel[];
  readonly hasDraft: boolean;
  readonly scheduled: ScheduledSend | null;
  readonly followUp: { due: string; since: string } | null;
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onOpen: () => void;
  readonly onArchive: () => void;
  readonly onToggleStar: () => void;
  readonly onToggleHandled: () => void;
  readonly onWakeNow: () => void;
  readonly onNudge: () => void;
  readonly onDoneWaiting: () => void;
  readonly onNoReplyNeeded: () => void;
  readonly onAlwaysShowSender: () => void;
  readonly onContextMenu: (e: React.MouseEvent<HTMLDivElement>) => void;
}

type InboxRowAction =
  | { readonly do: 'mount'; readonly element: HTMLDivElement | null }
  | { readonly do: 'menu'; readonly x: number; readonly y: number }
  | {
      readonly do:
        | 'open'
        | 'archive'
        | 'star'
        | 'handled'
        | 'wake'
        | 'nudge'
        | 'doneWaiting'
        | 'noReplyNeeded'
        | 'alwaysShowSender';
    };

type InboxListRowProps = Omit<InboxRowItemProps, `on${string}`> & {
  readonly act: (row: InboxRow, action: InboxRowAction) => void;
};

/** A row's labels are looked up again each time the list is drawn: the same labels in a new list are not a change. */
function sameListRow(a: InboxListRowProps, b: InboxListRowProps): boolean {
  return sameValues(a.userLabels, b.userLabels) && sameValues({ ...a, userLabels: null }, { ...b, userLabels: null });
}

/** A row in its place in the list. Moving the cursor draws the row it left and the row it reached, not all of them. */
const InboxListRow = React.memo(function InboxListRow({ act, ...shown }: InboxListRowProps): React.ReactElement {
  const { row } = shown;
  // The row may be a newer object by the time it leaves, but its id is the same.
  const mounted = useRef(row);
  const mount = useCallback((element: HTMLDivElement | null) => act(mounted.current, { do: 'mount', element }), [act]);
  return (
    <div ref={mount}>
      <InboxRowItem
        {...shown}
        onOpen={() => act(row, { do: 'open' })}
        onArchive={() => act(row, { do: 'archive' })}
        onToggleStar={() => act(row, { do: 'star' })}
        onToggleHandled={() => act(row, { do: 'handled' })}
        onWakeNow={() => act(row, { do: 'wake' })}
        onNudge={() => act(row, { do: 'nudge' })}
        onDoneWaiting={() => act(row, { do: 'doneWaiting' })}
        onNoReplyNeeded={() => act(row, { do: 'noReplyNeeded' })}
        onAlwaysShowSender={() => act(row, { do: 'alwaysShowSender' })}
        onContextMenu={(e) => {
          e.preventDefault();
          act(row, { do: 'menu', x: e.clientX, y: e.clientY });
        }}
      />
    </div>
  );
}, sameListRow);

function InboxRowItem({
  row,
  section,
  filter,
  isArchivedRow,
  canArchive,
  isOpen,
  isSelected,
  showAccountDot,
  showSecondLine,
  smartAutoSort,
  isPromoAutoFolded,
  userLabels,
  hasDraft,
  scheduled,
  followUp,
  now,
  is24Hour,
  onOpen,
  onArchive,
  onToggleStar,
  onToggleHandled,
  onWakeNow,
  onNudge,
  onDoneWaiting,
  onNoReplyNeeded,
  onAlwaysShowSender,
  onContextMenu,
}: InboxRowItemProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const margin = EDGE.text - EDGE.box; // 22px
  const sender = rowSenderDisplay(row, filter);
  const timeText = formatRowTime(row.thread.lastDate, now, is24Hour);
  const freshBrief = getFreshBrief(row);
  const deadline = formatDeadlineInfo(freshBrief?.deadline, now, is24Hour);
  const askText = freshBrief?.ask || row.thread.subject;

  const smartLabel = smartAutoSort ? getSmartLabelMeta(row) : null;
  const importance = smartAutoSort ? getRowImportance(row) : null;
  /** Someone is waiting: drawn with how much it matters. */
  const asks = section === 'needsYou' || section === 'owed';
  const showHighImportanceIcon = importance === 'high' && asks;
  // Hide redundant "Action" capsule when already inside Needs you (InboxView.swift:678)
  const showSmartLabelPill = Boolean(
    smartLabel && !(smartLabel.id === 'action' && asks)
  );

  const isUnread = row.thread.isUnread;
  const isSnoozedView = filter === 'snoozed' && row.snooze !== null;
  const offersHandled =
    section === 'needsYou' && !row.isHandled && !row.thread.isBulk && !isArchivedRow;
  const isFollowUpRow = (section === 'noReply' || section === 'waiting') && Boolean(followUp);

  const bodyTypo = resolveRoleTypography(ink, 'body', isUnread ? 600 : 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'label');

  const surface = computeRowSurface(ink, {
    open: isOpen,
    hovering: !isOpen && hovering,
    radius: ink.radius.control,
    openFill: ink.paper,
    ruled: true,
  });
  const rowStyle: React.CSSProperties =
    !isOpen && isSelected
      ? {
          ...surface.style,
          backgroundColor: rgbaToCss(ink.wash),
        }
      : surface.style;

  const primaryFg = surface.foregroundOverride ?? ink.primary;
  const secondaryFg = surface.foregroundOverride
    ? withAlpha(surface.foregroundOverride, 0.78)
    : ink.secondary;
  const unreadDotColor = surface.foregroundOverride ?? ink.accent;

  const markDescriptions: string[] = [];
  if (hasDraft) markDescriptions.push('Reply drafted');
  if (scheduled) markDescriptions.push('Scheduled reply');
  if (followUp) markDescriptions.push('Waiting for reply');
  if (row.thread.isReplied) markDescriptions.push('Replied');
  if (row.link) markDescriptions.push(row.link.done ? 'Task done' : 'Linked task');
  if (row.thread.hasAttachments) markDescriptions.push('Has attachments');
  if (showHighImportanceIcon) markDescriptions.push('High importance');
  if (smartLabel) markDescriptions.push(`Label: ${smartLabel.displayName}`);
  const rowTooltip =
    markDescriptions.length > 0 ? `${sender} · ${markDescriptions.join(', ')}` : undefined;

  return (
    <div
      role="listitem"
      data-testid={`inbox-row-${row.id}`}
      data-open={isOpen ? 'true' : 'false'}
      data-selected={isSelected ? 'true' : 'false'}
      aria-current={isOpen ? 'true' : undefined}
      title={rowTooltip}
      onClick={onOpen}
      onContextMenu={onContextMenu}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className={ink.style.rowRules ? 'woozy-row-ruled' : undefined}
      style={{
        position: 'relative',
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.xs,
        paddingTop: SPACE.m,
        paddingBottom: SPACE.m,
        paddingLeft: margin,
        paddingRight: SPACE.m,
        cursor: 'pointer',
        color: rgbaToCss(primaryFg),
        transition: 'background-color 120ms ease-out, border-color 120ms ease-out',
        ...rowStyle,
      }}
    >
      {/* Left margin 8px accent unread dot */}
      {isUnread && (
        <span
          data-testid={`unread-dot-${row.id}`}
          aria-label="Unread"
          style={{
            position: 'absolute',
            left: 0,
            top: SPACE.m + 7,
            width: margin,
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            pointerEvents: 'none',
          }}
        >
          <Dot color={unreadDotColor} size={8} />
        </span>
      )}

      {/* First line: Sender + Smart Auto-Sort badges / state marks / account dot / time (replaced on hover) */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.s,
          minHeight: 22,
        }}
      >
        <span
          style={{
            flex: 1,
            minWidth: 0,
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            fontWeight: isUnread ? 600 : bodyTypo.fontWeight,
            lineHeight: bodyTypo.lineHeightCss,
            color: rgbaToCss(primaryFg),
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {sender}
        </span>

        {hovering ? (
          <div
            data-testid={`row-hover-actions-${row.id}`}
            onClick={(e) => e.stopPropagation()}
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 0,
              marginTop: -4,
              marginBottom: -4,
              marginRight: -6,
              flexShrink: 0,
            }}
          >
            {offersHandled && (
              <IconButton
                icon={<CheckCheck size={14} strokeWidth={1.85} />}
                label="Mark handled"
                help="Mark handled, H"
                glyph={surface.foregroundOverride}
                onClick={(e) => {
                  e.stopPropagation();
                  onToggleHandled();
                }}
              />
            )}
            <IconButton
              icon={row.thread.isStarred ? 'star.fill' : 'star'}
              label={row.thread.isStarred ? 'Remove star' : 'Star'}
              help={row.thread.isStarred ? 'Remove star, S' : 'Star, S'}
              on={row.thread.isStarred}
              glyph={surface.foregroundOverride}
              onColour={surface.foregroundOverride ?? ink.amber}
              onClick={(e) => {
                e.stopPropagation();
                onToggleStar();
              }}
            />
            {canArchive && (
              <IconButton
                icon={
                  isArchivedRow ? <InboxIcon size={14} strokeWidth={1.85} /> : 'archivebox'
                }
                label={isArchivedRow ? 'Move to inbox' : 'Archive'}
                help={isArchivedRow ? 'Move to inbox' : 'Archive, E'}
                glyph={surface.foregroundOverride}
                onClick={(e) => {
                  e.stopPropagation();
                  onArchive();
                }}
              />
            )}
          </div>
        ) : (
          <div
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 6,
              flexShrink: 0,
            }}
          >
            {/* State marks beside the time */}
            {hasDraft && (
              <span title="Waiting reply drafted" data-testid={`row-draft-badge-${row.id}`} style={{ display: 'inline-flex' }}>
                <MailIcon
                  icon="pencil.line"
                  size={ICON_SIZE.inline}
                  color={rgbaToCss(secondaryFg)}
                />
              </span>
            )}
            {scheduled && (
              <MailIcon
                icon="clock"
                size={ICON_SIZE.inline}
                color={rgbaToCss(secondaryFg)}
              />
            )}
            {row.thread.isReplied && (
              <MailIcon
                icon="arrowshape.turn.up.left"
                size={ICON_SIZE.inline}
                color={rgbaToCss(secondaryFg)}
              />
            )}
            {row.link && (
              <MailIcon
                icon={row.link.done ? 'checkmark.circle.fill' : 'checklist'}
                size={ICON_SIZE.inline}
                color={rgbaToCss(
                  row.link.done
                    ? surface.foregroundOverride ?? doneMark(ink)
                    : secondaryFg
                )}
              />
            )}
            {row.thread.hasAttachments && (
              <MailIcon
                icon="paperclip"
                size={ICON_SIZE.inline}
                color={rgbaToCss(secondaryFg)}
              />
            )}
            {row.thread.isStarred && (
              <MailIcon
                icon="star.fill"
                size={ICON_SIZE.inline}
                color={rgbaToCss(surface.foregroundOverride ?? ink.amber)}
              />
            )}

            {/* High-importance accent icon (InboxView.swift:671-677) */}
            {showHighImportanceIcon && (
              <span
                data-testid={`high-importance-${row.id}`}
                title="High importance"
                aria-label="High importance"
                style={{ display: 'inline-flex', alignItems: 'center' }}
              >
                <AlertCircle
                  size={12}
                  strokeWidth={2.2}
                  color={rgbaToCss(surface.foregroundOverride ?? accentGlyph(ink))}
                  aria-hidden="true"
                />
              </span>
            )}

            {/* Smart Auto-Sort semantic label capsule (InboxView.swift:678-686) */}
            {showSmartLabelPill && smartLabel && (
              <span
                data-testid={`smart-label-pill-${row.id}`}
                aria-label={`Label: ${smartLabel.displayName}`}
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  padding: '1.5px 6px',
                  borderRadius: ink.style.squareShapes ? 0 : 9999,
                  backgroundColor: rgbaToCss(
                    surface.foregroundOverride
                      ? withAlpha(surface.foregroundOverride, 0.16)
                      : ink.wash
                  ),
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 10.5,
                  fontWeight: 500,
                  lineHeight: 1.3,
                  color: rgbaToCss(secondaryFg),
                  whiteSpace: 'nowrap',
                }}
              >
                {smartLabel.displayName}
              </span>
            )}

            {/* 6px Account dot when >1 account & unfiltered */}
            {showAccountDot && (
              <Dot color={accountDot(ink, row.account.colorIndex)} size={6} />
            )}

            {/* Timestamp */}
            <span
              className="woozy-tabular-nums"
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(secondaryFg),
                whiteSpace: 'nowrap',
              }}
            >
              {timeText}
            </span>
          </div>
        )}
      </div>

      {/* Second line */}
      {(showSecondLine || isSnoozedView || isFollowUpRow || isPromoAutoFolded) && (
        <div
          style={{
            display: 'flex',
            alignItems: 'flex-start',
            gap: SPACE.s,
          }}
        >
          <div
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: 1.3,
              color: rgbaToCss(secondaryFg),
              display: '-webkit-box',
              WebkitLineClamp: section === 'bulk' ? 1 : 2,
              WebkitBoxOrient: 'vertical',
              overflow: 'hidden',
            }}
          >
            {row.snooze && (
              <span style={{ fontWeight: 600, color: rgbaToCss(primaryFg) }}>
                {row.snooze.woke
                  ? 'Back from snooze. '
                  : `Wakes ${formatSnoozeUntil(row.snooze.until, now, is24Hour)}. `}
              </span>
            )}
            {deadline && !isFollowUpRow && (
              <span
                style={{
                  fontWeight: deadline.tone === 'plain' ? 400 : 600,
                  color: rgbaToCss(
                    surface.foregroundOverride ?? deadlineToneColor(ink, deadline.tone)
                  ),
                }}
              >
                Due {deadline.short}.{' '}
              </span>
            )}
            {isFollowUpRow ? (
              <>
                <span style={{ fontWeight: 600, color: rgbaToCss(primaryFg) }}>
                  {noReplyWords(filter === 'left' ? followUp : null, now)}{' '}
                </span>
                <span>{row.thread.subject}</span>
              </>
            ) : showSecondLine ? (
              <span>{askText}</span>
            ) : null}
          </div>

          {isSnoozedView && (
            <div
              onClick={(e) => e.stopPropagation()}
              style={{ width: 72, flexShrink: 0, display: 'flex', justifyContent: 'flex-end' }}
            >
              <TextButton
                title="Wake now"
                tone="accent"
                help="Return to inbox now"
                onClick={onWakeNow}
              />
            </div>
          )}
        </div>
      )}

      {/* User-managed label pills (up to 2 compact chips + +N overflow badge) */}
      {userLabels.length > 0 && (
        <div
          data-testid={`row-user-labels-${row.id}`}
          style={{
            display: 'flex',
            flexWrap: 'wrap',
            alignItems: 'center',
            gap: 4,
            marginTop: 2,
          }}
        >
          {userLabels.slice(0, 2).map((lbl) => (
            <MailLabelPill
              key={lbl.key}
              label={lbl}
              compact
              invertedForeground={surface.foregroundOverride}
              testId={`row-user-label-${lbl.id}`}
            />
          ))}
          {userLabels.length > 2 && (
            <span
              data-testid={`row-user-label-overflow-${row.id}`}
              title={userLabels
                .slice(2)
                .map((l) => l.name)
                .join(', ')}
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                height: 18,
                padding: '0 5px',
                borderRadius: ink.style.squareShapes ? 0 : 9999,
                backgroundColor: rgbaToCss(
                  surface.foregroundOverride
                    ? withAlpha(surface.foregroundOverride, 0.16)
                    : ink.wash
                ),
                fontFamily: smallTypo.fontFamily,
                fontSize: 10.5,
                fontWeight: 600,
                color: rgbaToCss(secondaryFg),
                whiteSpace: 'nowrap',
              }}
            >
              +{userLabels.length - 2}
            </span>
          )}
        </div>
      )}

      {/* Promo Auto-Fold guardrail inline cue + 1-click "Always show" */}
      {isPromoAutoFolded && (
        <div
          data-testid={`promo-autofold-row-guard-${row.id}`}
          onClick={(e) => e.stopPropagation()}
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.s,
            marginTop: 2,
          }}
        >
          <span
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: 11,
              color: rgbaToCss(secondaryFg),
            }}
          >
            Auto-folded promo
          </span>
          <TextButton
            title="Always show"
            tone="accent"
            size="compact"
            help={`Always keep ${sender} out of Everything else`}
            onClick={onAlwaysShowSender}
          />
        </div>
      )}

      {section === 'owed' && <OwedActions onReply={onNudge} onNoReplyNeeded={onNoReplyNeeded} />}

      {/* Waiting follow-up inline actions (Nudge / Done waiting) */}
      {isFollowUpRow && (
        <div
          onClick={(e) => e.stopPropagation()}
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.l,
            marginTop: SPACE.xs,
          }}
        >
          <TextButton
            title="Nudge"
            tone="accent"
            help="Write a quick follow-up reply"
            onClick={onNudge}
          />
          <TextButton
            title="Done waiting"
            tone="quiet"
            help="Clear the follow-up reminder"
            onClick={onDoneWaiting}
          />
        </div>
      )}
    </div>
  );
}

// MARK: - ContextMenuItem

function ContextMenuItem({
  label,
  shortcut,
  onClick,
}: {
  readonly label: string;
  readonly shortcut?: string;
  readonly onClick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      role="menuitem"
      onClick={onClick}
      onMouseEnter={() => setHovered(true)}
      onMouseLeave={() => setHovered(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        gap: SPACE.m,
        width: '100%',
        minHeight: 28,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovered ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      <span>{label}</span>
      {shortcut && (
        <span style={{ color: rgbaToCss(ink.secondary), fontSize: 11.5 }}>{shortcut}</span>
      )}
    </button>
  );
}
