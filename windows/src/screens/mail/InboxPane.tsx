// Mail Inbox left column: responsive date header, inline BoxField search + progressive all-mail search, TabRow filters + Account MenuWord, sectioned rows with hover actions, and full keyboard navigation.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { CheckCheck, Inbox as InboxIcon } from 'lucide-react';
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
import { EDGE, HEIGHT, ICON_SIZE, SPACE } from '../../theme/types';
import type { InboxRow, MailFilter, ScheduledSend } from '../../types/models';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { ScheduledListView } from '../compose/ScheduledListView';
import { computeRowSurface } from '../shell/shellChrome';
import {
  computeSnoozePresets,
  formatCheckedTooltip,
  formatDeadlineInfo,
  formatInboxDateHeader,
  formatRowTime,
  formatSnoozeUntil,
  formatTimeOfDay,
  groupInboxRows,
  is24HourClock,
  openExternalUrlSafely,
  rowPrimaryAddress,
  rowSenderDisplay,
} from './mailHelpers';

export interface InboxPaneProps {
  /** Whether the Today strip is currently shown beside Mail (hides redundant next-event strip). */
  readonly todayStripShown?: boolean;
  /** Available pixel width of this pane for responsive date header formatting. */
  readonly width?: number;
  /** Optional callback to open snooze popover for a thread key. */
  readonly onRequestSnooze?: (threadKey: string) => void;
  /** Attach J/K/Enter/E/R/S/U/H keyboard listener directly when rendered standalone (MailScreen passes false to avoid double-handling). */
  readonly enableKeyboardNav?: boolean;
  /** Ref callback exposing the inline search input focus trigger. */
  readonly searchFocusTrigger?: number;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

const FILTER_TABS: readonly TabItem[] = [
  { id: 'all', title: 'All', help: 'Your inbox' },
  { id: 'needsYou', title: 'Needs you', help: 'Emails waiting on you' },
  { id: 'unread', title: 'Unread', help: 'Show unread mail' },
  { id: 'important', title: 'Important', help: 'Show important mail' },
  { id: 'starred', title: 'Starred', help: 'Show starred mail' },
  { id: 'snoozed', title: 'Snoozed', help: 'Show snoozed mail' },
  { id: 'scheduled', title: 'Scheduled', help: 'Show scheduled sends' },
  { id: 'sent', title: 'Sent', help: 'Show sent mail' },
  { id: 'archived', title: 'Archived', help: 'Show archived mail' },
];

/** Computes the exact visible row ordering in the inbox for deterministic J/K keyboard stepping. */
export function getOrderedInboxRows(params: {
  filter: MailFilter;
  filteredRows: readonly InboxRow[];
  remoteRows: readonly InboxRow[] | null;
  searchQuery: string;
  bulkFolded: boolean;
  followUps: Record<string, { threadKey: string; due: string; since: string }>;
}): InboxRow[] {
  const { filter, filteredRows, remoteRows, searchQuery, bulkFolded, followUps } = params;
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

  if (filter === 'all') {
    const groups = groupInboxRows(filteredRows, followUps);
    pushUnique(groups.needsYou);
    pushUnique(groups.waiting);
    pushUnique(groups.reading);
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
  todayStripShown = false,
  width = 380,
  onRequestSnooze,
  enableKeyboardNav = true,
  searchFocusTrigger = 0,
  className,
  style,
}: InboxPaneProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const {
    accounts,
    accountErrors,
    engineStatus,
    status,
    lastMailSync,
    olderNotFetched,
    filteredMailRows,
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
    bulkFolded,
    toggleBulkFold,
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
  } = app;

  const is24 = is24HourClock(preferences);
  const [now, setNow] = useState<Date>(() => new Date());
  const [searchFocused, setSearchFocused] = useState(false);
  const [contextMenu, setContextMenu] = useState<ContextMenuState | null>(null);
  const searchBoxWrapRef = useRef<HTMLDivElement | null>(null);
  const rowRefs = useRef<Map<string, HTMLDivElement>>(new Map());
  const contextMenuRef = useRef<HTMLDivElement | null>(null);

  // Minute tick so relative timestamps & "Checked just now" stay accurate
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  // Progressive remote search debounce (500ms when >= 3 chars)
  useEffect(() => {
    const trimmed = searchQuery.trim();
    if (!trimmed) {
      clearRemoteSearch();
      return;
    }
    if (trimmed.length < 3) return;
    const timer = setTimeout(() => {
      void searchAllMail(trimmed);
    }, 500);
    return () => clearTimeout(timer);
  }, [searchQuery, searchAllMail, clearRemoteSearch]);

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

  // Close context menu on outside click or Esc (capture phase so Esc never leaks to MailScreen / ReadingPane)
  useEffect(() => {
    if (!contextMenu) return;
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

  const orderedRows = useMemo(
    () =>
      getOrderedInboxRows({
        filter: mailFilter,
        filteredRows: filteredMailRows,
        remoteRows: remoteSearchRows,
        searchQuery,
        bulkFolded,
        followUps,
      }),
    [mailFilter, filteredMailRows, remoteSearchRows, searchQuery, bulkFolded, followUps]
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
        const targetKey = selectedMailKey ?? orderedRows[0]?.id;
        if (targetKey) {
          event.preventDefault();
          void selectThread(targetKey);
        }
        return;
      }

      const targetKey = selectedMailKey ?? openThreadKey;
      if (!targetKey) return;

      if (lower === 'e') {
        event.preventDefault();
        if (mailFilter === 'archived') void unarchiveThread(targetKey);
        else void archiveThread(targetKey);
      } else if (lower === 'r') {
        event.preventDefault();
        void selectThread(targetKey).then(() => startReply(targetKey));
      } else if (lower === 's') {
        event.preventDefault();
        void toggleStarred(targetKey);
      } else if (lower === 'u') {
        event.preventDefault();
        void markThreadUnread(targetKey);
      } else if (lower === 'h') {
        event.preventDefault();
        void toggleHandled(targetKey);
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
    mailFilter,
    archiveThread,
    unarchiveThread,
    startReply,
    toggleStarred,
    markThreadUnread,
    toggleHandled,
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
    () => groupInboxRows(filteredMailRows, followUps),
    [filteredMailRows, followUps]
  );

  const remoteExtraRows = useMemo(() => {
    if (!searchQuery.trim() || !remoteSearchRows) return [];
    const localIds = new Set(filteredMailRows.map((r) => r.id));
    return remoteSearchRows.filter((r) => !localIds.has(r.id));
  }, [searchQuery, remoteSearchRows, filteredMailRows]);

  const searchPlaceholder =
    mailFilter === 'all' || mailFilter === 'unread'
      ? 'Search inbox'
      : `Search ${mailFilter === 'needsYou' ? 'needs you' : mailFilter}`;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const accountErrorEntries = Object.entries(accountErrors);
  const engineWarnText =
    engineStatus.state === 'signedOut'
      ? 'Claude is signed out. Plain mail works as usual.'
      : engineStatus.state === 'missing'
        ? 'Claude CLI not found. Plain mail works as usual.'
        : engineStatus.state === 'failing'
          ? engineStatus.message || 'AI briefs are unavailable right now.'
          : null;

  const emptyWords = useMemo(() => {
    if (isBootstrapping) return 'Getting your mail';
    if (searchQuery.trim()) return `Nothing here matches “${searchQuery.trim()}”.`;
    switch (mailFilter) {
      case 'all':
        return accounts.length === 0 ? 'No mail account yet.' : 'All clear.';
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
  }, [isBootstrapping, searchQuery, mailFilter, accounts.length]);

  const handleOpenRow = useCallback(
    (row: InboxRow) => {
      setSelectedMailKey(row.id);
      void selectThread(row.id);
    },
    [setSelectedMailKey, selectThread]
  );

  const renderRow = (row: InboxRow, section: 'needsYou' | 'waiting' | 'reading' | 'bulk' | 'handled' | 'flat'): React.ReactElement => {
    const isOpen = openThreadKey === row.id;
    const isSelected = selectedMailKey === row.id;
    const hasDraft = Boolean(parkedDrafts[row.id] || predrafts[row.id]);
    const scheduled = scheduledByThread.get(row.id) ?? null;
    const followUp = row.followUp ?? followUps[row.id] ?? null;

    return (
      <div
        key={row.id}
        ref={(el) => {
          if (el) rowRefs.current.set(row.id, el);
          else rowRefs.current.delete(row.id);
        }}
      >
        <InboxRowItem
          row={row}
          section={section}
          filter={mailFilter}
          isOpen={isOpen}
          isSelected={isSelected}
          showAccountDot={showAccountDotOnRows}
          showSecondLine={preferences.secondLine}
          hasDraft={hasDraft}
          scheduled={scheduled}
          followUp={followUp}
          now={now}
          is24Hour={is24}
          onOpen={() => handleOpenRow(row)}
          onArchive={() =>
            void (mailFilter === 'archived' ? unarchiveThread(row.id) : archiveThread(row.id))
          }
          onToggleStar={() => void toggleStarred(row.id)}
          onToggleHandled={() => void toggleHandled(row.id)}
          onWakeNow={() => void unsnoozeThread(row.id)}
          onNudge={() => {
            void selectThread(row.id).then(() => startReply(row.id));
          }}
          onDoneWaiting={() => void clearFollowUp(row.id)}
          onContextMenu={(e) => {
            e.preventDefault();
            setContextMenu({
              x: Math.max(8, Math.min(e.clientX, window.innerWidth - 236)),
              y: Math.max(8, Math.min(e.clientY, window.innerHeight - 360)),
              row,
            });
          }}
        />
      </div>
    );
  };

  const marginLeft = EDGE.text - EDGE.box; // 22px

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
            help="New email, Ctrl+N"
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
                Next: <strong style={{ fontWeight: 600, color: rgbaToCss(ink.primary) }}>{nextTodayEvent.title}</strong> ·{' '}
                {formatTimeOfDay(new Date(nextTodayEvent.start), is24)}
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
            items={FILTER_TABS}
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
                if (e.key === 'Enter') {
                  e.preventDefault();
                  void searchAllMail();
                } else if (e.key === 'Escape') {
                  e.preventDefault();
                  if (searchQuery) {
                    setSearchQuery('');
                    clearRemoteSearch();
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
                from: &nbsp;has:attachment &nbsp;after:2026/10/01 work too
              </div>
            )}
          </div>
        )}

        {/* Status / Offline / Error Banners */}
        {(status.isOffline || accountErrorEntries.length > 0 || engineWarnText) && (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              paddingLeft: EDGE.text,
              paddingRight: EDGE.box,
            }}
          >
            {status.isOffline && (
              <Banner tone="amber" text="Offline. Showing saved mail." inMargin />
            )}
            {accountErrorEntries.map(([accId, msg]) => (
              <Banner
                key={accId}
                tone="red"
                text={`${accId}: ${msg}`}
                actionTitle="Accounts"
                onAction={() => openSettings('accounts')}
                inMargin
              />
            ))}
            {engineWarnText && (
              <Banner tone="amber" text={engineWarnText} inMargin />
            )}
          </div>
        )}
      </div>

