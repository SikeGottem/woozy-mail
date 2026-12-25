// Responsive 2-pane / 3-pane MailScreen with draggable PaneResizeHandle dividers, pinned ToastStack, dedicated clean email Ctrl+P print, list-anchored Snooze/FollowUp without marking read, and unified macOS-parity single-key shortcuts (`j`/`k`/`Enter`/`e`/`r`/`a`/`c`/`s`/`u`/`h`/`t`/`b`/`w`/`f`/`n`/`/`/`Esc`).
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  PaneMath,
  PaneResizeHandle,
  ToastStack,
  type ToastItem as UiToastItem,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { ROOT_LAYOUT } from '../../theme/types';
import type { InboxRow } from '../../types/models';
import { WIDE_ROOM_BREAKPOINT } from '../../utils/paneMath';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import { buildForwardPrefill } from '../compose/composeHelpers';
import { getV14Prefs, type AIHealthAlert } from '../compose/v14WritingBridge';
import { getShownQuotedMessageIds } from './EmailHtmlFrame';
import { InboxPane, type VisibleInbox } from './InboxPane';
import { MailLabelPicker } from './MailLabelPicker';
import { is24HourClock, isRowNeedsYou } from './mailHelpers';
import { buildPrintableEmailHtml, printEmailDocument } from './printEmail';
import {
  FollowUpFloatingMenu,
  ReadingPane,
  SnoozeFloatingMenu,
} from './ReadingPane';
import { TodayStrip } from './TodayStrip';

export interface MailScreenProps {
  /** Use the same window breakpoint as the rail, even when hiding it gives the list more room. */
  readonly compact?: boolean;
  /** Optional override for container width (useful in snapshots/tests). */
  readonly initialWidth?: number;
  /** Optional custom draft/reply pane renderer passed through to ReadingPane. */
  readonly renderDraftPane?: (row: InboxRow) => React.ReactNode;
  /** Optional override to hide ToastStack if parent shell already renders a global ToastStack. */
  readonly showToasts?: boolean;
  /** Optional v0.14 AI health alert override (Phase 4 forward compat). */
  readonly aiHealthAlert?: AIHealthAlert | null;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

const COMPACT_ROOM_BREAKPOINT = ROOT_LAYOUT.compactBreakpoint - 68; // 692px room width

export function MailScreen({
  compact,
  initialWidth,
  renderDraftPane,
  showToasts = true,
  aiHealthAlert,
  className,
  style,
}: MailScreenProps): React.ReactElement {
  const app = useApp();
  const {
    mailRows,
    archivedRows,
    snoozedRows,
    remoteSearchRows,
    mailFilter,
    searchQuery,
    searchOpen,
    setSearchOpen,
    followUps,
    openThreadKey,
    openThreadDetail,
    selectedMailKey,
    setSelectedMailKey,
    activeReadingPane,
    setActiveReadingPane,
    selectThread,
    closeThread,
    archiveThread,
    unarchiveThread,
    toggleStarred,
    markThreadRead,
    markThreadUnread,
    toggleHandled,
    snoozeThread,
    setFollowUp,
    clearFollowUp,
    startReply,
    closeReplyPane,
    openCompose,
    preferences,
    updatePreferences,
    remoteImagesLoadedByThread,
    plainTextByThread,
    paneWidths,
    setPaneWidth,
    resetPaneWidth,
    visibleToasts,
    hasUndoableToast,
    triggerToastAction,
    triggerToastExtra,
    undoNewestToast,
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    composeOpen,
    ftueOpen,
    linkWarning,
    setLinkWarning,
    userLabelRows,
    labelPickerThreadKey,
    labelPickerAnchorRect,
    openLabelPicker,
    closeLabelPicker,
  } = app;

  const v14Prefs = getV14Prefs(preferences);
  const promoAutoFold = v14Prefs.promoAutoFold ?? true;

  const containerRef = useRef<HTMLDivElement | null>(null);
  const [roomWidth, setRoomWidth] = useState<number>(() => {
    if (initialWidth !== undefined) return initialWidth;
    if (typeof window !== 'undefined' && window.innerWidth > 0) {
      return Math.max(360, window.innerWidth - 68);
    }
    return 1252;
  });
  const [snoozeMenuOpen, setSnoozeMenuOpen] = useState(false);
  const [followUpMenuOpen, setFollowUpMenuOpen] = useState(false);
  // List-level Snooze/FollowUp target (when triggered via B/W without opening/marking-read the thread!)
  const [listActionPopover, setListActionPopover] = useState<{
    kind: 'snooze' | 'followup';
    threadKey: string;
  } | null>(null);
  const [searchFocusTrigger, setSearchFocusTrigger] = useState(0);

  useEffect(() => {
    if (initialWidth !== undefined) {
      setRoomWidth(initialWidth);
      return;
    }
    const el = containerRef.current;
    if (!el) return;
    const measure = (): void => {
      if (el.clientWidth > 0) setRoomWidth(el.clientWidth);
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const obs = new ResizeObserver(() => measure());
    obs.observe(el);
    return () => obs.disconnect();
  }, [initialWidth]);

  const isCompact = compact ?? (roomWidth < COMPACT_ROOM_BREAKPOINT);
  const isWide = roomWidth >= WIDE_ROOM_BREAKPOINT;
  const showTodayStrip = isWide && preferences.todayBesideMail;

  const openRow = useMemo(() => {
    if (!openThreadKey) return null;
    const direct =
      mailRows.find((r) => r.id === openThreadKey) ??
      snoozedRows.find((r) => r.id === openThreadKey) ??
      archivedRows.find((r) => r.id === openThreadKey) ??
      remoteSearchRows?.find((r) => r.id === openThreadKey) ??
      (openThreadDetail?.row.id === openThreadKey ? openThreadDetail.row : null);
    if (direct) return direct;
    for (const rows of Object.values(userLabelRows)) {
      const hit = rows.find((r) => r.id === openThreadKey);
      if (hit) return hit;
    }
    return null;
  }, [openThreadKey, mailRows, snoozedRows, archivedRows, remoteSearchRows, openThreadDetail, userLabelRows]);

  const hasEventSuggestion = Boolean(openRow && !openRow.event && openRow.brief?.event);

  // Compute clamped pane widths from PaneMath
  const layoutWidths = useMemo(() => {
    if (isWide) {
      const { list, strip } = PaneMath.wideMail(
        roomWidth,
        paneWidths.mailListWide,
        paneWidths.todayStrip,
        hasEventSuggestion,
        showTodayStrip
      );
      const listRange = PaneMath.range('mailListWide', roomWidth, { others: strip });
      const stripRange = PaneMath.range('todayStrip', roomWidth, {
        others: PaneMath.floor('mailListWide'),
      });
      return { list, strip, listRange, stripRange };
    }
    const list = PaneMath.width('mailList', roomWidth, paneWidths.mailList);
    const listRange = PaneMath.range('mailList', roomWidth);
    const stripRange = PaneMath.range('todayStrip', roomWidth);
    return { list, strip: 0, listRange, stripRange };
  }, [
    isWide,
    roomWidth,
    paneWidths.mailList,
    paneWidths.mailListWide,
    paneWidths.todayStrip,
    hasEventSuggestion,
    showTodayStrip,
  ]);

  const [inbox, setInbox] = useState<VisibleInbox>({ rows: [], scope: null, searching: false });
  const orderedRows = inbox.rows;
  const selectedRow = selectedMailKey ? orderedRows.find((r) => r.id === selectedMailKey) : undefined;
  const nextUnread = useMemo(() => {
    const start = openThreadKey ? orderedRows.findIndex((r) => r.id === openThreadKey) + 1 : 0;
    for (let offset = 0; offset < orderedRows.length; offset++) {
      const row = orderedRows[(start + offset) % orderedRows.length];
      if (row.id === openThreadKey || !row.thread.isUnread) continue;
      if (inbox.scope || (!row.thread.isReplied && isRowNeedsYou(row, { promoAutoFold }))) return row;
    }
    return null;
  }, [orderedRows, openThreadKey, inbox.scope, promoAutoFold]);

  const findRowByKey = useCallback(
    (key: string): InboxRow | null => {
      const direct =
        orderedRows.find((r) => r.id === key) ??
        mailRows.find((r) => r.id === key) ??
        snoozedRows.find((r) => r.id === key) ??
        archivedRows.find((r) => r.id === key) ??
        remoteSearchRows?.find((r) => r.id === key) ??
        (openThreadDetail?.row.id === key ? openThreadDetail.row : null);
      if (direct) return direct;
      for (const rows of Object.values(userLabelRows)) {
        const hit = rows.find((r) => r.id === key);
        if (hit) return hit;
      }
      return null;
    },
    [orderedRows, mailRows, snoozedRows, archivedRows, remoteSearchRows, openThreadDetail, userLabelRows]
  );

  const isArchivedKey = useCallback(
    (key: string): boolean =>
      !mailRows.some((r) => r.id === key) && archivedRows.some((r) => r.id === key),
    [mailRows, archivedRows]
  );

  const openNextNeeding = useCallback(() => {
    if (nextUnread) void selectThread(nextUnread.id);
  }, [nextUnread, selectThread]);

  // Clean Ctrl+P print handler (overrides App.tsx shell print & respects !composeOpen guard!)
  useEffect(() => {
    const onPrintShortcut = (event: KeyboardEvent): void => {
      if (event.defaultPrevented || isImeComposing(event)) return;
      if (
        composeOpen ||
        settingsOpen ||
        commandBarOpen ||
        shortcutsOpen ||
        accountsModalOpen ||
        ftueOpen
      ) {
        return;
      }
      const mod = event.ctrlKey || event.metaKey;
      if (!mod || event.altKey || event.shiftKey || event.key.toLowerCase() !== 'p') return;
      if (!openRow) return;

      event.preventDefault();
      event.stopPropagation();
      const plain = plainTextByThread[openRow.id] ?? preferences.plainTextFirst;
      const allowWeb =
        !plain &&
        (preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[openRow.id]));
      const messagesHtml =
        openThreadDetail?.row.id === openRow.id ? openThreadDetail.messagesHtml : {};
      const html = buildPrintableEmailHtml(openRow, messagesHtml, {
        plainText: plain,
        showQuotedByMsgId: getShownQuotedMessageIds(),
        allowWebPictures: allowWeb,
        is24Hour: is24HourClock(preferences),
      });
      void printEmailDocument(html, openRow.thread.subject);
    };
    window.addEventListener('keydown', onPrintShortcut, true);
    return () => window.removeEventListener('keydown', onPrintShortcut, true);
  }, [
    composeOpen,
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    ftueOpen,
    openRow,
    openThreadDetail,
    plainTextByThread,
    remoteImagesLoadedByThread,
    preferences,
  ]);

  // Unified Mail keyboard handler (`J`/`K`/`Enter`/`E`/`R`/`A`/`C`/`S`/`U`/`H`/`T`/`B`/`W`/`F`/`N`/`/`/`Esc`)
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.defaultPrevented || isImeComposing(event)) return;
      if (
        settingsOpen ||
        commandBarOpen ||
        shortcutsOpen ||
        accountsModalOpen ||
        composeOpen ||
        ftueOpen
      ) {
        return;
      }