      {/* Scrollable Thread List */}
      <div
        role="list"
        aria-label="Mail threads"
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          paddingLeft: EDGE.box,
          paddingRight: EDGE.box,
          paddingBottom: SPACE.xl,
          maskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
          WebkitMaskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.hair,
        }}
      >
        {/* Progressive All-Mail Search Banner */}
        {searchQuery.trim().length > 0 && mailFilter !== 'scheduled' && (
          <div
            data-testid="progressive-search-banner"
            style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs, marginBottom: SPACE.xs }}
          >
            {isSearchingRemote ? (
              <div style={{ paddingLeft: marginLeft, paddingTop: SPACE.xs }}>
                <EmptyState title="Looking through all mail" busy />
              </div>
            ) : remoteSearchRows === null ? (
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
                  onClick={() => void searchAllMail()}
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
            ) : (
              <div style={{ paddingLeft: marginLeft, paddingTop: SPACE.xs }}>
                <EmptyState title={`Nothing else in all mail matches “${searchQuery.trim()}”.`} />
              </div>
            )}
          </div>
        )}

        {/* Scheduled Filter View (mounted full ScheduledListView supporting Edit, Reschedule, Send now, Cancel + Undo, account filter & search) */}
        {mailFilter === 'scheduled' ? (
          <div style={{ paddingTop: SPACE.s }}>
            <ScheduledListView
              now={now}
              onOpenThread={(key) => void selectThread(key)}
            />
          </div>
        ) : filteredMailRows.length === 0 && remoteExtraRows.length === 0 ? (
          <div style={{ paddingLeft: marginLeft, paddingRight: SPACE.m, paddingTop: SPACE.l }}>
            <EmptyState
              title={emptyWords}
              busy={isBootstrapping}
              actionTitle={
                accounts.length === 0 && mailFilter === 'all' && !searchQuery.trim()
                  ? 'Add a mail account'
                  : undefined
              }
              onAction={
                accounts.length === 0 && mailFilter === 'all' && !searchQuery.trim()
                  ? () => openSettings('accounts')
                  : undefined
              }
            />
          </div>
        ) : mailFilter === 'all' ? (
          <>
            {/* Section 1: Needs you */}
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

            {/* Section 2: Waiting */}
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

            {/* Non-bulk reading emails */}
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

            {/* Section 3: Everything else (collapsible bulk fold with Archive all) */}
            {groups.everythingElse.length > 0 && (
              <>
                <SectionHeader
                  title="Everything else"
                  count={groups.everythingElse.length}
                  fold={{ open: !bulkFolded, toggle: toggleBulkFold }}
                  trailing={
                    <TextButton
                      title="Archive all"
                      tone="accent"
                      help="Archive every receipt and newsletter shown here. Nothing is deleted, and you can undo."
                      onClick={() => void archiveAllBulk()}
                    />
                  }
                  style={{ paddingLeft: marginLeft, paddingRight: SPACE.m }}
                />
                {!bulkFolded &&
                  groups.everythingElse.map((row) => renderRow(row, 'bulk'))}
              </>
            )}

            {/* Section 4: Handled */}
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
            {filteredMailRows.map((row) =>
              renderRow(
                row,
                mailFilter === 'needsYou' ? 'needsYou' : 'flat'
              )
            )}
          </>
        )}
      </div>

      {/* Quiet Footer (shown ONLY when older mail is not yet fetched; Sample data is already communicated in TitleBar) */}
      {olderNotFetched > 0 && (
        <div
          style={{
            flexShrink: 0,
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
            paddingTop: SPACE.s,
            paddingBottom: SPACE.m,
            borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            gap: SPACE.s,
          }}
        >
          <span>{olderNotFetched} older not shown</span>
        </div>
      )}

      {/* Right-click Row Context Menu (portalled outside FloodPane with root ink so Riso menus stay crisp paper; NEVER Delete!) */}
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
              <FloatingCard width={220} role="menu" aria-label="Email actions" style={{ padding: SPACE.xs }}>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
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
                      openCompose({
                        accountId: r.account.id,
                        subject: r.thread.subject.startsWith('Fwd:')
                          ? r.thread.subject
                          : `Fwd: ${r.thread.subject}`,
                        body: `\n\n---------- Forwarded message ---------\n${
                          r.thread.messages[r.thread.messages.length - 1]?.bodyText ?? ''
                        }`,
                      });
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
                  <ContextMenuItem
                    label={mailFilter === 'archived' ? 'Move to inbox' : 'Archive'}
                    shortcut={mailFilter === 'archived' ? undefined : 'E'}
                    onClick={() => {
                      const r = contextMenu.row;
                      setContextMenu(null);
                      if (mailFilter === 'archived') void unarchiveThread(r.id);
                      else void archiveThread(r.id);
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
                  ) : mailFilter !== 'archived' ? (
                    <ContextMenuItem
                      label="Snooze until tomorrow"
                      shortcut="B"
                      onClick={() => {
                        const r = contextMenu.row;
                        setContextMenu(null);
                        if (onRequestSnooze) {
                          onRequestSnooze(r.id);
                        } else {
                          const presets = computeSnoozePresets(now, preferences);
                          const tomorrow = presets[1] ?? presets[0];
                          if (tomorrow) void snoozeThread(r.id, tomorrow.iso);
                        }
                      }}
                    />
                  ) : null}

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
                          : contextMenu.row.thread.isBulk
                            ? 'Always show this sender'
                            : 'Always fold this sender'
                    }
                    onClick={() => {
                      const r = contextMenu.row;
                      const email = rowPrimaryAddress(r).email;
                      const nextRule =
                        r.senderRule !== null ? null : r.thread.isBulk ? 'show' : 'fold';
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
                </div>
              </FloatingCard>
            </div>
          </InkScope>,
          document.body
        )}
    </FloodPane>
  );
}