      const typing = isTypingTarget(event.target);
      const mod = event.ctrlKey || event.metaKey;

      // Ctrl+Z Undo (stops propagation so App.tsx never double-undoes!)
      if (mod && !event.altKey && !event.shiftKey && event.key.toLowerCase() === 'z') {
        if (!typing && hasUndoableToast) {
          event.preventDefault();
          event.stopPropagation();
          undoNewestToast();
        }
        return;
      }

      if (mod || event.altKey) return;

      if (event.key === 'Escape') {
        if (linkWarning) {
          event.preventDefault();
          setLinkWarning(null);
          return;
        }
        if (labelPickerThreadKey) {
          event.preventDefault();
          closeLabelPicker();
          return;
        }
        if (listActionPopover) {
          event.preventDefault();
          setListActionPopover(null);
          return;
        }
        if (snoozeMenuOpen) {
          event.preventDefault();
          setSnoozeMenuOpen(false);
          return;
        }
        if (followUpMenuOpen) {
          event.preventDefault();
          setFollowUpMenuOpen(false);
          return;
        }
        if (activeReadingPane === 'draft') {
          event.preventDefault();
          void closeReplyPane(false);
          return;
        }
        if (activeReadingPane === 'task') {
          event.preventDefault();
          setActiveReadingPane('none');
          return;
        }
        if (searchOpen && !searchQuery.trim()) {
          event.preventDefault();
          setSearchOpen(false);
          return;
        }
        if (openThreadKey) {
          event.preventDefault();
          closeThread();
        }
        return;
      }