// MARK: - InboxRowItem (DESIGN.md §Rows)

interface InboxRowItemProps {
  readonly row: InboxRow;
  readonly section: 'needsYou' | 'waiting' | 'reading' | 'bulk' | 'handled' | 'flat';
  readonly filter: MailFilter;
  readonly isOpen: boolean;
  readonly isSelected: boolean;
  readonly showAccountDot: boolean;
  readonly showSecondLine: boolean;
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
  readonly onContextMenu: (e: React.MouseEvent<HTMLDivElement>) => void;
}

function InboxRowItem({
  row,
  section,
  filter,
  isOpen,
  isSelected,
  showAccountDot,
  showSecondLine,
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
  onContextMenu,
}: InboxRowItemProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const margin = EDGE.text - EDGE.box; // 22px
  const sender = rowSenderDisplay(row, filter);
  const timeText = formatRowTime(row.thread.lastDate, now, is24Hour);
  const deadline = formatDeadlineInfo(row.brief?.deadline, now, is24Hour);
  const askText = row.brief?.ask || row.thread.subject;

  const isUnread = row.thread.isUnread;
  const isSnoozedView = filter === 'snoozed' && row.snooze !== null;
  const isArchivedView = filter === 'archived';
  const offersHandled = section === 'needsYou' && !row.isHandled && !row.thread.isBulk && !isArchivedView;

  const bodyTypo = resolveRoleTypography(ink, 'body', isUnread ? 600 : 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  // Use shared computeRowSurface so Noir/Terminal invert, Riso uses orange openBlock, Neubrutal uses loud openRow, and Editorial draws 3px accent bar (UX-048).
  const surface = computeRowSurface(ink, {
    open: isOpen,
    hovering: !isOpen && hovering,
    radius: ink.radius.control,
    openFill: ink.paper,
    ruled: true,
  });
  const rowStyle: React.CSSProperties = !isOpen && isSelected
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

  // Build tooltip summarizing state marks
  const markDescriptions: string[] = [];
  if (hasDraft) markDescriptions.push('Reply drafted');
  if (scheduled) markDescriptions.push('Scheduled reply');
  if (row.thread.isReplied) markDescriptions.push('Replied');
  if (row.link) markDescriptions.push(row.link.done ? 'Task done' : 'Linked task');
  if (row.thread.hasAttachments) markDescriptions.push('Has attachments');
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
        gap: SPACE.hair,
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

      {/* First line: Sender + state marks/account dot/time (replaced cleanly on hover by actions!) */}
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
            <IconButton
              icon={
                isArchivedView ? (
                  <InboxIcon size={14} strokeWidth={1.85} />
                ) : (
                  'archivebox'
                )
              }
              label={isArchivedView ? 'Move to inbox' : 'Archive'}
              help={isArchivedView ? 'Move to inbox' : 'Archive, E'}
              glyph={surface.foregroundOverride}
              onClick={(e) => {
                e.stopPropagation();
                onArchive();
              }}
            />
          </div>
        ) : (
          <div
            style={{
              display: 'inline-flex',
              alignItems: 'center',
              gap: 5,
              flexShrink: 0,
            }}
          >
            {/* State marks beside the time */}
            {hasDraft && (
              <MailIcon
                icon="pencil.line"
                size={ICON_SIZE.inline}
                color={rgbaToCss(secondaryFg)}
              />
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

            {/* 6px Account dot when >1 account & unfiltered */}
            {showAccountDot && (
              <Dot
                color={accountDot(ink, row.account.colorIndex)}
                size={6}
              />
            )}

            {/* Timestamp (never accent!) */}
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

      {/* Second line: respects Settings › Mail › Second line (always visible for Snoozed Wake now / Waiting) */}
      {(showSecondLine || isSnoozedView || (section === 'waiting' && followUp)) && (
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
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(secondaryFg),
              display: '-webkit-box',
              WebkitLineClamp: 2,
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
            {deadline && section !== 'waiting' && (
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
            {section === 'waiting' && followUp ? (
              <>
                <span style={{ fontWeight: 600, color: rgbaToCss(primaryFg) }}>
                  No reply yet.{' '}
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

      {/* Waiting follow-up inline actions (Nudge / Done waiting) */}
      {section === 'waiting' && followUp && (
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
            help="Clear follow-up reminder"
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
  const [hovering, setHovering] = useState(false);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <button
      type="button"
      role="menuitem"
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        gap: SPACE.m,
        width: '100%',
        minHeight: HEIGHT.compact,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        lineHeight: noteTypo.lineHeightCss,
        cursor: 'pointer',
        textAlign: 'left',
      }}
    >
      <span>{label}</span>
      {shortcut && <KeyCap text={shortcut} />}
    </button>
  );
}