      if (typing) return;

      const lower = event.key.toLowerCase();

      if (labelPickerThreadKey) {
        if (lower === 'l') {
          event.preventDefault();
          closeLabelPicker();
        }
        return;
      }

      if (event.key === '/' && !event.shiftKey) {
        event.preventDefault();
        if (isCompact && openThreadKey && activeReadingPane === 'none') closeThread();
        if (isCompact && activeReadingPane !== 'none') return;
        setSearchOpen(true);
        setSearchFocusTrigger((t) => t + 1);
        return;
      }

      if (lower === 'c' && !event.shiftKey && activeReadingPane === 'none') {
        event.preventDefault();
        openCompose();
        return;
      }

      if (lower === 'n' && !event.shiftKey && activeReadingPane === 'none') {
        event.preventDefault();
        openNextNeeding();
        return;
      }

      if (activeReadingPane !== 'none') return;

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
        if (nextRow) {
          setSelectedMailKey(nextRow.id);
          if (openThreadKey !== null) {
            void selectThread(nextRow.id);
          }
        }
        return;
      }

      if (event.key === 'Enter' && !openThreadKey) {
        const targetEl = event.target as HTMLElement | null;
        if (
          typeof targetEl?.closest === 'function' &&
          targetEl.closest(
            'button, a, [role="button"], [role="tab"], [role="radio"], [role="menuitem"], [role="option"], [role="switch"]'
          )
        ) {
          return;
        }
        const targetKey = selectedRow?.id ?? (!isCompact && !inbox.scope ? nextUnread?.id : null) ?? orderedRows[0]?.id;
        if (targetKey) {
          event.preventDefault();
          void selectThread(targetKey);
        }
        return;
      }

      const targetKey = openThreadKey ?? selectedRow?.id;
      if (!targetKey) return;
      const targetRow = findRowByKey(targetKey);

      switch (lower) {
        case 'e':
          event.preventDefault();
          // Found by "Anything left?" in Sent: there is nothing in the inbox to archive.
          if (mailFilter === 'left' && !mailRows.some((r) => r.id === targetKey)) break;
          if (isArchivedKey(targetKey)) void unarchiveThread(targetKey);
          else void archiveThread(targetKey);
          break;
        case 'r':
          event.preventDefault();
          if (openThreadKey === targetKey) {
            startReply(targetKey);
          } else {
            void selectThread(targetKey).then(() => startReply(targetKey));
          }
          break;
        case 'a':
          event.preventDefault();
          if (openThreadKey === targetKey) {
            startReply(targetKey, { replyAll: true });
          } else {
            void selectThread(targetKey).then(() => startReply(targetKey, { replyAll: true }));
          }
          break;
        case 's':
          event.preventDefault();
          void toggleStarred(targetKey);
          break;
        case 'u':
          event.preventDefault();
          if (targetRow?.thread.isUnread) {
            void markThreadRead(targetKey);
          } else {
            void markThreadUnread(targetKey);
          }
          break;
        case 'h':
          event.preventDefault();
          void toggleHandled(targetKey);
          break;
        case 't':
          event.preventDefault();
          if (openThreadKey === targetKey) {
            setActiveReadingPane('task');
          } else {
            void selectThread(targetKey).then(() => setActiveReadingPane('task'));
          }
          break;
        case 'b':
          event.preventDefault();
          setFollowUpMenuOpen(false);
          if (openThreadKey === targetKey) {
            setListActionPopover(null);
            setSnoozeMenuOpen((v) => !v);
          } else {
            // Open Snooze menu directly without force-opening or marking unread mail as read!
            setSnoozeMenuOpen(false);
            setListActionPopover((prev) =>
              prev?.kind === 'snooze' && prev.threadKey === targetKey
                ? null
                : { kind: 'snooze', threadKey: targetKey }
            );
          }
          break;
        case 'w':
          event.preventDefault();
          setSnoozeMenuOpen(false);
          if (openThreadKey === targetKey) {
            setListActionPopover(null);
            setFollowUpMenuOpen((v) => !v);
          } else {
            // Open Follow-Up menu directly without force-opening or marking unread mail as read!
            setFollowUpMenuOpen(false);
            setListActionPopover((prev) =>
              prev?.kind === 'followup' && prev.threadKey === targetKey
                ? null
                : { kind: 'followup', threadKey: targetKey }
            );
          }
          break;
        case 'l': {
          event.preventDefault();
          setSnoozeMenuOpen(false);
          setFollowUpMenuOpen(false);
          setListActionPopover(null);
          if (labelPickerThreadKey === targetKey) {
            closeLabelPicker();
          } else {
            let rect: DOMRect | null = null;
            if (typeof document !== 'undefined') {
              const anchorEl =
                openThreadKey === targetKey
                  ? document.querySelector('[data-testid="toolbar-labels-btn"]')
                  : Array.from(document.querySelectorAll('[data-testid]')).find(
                      (el) => el.getAttribute('data-testid') === `inbox-row-${targetKey}`
                    ) ?? null;
              rect = anchorEl ? anchorEl.getBoundingClientRect() : null;
            }
            openLabelPicker(targetKey, rect);
          }
          break;
        }
        case 'f': {
          event.preventDefault();
          if (targetRow) {
            openCompose(buildForwardPrefill(targetRow));
          }
          break;
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    composeOpen,
    ftueOpen,
    hasUndoableToast,
    undoNewestToast,
    linkWarning,
    setLinkWarning,
    labelPickerThreadKey,
    openLabelPicker,
    closeLabelPicker,
    listActionPopover,
    snoozeMenuOpen,
    followUpMenuOpen,
    activeReadingPane,
    closeReplyPane,
    setActiveReadingPane,
    searchOpen,
    searchQuery,
    setSearchOpen,
    openThreadKey,
    closeThread,
    isCompact,
    openNextNeeding,
    orderedRows,
    inbox.scope,
    mailFilter,
    mailRows,
    nextUnread,
    selectedRow,
    selectedMailKey,
    setSelectedMailKey,
    selectThread,
    findRowByKey,
    isArchivedKey,
    archiveThread,
    unarchiveThread,
    startReply,
    toggleStarred,
    markThreadRead,
    markThreadUnread,
    toggleHandled,
    openCompose,
  ]);

  const uiToasts: UiToastItem[] = useMemo(
    () =>
      visibleToasts
        .slice()
        .reverse()
        .map((t) => ({
          id: String(t.id),
          text: t.text,
          action: t.action,
          extra: t.extra,
          countdownMs: t.countdown ? t.durationMs : undefined,
          onAction: t.action ? () => triggerToastAction(t.id) : undefined,
          onExtra: t.extra ? () => triggerToastExtra(t.id) : undefined,
        })),
    [visibleToasts, triggerToastAction, triggerToastExtra]
  );

  const renderListActionOverlay = (): React.ReactNode => {
    if (!listActionPopover) return null;
    const targetKey = listActionPopover.threadKey;
    const now = new Date();
    return (
      <div
        data-testid="list-action-popover-backdrop"
        onMouseDown={(e) => {
          if (e.target === e.currentTarget) setListActionPopover(null);
        }}
        style={{
          position: 'fixed',
          inset: 0,
          zIndex: 130,
        }}
      >
        <div
          style={{
            position: 'fixed',
            left: Math.min(layoutWidths.list + 16, Math.max(24, roomWidth - 310)),
            top: 96,
          }}
        >
          {listActionPopover.kind === 'snooze' ? (
            <SnoozeFloatingMenu
              now={now}
              preferences={preferences}
              onClose={() => setListActionPopover(null)}
              onPick={(iso) => {
                setListActionPopover(null);
                void snoozeThread(targetKey, iso);
              }}
            />
          ) : (
            <FollowUpFloatingMenu
              now={now}
              hasActive={Boolean(followUps[targetKey])}
              onClear={() => {
                setListActionPopover(null);
                void clearFollowUp(targetKey);
              }}
              onClose={() => setListActionPopover(null)}
              onPick={(iso) => {
                setListActionPopover(null);
                void setFollowUp(targetKey, iso);
              }}
            />
          )}
        </div>
      </div>
    );
  };

  const gap = ROOT_LAYOUT.sheetGap; // 8px

  if (isCompact) {
    return (
      <div
        ref={containerRef}
        data-testid="mail-screen"
        data-layout-mode="compact"
        className={className}
        style={{
          position: 'relative',
          display: 'flex',
          width: '100%',
          height: '100%',
          minWidth: 0,
          overflow: 'hidden',
          paddingTop: gap,
          paddingRight: gap,
          paddingBottom: gap,
          paddingLeft: openThreadKey ? gap : 0,
          ...style,
        }}
      >
        {openThreadKey && (
          <div style={{ position: 'relative', flex: 1, minWidth: 0, height: '100%' }}>
            <ReadingPane
              compact
              inbox={inbox}
              nextUnread={nextUnread}
              hostsLabelPicker={false}
              snoozeMenuOpen={snoozeMenuOpen}
              onSnoozeMenuOpenChange={setSnoozeMenuOpen}
              followUpMenuOpen={followUpMenuOpen}
              onFollowUpMenuOpenChange={setFollowUpMenuOpen}
              renderDraftPane={renderDraftPane}
            />
            {showToasts && <ToastStack toasts={uiToasts} maxVisible={1} />}
          </div>
        )}
        {/* Retain the list's exact ordering, filters and scroll position behind the compact reader. */}
        <div hidden={Boolean(openThreadKey)} style={{ position: 'relative', flex: 1, minWidth: 0, height: '100%' }}>
          <InboxPane
            onVisibleInboxChange={setInbox}
            todayStripShown={false}
            width={roomWidth - gap}
            enableKeyboardNav={false}
            searchFocusTrigger={searchFocusTrigger}
            aiHealthAlert={aiHealthAlert}
            onRequestSnooze={(key) => setListActionPopover({ kind: 'snooze', threadKey: key })}
            onRequestFollowUp={(key) => setListActionPopover({ kind: 'followup', threadKey: key })}
          />
          {!openThreadKey && showToasts && <ToastStack toasts={uiToasts} maxVisible={1} />}
        </div>
        {renderListActionOverlay()}
        <MailLabelPicker
          row={labelPickerThreadKey ? findRowByKey(labelPickerThreadKey) : null}
          anchorRect={labelPickerAnchorRect}
          onClose={closeLabelPicker}
        />
      </div>
    );
  }

  const listBoundary = isWide ? 'mailListWide' : 'mailList';

  return (
    <div
      ref={containerRef}
      data-testid="mail-screen"
      data-layout-mode={showTodayStrip ? 'three-pane' : 'two-pane'}
      className={className}
      style={{
        position: 'relative',
        display: 'flex',
        width: '100%',
        height: '100%',
        minWidth: 0,
        overflow: 'hidden',
        paddingTop: gap,
        paddingRight: gap,
        paddingBottom: gap,
        ...style,
      }}
    >
      {/* Pane 1: Inbox Column (on window ground) */}
      <div
        style={{
          width: layoutWidths.list,
          flexShrink: 0,
          height: '100%',
          minWidth: 0,
        }}
      >
        <InboxPane
          onVisibleInboxChange={setInbox}
          todayStripShown={showTodayStrip}
          width={layoutWidths.list}
          enableKeyboardNav={false}
          searchFocusTrigger={searchFocusTrigger}
          aiHealthAlert={aiHealthAlert}
          onRequestSnooze={(key) => {
            if (openThreadKey === key) {
              setSnoozeMenuOpen(true);
            } else {
              setListActionPopover({ kind: 'snooze', threadKey: key });
            }
          }}
          onRequestFollowUp={(key) => {
            if (openThreadKey === key) {
              setFollowUpMenuOpen(true);
            } else {
              setListActionPopover({ kind: 'followup', threadKey: key });
            }
          }}
        />
      </div>

      {/* Divider 1: Inbox | Reading Pane */}
      <PaneResizeHandle
        boundary={listBoundary}
        current={layoutWidths.list}
        min={layoutWidths.listRange.min}
        max={layoutWidths.listRange.max}
        topOffset={0}
        onResize={(w) => setPaneWidth(listBoundary, w, false)}
        onResizeEnd={(w) => setPaneWidth(listBoundary, w, true)}
        onReset={() => resetPaneWidth(listBoundary)}
      />

      {/* Pane 2: Reading Pane Sheet */}
      <div
        style={{
          position: 'relative',
          flex: 1,
          minWidth: 0,
          height: '100%',
        }}
      >
        <ReadingPane
          compact={false}
          inbox={inbox}
          nextUnread={nextUnread}
          hostsLabelPicker={false}
          snoozeMenuOpen={snoozeMenuOpen}
          onSnoozeMenuOpenChange={setSnoozeMenuOpen}
          followUpMenuOpen={followUpMenuOpen}
          onFollowUpMenuOpenChange={setFollowUpMenuOpen}
          showTodayToggle={isWide && !showTodayStrip}
          onShowToday={() => void updatePreferences({ todayBesideMail: true })}
          renderDraftPane={renderDraftPane}
        />
        {showToasts && <ToastStack toasts={uiToasts} maxVisible={1} />}
      </div>

      {/* Divider 2 & Pane 3: Collapsible Today Strip Sheet (Wide 3-pane mode) */}
      {showTodayStrip && (
        <>
          <PaneResizeHandle
            boundary="todayStrip"
            current={layoutWidths.strip}
            min={layoutWidths.stripRange.min}
            max={layoutWidths.stripRange.max}
            direction={-1}
            topOffset={0}
            onResize={(w) => setPaneWidth('todayStrip', w, false)}
            onResizeEnd={(w) => setPaneWidth('todayStrip', w, true)}
            onReset={() => resetPaneWidth('todayStrip')}
          />
          <div
            style={{
              width: layoutWidths.strip,
              flexShrink: 0,
              height: '100%',
              minWidth: 0,
            }}
          >
            <TodayStrip
              onCollapse={() => void updatePreferences({ todayBesideMail: false })}
            />
          </div>
        </>
      )}

      {renderListActionOverlay()}
      <MailLabelPicker
        row={labelPickerThreadKey ? findRowByKey(labelPickerThreadKey) : null}
        anchorRect={labelPickerAnchorRect}
        onClose={closeLabelPicker}
      />
    </div>
  );
}
