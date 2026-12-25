// Mail Reading Pane sheet: sticky glass toolbar with Follow-Up & Print Email, 60s live clock, fresh-brief guard & stale re-scan, Promo Auto-Fold guardrail, Cross-Thread Context strip, Invite RSVP card, canonical WaitingReplyCard & ScheduledReplyLine, post-reply NextLine & DonePrompt, auto-scroll on long threads, hardened LinkSafety IPC interception, sandboxed HTML messages, attachments, and keyboard-navigable Snooze/FollowUp menus.
import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import {
  CalendarPlus,
  CheckCheck,
  Download,
  ExternalLink,
  Inbox as InboxIcon,
  Layers,
  PanelRightOpen,
  Search,
  Printer,
  Send,
  ShieldAlert,
} from 'lucide-react';
import {
  BoxField,
  Chip,
  Dot,
  Dropdown,
  FloatingCard,
  GlassIconButton,
  IconButton,
  InfoCard,
  KeyCap,
  LineField,
  MailButton,
  MailIcon,
  ProgressDot,
  TextButton,
  Tick,
  ToolButton,
  ToolGroup,
  type MenuOption,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import {
  accountDot,
  boxEdge,
  boxEdgeWidth,
  deadlineToneColor,
  doneMark,
  projectDot,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type {
  BriefEvent,
  InboxRow,
  Invitation,
  InviteAnswer,
  MailAttachment,
  TaskPriority,
  SanitizedMessageHtml,
} from '../../types/models';
import { formatIsoDate, mentionsAttachment, parseIsoDate } from '../../utils/dateParser';
import { keepUnchangedByKey } from '../../utils/keepUnchanged';
import { buildForwardPrefill } from '../compose/composeHelpers';
import { getV14Prefs } from '../compose/v14WritingBridge';
import { ScheduledReplyLine, WaitingReplyCard } from '../compose/WaitingReplyCard';
import { EmailHtmlFrame, getShownQuotedMessageIds } from './EmailHtmlFrame';
import { findLinkWarningForClickedUrl } from './linkSafety';
import type { VisibleInbox } from './InboxPane';
import { MailLabelPicker } from './MailLabelPicker';
import { MailLabelBar } from './MailLabelPill';
import {
  briefEventToRange,
  checkCalendarConflict,
  computeFollowUpPresets,
  computeSnoozePresets,
  extractUnsubscribeInfo,
  findCrossThreadRelated,
  firstSentence,
  formatBriefEventWhen,
  formatDeadlineInfo,
  formatFileSize,
  formatFullTime,
  formatRowTime,
  formatInvitationWhen,
  formatSnoozeUntil,
  getFreshBrief,
  getSmartLabelMeta,
  getWoozyPlatformApi,
  is24HourClock,
  isBriefStale,
  isPromoAutoFoldedRow,
  isRowNeedsYou,
  openExternalUrlSafely,
  rowPrimaryAddress,
} from './mailHelpers';
import {
  buildPrintableEmailHtml,
  printEmailDocument,
  saveEmailAsPdfDocument,
} from './printEmail';

export interface ReadingPaneProps {
  /** Project the sidebar's order, never a second unfiltered search of the mailbox. */
  readonly inbox?: VisibleInbox;
  readonly nextUnread?: InboxRow | null;
  /** Compact single-pane mode shows a leading back chevron instead of a trailing close circle. */
  readonly compact?: boolean;
  /** Controlled snooze menu open state from MailScreen (e.g. triggered via `B` shortcut). */
  readonly snoozeMenuOpen?: boolean;
  readonly onSnoozeMenuOpenChange?: (open: boolean) => void;
  /** Controlled follow-up reminder menu open state from MailScreen (triggered via `W` shortcut). */
  readonly followUpMenuOpen?: boolean;
  readonly onFollowUpMenuOpenChange?: (open: boolean) => void;
  /** Optional button to reveal TodayStrip when collapsed in wide mode. */
  readonly showTodayToggle?: boolean;
  readonly onShowToday?: () => void;
  /** Optional custom slot if a dedicated compose/reply pane is supplied by the shell. */
  readonly renderDraftPane?: (row: InboxRow) => React.ReactNode;
  /** Optional key of thread currently being predrafted in background (Phase 4 compat). */
  readonly predraftingKey?: string | null;
  /** Whether ReadingPane itself mounts the portalled MailLabelPicker (MailScreen passes false to host a single shared picker). */
  readonly hostsLabelPicker?: boolean;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

const READING_COLUMN_MAX = 720;
const PRIORITY_OPTIONS: readonly MenuOption[] = [
  { value: 'critical', label: 'Critical' },
  { value: 'high', label: 'High' },
  { value: 'medium', label: 'Medium' },
  { value: 'low', label: 'Low' },
];

const QUICK_ADJUSTMENTS = ['Shorter', 'More formal', 'Friendlier'] as const;

const RSVP_TOAST_WORDS: Record<InviteAnswer, string> = {
  accepted: 'Answered Yes',
  tentative: 'Answered Maybe',
  declined: 'Answered No',
};

export function ReadingPane({
  inbox,
  nextUnread,
  compact = false,
  snoozeMenuOpen: controlledSnoozeOpen,
  onSnoozeMenuOpenChange,
  followUpMenuOpen: controlledFollowUpOpen,
  onFollowUpMenuOpenChange,
  showTodayToggle = false,
  onShowToday,
  renderDraftPane,
  predraftingKey = null,
  hostsLabelPicker = true,
  className,
  style,
}: ReadingPaneProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const {
    bridge,
    accounts,
    mailRows,
    snoozedRows,
    archivedRows,
    remoteSearchRows,
    needsYouCount,
    openThreadKey,
    openThreadDetail,
    loadingThread,
    closeThread,
    selectThread,
    archiveThread,
    unarchiveThread,
    markThreadUnread,
    markThreadRead,
    toggleStarred,
    toggleHandled,
    snoozeThread,
    setFollowUp,
    clearFollowUp,
    setSenderRule,
    followUps,
    makeTaskFromThread,
    completeLinkedTask,
    undoLinkedTask,
    setActivePlace,
    setCalendarAnchorDate,
    refreshCalendar,
    refreshTasksAndProjects,
    parkedDrafts,
    predrafts,
    scheduledSends,
    activeReadingPane,
    setActiveReadingPane,
    donePromptThreadKey,
    dismissDonePrompt,
    replyDraft,
    startReply,
    updateReplyDraft,
    generateReplyDraft,
    adjustReplyDraft,
    closeReplyPane,
    sendReply,
    openCompose,
    remoteImagesLoadedByThread,
    loadRemoteImagesForThread,
    plainTextByThread,
    togglePlainTextForThread,
    calendars,
    calendarEvents,
    hiddenCalendarIds,
    createEvent,
    openNewEventForm,
    openEventInCalendar,
    projects,
    updateTask,
    preferences,
    engineStatus,
    isBootstrapping,
    setAccountsModalOpen,
    openFtue,
    linkWarning,
    setLinkWarning,
    pushToast,
    labelPickerThreadKey,
    labelPickerAnchorRect,
    openLabelPicker,
    closeLabelPicker,
    getSuggestedLabelsForRow,
    acceptSuggestedLabel,
    dismissSuggestedLabel,
  } = app;

  const is24 = is24HourClock(preferences);
  const v14Prefs = getV14Prefs(preferences);
  const promoAutoFold = v14Prefs.promoAutoFold ?? true;
  const smartAutoSort = v14Prefs.smartAutoSort ?? true;

  const rootRef = useRef<HTMLDivElement | null>(null);
  const scrollContainerRef = useRef<HTMLDivElement | null>(null);
  const newestMessageRef = useRef<HTMLElement | null>(null);
  const moreMenuRef = useRef<HTMLDivElement | null>(null);
  const snoozeWrapRef = useRef<HTMLDivElement | null>(null);
  const followUpWrapRef = useRef<HTMLDivElement | null>(null);
  const labelsWrapRef = useRef<HTMLDivElement | null>(null);

  const [paneWidth, setPaneWidth] = useState(760);
  const [now, setNow] = useState<Date>(() => new Date());
  const [internalSnoozeOpen, setInternalSnoozeOpen] = useState(false);
  const [internalFollowUpOpen, setInternalFollowUpOpen] = useState(false);
  const [moreMenuOpen, setMoreMenuOpen] = useState(false);
  const [hoverUrlLine, setHoverUrlLine] = useState<string | null>(null);
  const [unfoldedMessages, setUnfoldedMessages] = useState<Record<string, boolean>>({});
  const [addedEventByThread, setAddedEventByThread] = useState<Record<string, string>>({});
  const [addingCalendarEvent, setAddingCalendarEvent] = useState(false);
  const [localDonePromptKey, setLocalDonePromptKey] = useState<string | null>(null);
  const [sentNextThreadKey, setSentNextThreadKey] = useState<string | null>(null);
  const [rsvpStateByThread, setRsvpStateByThread] = useState<
    Record<string, { answer: InviteAnswer | null; sending: InviteAnswer | null }>
  >({});
  const [unsubscribeStage, setUnsubscribeStage] = useState<'idle' | 'confirming' | 'done'>('idle');
  const [rescanningBrief, setRescanningBrief] = useState(false);
  const [busyAttachmentId, setBusyAttachmentId] = useState<string | null>(null);
  const [downloadedAttachments, setDownloadedAttachments] = useState<
    Record<string, { localPath: string; name: string }>
  >({});

  // Live 60-second clock interval so timestamps and snooze presets never go stale while reading
  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  const snoozeOpen = controlledSnoozeOpen ?? internalSnoozeOpen;
  const setSnoozeOpen = useCallback(
    (next: boolean) => {
      setInternalSnoozeOpen(next);
      onSnoozeMenuOpenChange?.(next);
    },
    [onSnoozeMenuOpenChange]
  );

  const followUpOpen = controlledFollowUpOpen ?? internalFollowUpOpen;
  const setFollowUpOpen = useCallback(
    (next: boolean) => {
      setInternalFollowUpOpen(next);
      onFollowUpMenuOpenChange?.(next);
    },
    [onFollowUpMenuOpenChange]
  );

  // Track pane width for responsive gutter and toolbar compact mode
  useEffect(() => {
    const el = rootRef.current;
    if (!el) return;
    const measure = (): void => {
      // Wider than the column and its margins, nothing in the pane depends on the width, so a drag there draws nothing again.
      if (el.clientWidth > 0) {
        setPaneWidth(Math.min(el.clientWidth, READING_COLUMN_MAX + 2 * EDGE.gutter));
      }
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const obs = new ResizeObserver(() => measure());
    obs.observe(el);
    return () => obs.disconnect();
  }, []);

  // Reset per-thread transient UI on thread change
  useEffect(() => {
    setSnoozeOpen(false);
    setFollowUpOpen(false);
    setMoreMenuOpen(false);
    setHoverUrlLine(null);
    setUnfoldedMessages({});
    setUnsubscribeStage('idle');
    setSentNextThreadKey(null);
  }, [openThreadKey, setSnoozeOpen, setFollowUpOpen]);

  // Dismiss popovers on outside click / Esc
  useEffect(() => {
    if (!moreMenuOpen && !snoozeOpen && !followUpOpen) return;
    const onDown = (e: MouseEvent): void => {
      const target = e.target as Node;
      if (moreMenuOpen && moreMenuRef.current && !moreMenuRef.current.contains(target)) {
        setMoreMenuOpen(false);
      }
      if (
        followUpOpen &&
        followUpWrapRef.current &&
        !followUpWrapRef.current.contains(target) &&
        (!moreMenuRef.current || !moreMenuRef.current.contains(target))
      ) {
        setFollowUpOpen(false);
      }
      if (snoozeOpen && snoozeWrapRef.current && !snoozeWrapRef.current.contains(target)) {
        setSnoozeOpen(false);
      }
    };
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        if (moreMenuOpen) setMoreMenuOpen(false);
        if (followUpOpen) setFollowUpOpen(false);
        if (snoozeOpen) setSnoozeOpen(false);
      }
    };
    document.addEventListener('mousedown', onDown);
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('mousedown', onDown);
      document.removeEventListener('keydown', onKey, true);
    };
  }, [moreMenuOpen, snoozeOpen, followUpOpen, setSnoozeOpen, setFollowUpOpen]);

  // Prefer live InboxRow from reactive arrays over potentially older openThreadDetail.row
  const row: InboxRow | null = useMemo(() => {
    if (!openThreadKey) return null;
    const live =
      mailRows.find((r) => r.id === openThreadKey) ??
      snoozedRows.find((r) => r.id === openThreadKey) ??
      archivedRows.find((r) => r.id === openThreadKey) ??
      remoteSearchRows?.find((r) => r.id === openThreadKey) ??
      null;
    if (live) return live;
    if (openThreadDetail?.row.id === openThreadKey) return openThreadDetail.row;
    return null;
  }, [openThreadKey, mailRows, snoozedRows, archivedRows, remoteSearchRows, openThreadDetail]);

  const isArchivedRow = useMemo(
    () => Boolean(row && !mailRows.some((r) => r.id === row.id) && archivedRows.some((r) => r.id === row.id)),
    [row, mailRows, archivedRows]
  );

  const invite: Invitation | null = useMemo(() => {
    if (!row || !openThreadDetail || openThreadDetail.row.id !== row.id) return null;
    return openThreadDetail.invite;
  }, [row, openThreadDetail]);

  // Every sync brings the open thread back as new objects. A message whose HTML is the same keeps the one it had, so a long
  // email is not sanitised and laid out again while it is being read.
  const drawnHtmlRef = useRef<Readonly<Record<string, SanitizedMessageHtml>>>({});
  const messagesHtml = useMemo(() => {
    const latest =
      !row || !openThreadDetail || openThreadDetail.row.id !== row.id
        ? {}
        : openThreadDetail.messagesHtml;
    drawnHtmlRef.current = keepUnchangedByKey(drawnHtmlRef.current, latest);
    return drawnHtmlRef.current;
  }, [row, openThreadDetail]);

  // Intercept zero-JS Electron main-process `email-link-click` & `hover-url` commands (P0 LinkSafety)
  useEffect(() => {
    if (typeof window === 'undefined' || !window.woozy?.onAppCommand) return;
    const htmlFragments = Object.values(messagesHtml)
      .map((m) => m.sanitizedHtml)
      .filter(Boolean);

    const unsub = window.woozy.onAppCommand((rawCmd) => {
      const cmd = rawCmd as { type?: string; url?: string | null };
      if (cmd?.type === 'hover-url') {
        setHoverUrlLine(cmd.url ? cmd.url : null);
      } else if (cmd?.type === 'email-link-click' && typeof cmd.url === 'string' && cmd.url.trim()) {
        const warning = findLinkWarningForClickedUrl(cmd.url, htmlFragments);
        if (warning) {
          setLinkWarning(warning);
        } else {
          void openExternalUrlSafely(cmd.url);
        }
      }
    });
    return unsub;
  }, [messagesHtml, setLinkWarning]);

  // How many messages the thread had when it was opened. A reply landing while it is read goes below: it neither scrolls the
  // pane nor folds what is being read (EmailView.swift, ThreadFold).
  const shownKey = row?.id ?? null;
  const messageCount = row?.thread.messages.length ?? 0;
  const [opened, setOpened] = useState<{ key: string; count: number } | null>(null);
  if (!shownKey && opened) setOpened(null);
  if (shownKey && messageCount > 0 && opened?.key !== shownKey) {
    setOpened({ key: shownKey, count: messageCount });
  }
  const openedCount = opened?.key === shownKey ? opened?.count ?? 0 : messageCount;

  // Each email opens at its top, or a long thread (>= 3 messages) on its newest. Placed before it is painted, once per opening.
  useLayoutEffect(() => {
    const scroller = scrollContainerRef.current;
    if (!scroller) return;
    scroller.scrollTop = 0;
    const newestEl = newestMessageRef.current;
    if (openedCount < 3 || !newestEl) return;
    const relativeTop = newestEl.getBoundingClientRect().top - scroller.getBoundingClientRect().top;
    if (scroller.clientHeight > 0 && relativeTop > scroller.clientHeight - 160) {
      scroller.scrollTop = Math.max(0, relativeTop - 24);
    }
  }, [shownKey, openedCount]);

  const scheduledForThread = useMemo(
    () => (row ? scheduledSends.find((s) => s.threadKey === row.id) ?? null : null),
    [row, scheduledSends]
  );

  // Cross-Thread Context strip: related prior threads with the same primary sender
  const relatedThreads = useMemo(() => {
    if (!row) return [];
    return findCrossThreadRelated(row, [...mailRows, ...archivedRows], 4);
  }, [row, mailRows, archivedRows]);

  // Next email needing you for idle state, DonePrompt, and NextLine
  const nextNeedingRow = useMemo(() => {
    if (nextUnread !== undefined) return nextUnread;
    return (
      mailRows.find(
        (r) =>
          r.id !== openThreadKey &&
          !r.thread.isReplied &&
          isRowNeedsYou(r, { promoAutoFold })
      ) ?? null
    );
  }, [mailRows, openThreadKey, promoAutoFold, nextUnread]);

  const nextNeedingName = nextNeedingRow ? rowPrimaryAddress(nextNeedingRow).displayName : null;

  const gutter = paneWidth < 560 ? EDGE.gutterCompact : EDGE.gutter;
  const freshBrief = useMemo(() => (row ? getFreshBrief(row) : null), [row]);
  const staleBrief = useMemo(() => (row ? isBriefStale(row) : false), [row]);
  const suggestedLabelsForRow = useMemo(
    () => (row ? getSuggestedLabelsForRow(row) : []),
    [row, getSuggestedLabelsForRow]
  );

  // Calendar conflict check for brief event
  const briefEventConflict = useMemo(() => {
    const ev = freshBrief?.event;
    if (!ev || invite) return null;
    const range = briefEventToRange(ev);
    if (!range) return null;
    return checkCalendarConflict(
      range.start,
      range.end,
      range.isAllDay,
      calendarEvents,
      hiddenCalendarIds,
      null,
      is24
    );
  }, [freshBrief, invite, calendarEvents, hiddenCalendarIds, is24]);

  // Calendar conflict check for invitation
  const inviteConflict = useMemo(() => {
    if (!invite?.start || invite.isCancelled) return null;
    const start = new Date(invite.start);
    const end = invite.end ? new Date(invite.end) : new Date(start.getTime() + 3_600_000);
    if (!Number.isFinite(start.getTime()) || !Number.isFinite(end.getTime())) return null;
    return checkCalendarConflict(
      start,
      end,
      invite.isAllDay,
      calendarEvents,
      hiddenCalendarIds,
      invite.uid,
      is24
    );
  }, [invite, calendarEvents, hiddenCalendarIds, is24]);

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const bodySemibold = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  // Toolbar close action: closes active pane first, else closes thread
  const handleToolbarClose = useCallback(() => {
    if (activeReadingPane === 'draft') {
      void closeReplyPane(false);
    } else if (activeReadingPane === 'task') {
      setActiveReadingPane('none');
    } else {
      closeThread();
    }
  }, [activeReadingPane, closeReplyPane, setActiveReadingPane, closeThread]);

  // Dedicated clean light-mode email print & PDF export (`PrintEmail.swift` parity)
  const handlePrintEmail = useCallback(() => {
    if (!row) return;
    const plain = plainTextByThread[row.id] ?? preferences.plainTextFirst;
    const allowWeb =
      !plain && (preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id]));
    const html = buildPrintableEmailHtml(row, messagesHtml, {
      plainText: plain,
      showQuotedByMsgId: getShownQuotedMessageIds(),
      allowWebPictures: allowWeb,
      is24Hour: is24,
      now,
    });
    void printEmailDocument(html, row.thread.subject);
  }, [
    row,
    plainTextByThread,
    preferences.plainTextFirst,
    preferences.remoteImages,
    remoteImagesLoadedByThread,
    messagesHtml,
    is24,
    now,
  ]);

  const handleSaveEmailPdf = useCallback(async () => {
    if (!row) return;
    const plain = plainTextByThread[row.id] ?? preferences.plainTextFirst;
    const allowWeb =
      !plain && (preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id]));
    const html = buildPrintableEmailHtml(row, messagesHtml, {
      plainText: plain,
      showQuotedByMsgId: getShownQuotedMessageIds(),
      allowWebPictures: allowWeb,
      is24Hour: is24,
      now,
    });
    const res = await saveEmailAsPdfDocument(html, row.thread.subject);
    if (!res.ok && !res.cancelled && res.error) {
      pushToast({ text: res.error, tone: 'note' });
    }
  }, [
    row,
    plainTextByThread,
    preferences.plainTextFirst,
    preferences.remoteImages,
    remoteImagesLoadedByThread,
    messagesHtml,
    is24,
    now,
    pushToast,
  ]);

  // Re-scan stale brief explicitly
  const handleRescanBrief = useCallback(async () => {
    if (!row || rescanningBrief) return;
    setRescanningBrief(true);
    try {
      await bridge.rpc('mail.brief', { threadKey: row.id, force: true });
      await selectThread(row.id);
    } catch {
      pushToast({ text: 'Could not refresh brief right now.', tone: 'note' });
    } finally {
      setRescanningBrief(false);
    }
  }, [row, rescanningBrief, bridge, selectThread, pushToast]);

  // Add brief event to calendar in 1 click
  const handleAddBriefEvent = useCallback(
    async (briefEvent: BriefEvent, threadKey: string) => {
      const range = briefEventToRange(briefEvent);
      if (!range) {
        openNewEventForm({ title: briefEvent.title, location: briefEvent.place ?? '' });
        setActivePlace('calendar');
        return;
      }
      const targetCal =
        calendars.find((c) => c.canEdit && c.isPrimary) ??
        calendars.find((c) => c.canEdit) ??
        calendars[0];
      if (!targetCal) {
        setCalendarAnchorDate(formatIsoDate(range.start));
        openNewEventForm({
          title: briefEvent.title,
          start: range.start.toISOString(),
          end: range.end.toISOString(),
          isAllDay: range.isAllDay,
          location: briefEvent.place ?? '',
        });
        setActivePlace('calendar');
        return;
      }
      setAddingCalendarEvent(true);
      try {
        const created = await createEvent(targetCal.id, targetCal.accountEmail, {
          title: briefEvent.title,
          start: range.start.toISOString(),
          end: range.end.toISOString(),
          isAllDay: range.isAllDay,
          location: briefEvent.place ?? '',
          notes: `From email: “${briefEvent.quote}”`,
          repeatRule: null,
          reminder: 'tenMinutes',
          withMeet: false,
          showAsFree: false,
        });
        if (created) {
          setAddedEventByThread((prev) => ({ ...prev, [threadKey]: created.id }));
        }
      } finally {
        setAddingCalendarEvent(false);
      }
    },
    [calendars, createEvent, openNewEventForm, setActivePlace, setCalendarAnchorDate]
  );

  // Forward open thread via canonical buildForwardPrefill (preserves Date/To/From/attachments & prevents draft leak!)
  const handleForward = useCallback(() => {
    if (!row) return;
    openCompose(buildForwardPrefill(row));
  }, [row, openCompose]);

  // Download & open or save attachment safely (quarantined per SECURITY.md)
  const handleAttachmentAction = useCallback(
    async (att: MailAttachment, mode: 'open' | 'save') => {
      if (!row) return;
      setBusyAttachmentId(att.id);
      try {
        let downloaded = downloadedAttachments[att.id];
        if (!downloaded) {
          const res = await bridge.mail.attachment({
            threadKey: row.id,
            messageId: att.messageId,
            attachmentId: att.id,
            name: att.name,
          });
          downloaded = { localPath: res.localPath, name: res.name };
          setDownloadedAttachments((prev) => ({ ...prev, [att.id]: downloaded! }));
        }

        const platform = getWoozyPlatformApi();
        if (mode === 'save' && platform?.saveAttachment) {
          const saved = await platform.saveAttachment({
            defaultName: downloaded.name,
            sourcePath: downloaded.localPath,
          });
          if (saved.ok && !saved.cancelled) {
            pushToast({ text: `Saved ${downloaded.name}`, tone: 'done' });
          } else if (saved.error) {
            pushToast({ text: saved.error, tone: 'failed' });
          }
          return;
        }

        if (mode === 'open' && platform?.openAttachmentSafe) {
          const opened = await platform.openAttachmentSafe(downloaded.localPath);
          if (opened.blockedExecutable) {
            pushToast({
              text: `${downloaded.name} is an executable file and was blocked for safety.`,
              tone: 'failed',
            });
          } else if (!opened.ok && opened.error) {
            pushToast({ text: opened.error, tone: 'failed' });
          }
          return;
        }

        pushToast({
          text:
            mode === 'save'
              ? `Saved ${downloaded.name} (quarantined)`
              : `Prepared ${downloaded.name}`,
          tone: 'done',
        });
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : `Could not fetch ${att.name}.`,
          tone: 'failed',
        });
      } finally {
        setBusyAttachmentId(null);
      }
    },
    [row, downloadedAttachments, bridge.mail, pushToast]
  );

  // Batch save all attachments via single native folder picker when available
  const handleSaveAllAttachments = useCallback(
    async (attachments: readonly MailAttachment[]) => {
      if (!row || attachments.length === 0) return;
      const platform = getWoozyPlatformApi();
      if (!platform?.saveAllAttachments) {
        for (const att of attachments) {
          await handleAttachmentAction(att, 'save');
        }
        return;
      }
      setBusyAttachmentId(attachments[0].id);
      try {
        const filesToSave: Array<{ defaultName: string; sourcePath: string }> = [];
        const downloadedPatch: Record<string, { localPath: string; name: string }> = {};
        for (const att of attachments) {
          let downloaded = downloadedAttachments[att.id];
          if (!downloaded) {
            const res = await bridge.mail.attachment({
              threadKey: row.id,
              messageId: att.messageId,
              attachmentId: att.id,
              name: att.name,
            });
            downloaded = { localPath: res.localPath, name: res.name };
            downloadedPatch[att.id] = downloaded;
          }
          filesToSave.push({ defaultName: downloaded.name, sourcePath: downloaded.localPath });
        }
        if (Object.keys(downloadedPatch).length > 0) {
          setDownloadedAttachments((prev) => ({ ...prev, ...downloadedPatch }));
        }
        const saved = await platform.saveAllAttachments(filesToSave);
        if (saved.ok && !saved.cancelled) {
          pushToast({
            text: `Saved ${saved.savedPaths.length || filesToSave.length} attachments`,
            tone: 'done',
          });
        } else if (saved.error) {
          pushToast({ text: saved.error, tone: 'failed' });
        }
      } catch (err) {
        pushToast({
          text: err instanceof Error ? err.message : 'Could not save attachments.',
          tone: 'failed',
        });
      } finally {
        setBusyAttachmentId(null);
      }
    },
    [row, downloadedAttachments, bridge.mail, pushToast, handleAttachmentAction]
  );

  // Thread load error state with Retry when openThreadKey is set but row failed to load
  if (!row && openThreadKey && !loadingThread) {
    return (
      <div
        ref={rootRef}
        data-testid="reading-pane-error"
        className={className ? `woozy-sheet ${className}` : 'woozy-sheet'}
        style={{
          display: 'flex',
          flexDirection: 'column',
          height: '100%',
          minWidth: 0,
          position: 'relative',
          padding: `${SPACE.xl}px ${gutter}px`,
          gap: SPACE.m,
          ...style,
        }}
      >
        <InfoCard tone="amber">
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s, alignItems: 'flex-start' }}>
            <div
              style={{
                fontFamily: bodySemibold.fontFamily,
                fontSize: bodySemibold.fontSizePx,
                fontWeight: 600,
                color: rgbaToCss(ink.primary),
              }}
            >
              Couldn&apos;t load this email
            </div>
            <div style={{ display: 'flex', gap: SPACE.m, alignItems: 'center' }}>
              <MailButton
                title="Retry"
                role="primary"
                size="compact"
                onClick={() => void selectThread(openThreadKey)}
              />
              <TextButton title="Close" tone="quiet" onClick={closeThread} />
            </div>
          </div>
        </InfoCard>
      </div>
    );
  }

  // Cached metadata only. Moving through a list never loads a thread or marks it read.
  if (!row) {
    const rows = inbox?.rows ?? app.filteredMailRows;
    const cursor = rows.find((candidate) => candidate.id === app.selectedMailKey);
    const searching = Boolean(app.searchQuery.trim());
    const scoped = Boolean(inbox?.scope || searching);
    const preview = cursor ?? (scoped ? rows[0] : nextNeedingRow);
    const previewBrief = preview && !preview.thread.isBulk ? getFreshBrief(preview) : null;
    const openTitle = cursor || scoped ? 'Open email' : `Next: ${nextNeedingName}`;
    const openKey = searching ? null : cursor || scoped ? 'Enter' : 'N';
    const context = searching
      ? rows.length === 0
        ? (inbox?.searching ? 'Searching mail…' : 'No matching email')
        : (rows.length === 1 ? '1 search result' : `${rows.length} search results`)
      : inbox?.scope ?? (needsYouCount === 0 ? 'All clear' : needsYouCount === 1 ? '1 email needs you' : `${needsYouCount} emails need you`);
    const ready = !isBootstrapping && accounts.length > 0;
    return (
      <div
        ref={rootRef}
        className={className ? `woozy-sheet ${className}` : 'woozy-sheet'}
        style={{
          display: 'flex',
          flexDirection: 'column',
          height: '100%',
          minWidth: 0,
          position: 'relative',
          ...style,
        }}
      >
        {showTodayToggle && onShowToday && (
          <div
            style={{
              position: 'absolute',
              top: SPACE.l,
              right: gutter,
              zIndex: 10,
            }}
          >
            <IconButton
              icon={<PanelRightOpen size={14} strokeWidth={1.75} />}
              label="Show Today strip"
              help="Show Today strip"
              size="regular"
              onClick={onShowToday}
            />
          </div>
        )}

        <div
          data-testid="reading-pane-idle"
          style={{
            width: '100%',
            maxWidth: ready ? 440 + 2 * gutter : READING_COLUMN_MAX,
            margin: ready ? 'auto' : '0 auto',
            paddingInline: gutter,
            paddingTop: ready ? SPACE.xl : SPACE.l,
            paddingBottom: ready ? SPACE.xxl + SPACE.xl : SPACE.l,
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'stretch',
            overflowY: 'auto',
            overflowWrap: 'anywhere',
            gap: ready ? SPACE.l : SPACE.s,
          }}
        >
          {isBootstrapping ? (
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
              <h2
                className="woozy-type-title"
                style={{
                  margin: 0,
                  fontFamily: titleTypo.fontFamily,
                  fontSize: titleTypo.fontSizePx,
                  fontWeight: titleTypo.fontWeight,
                  color: rgbaToCss(ink.primary),
                }}
              >
                Getting your mail
              </h2>
              <ProgressDot />
            </div>
          ) : accounts.length === 0 ? (
            <>
              <h2
                className="woozy-type-title"
                style={{
                  margin: 0,
                  fontFamily: titleTypo.fontFamily,
                  fontSize: titleTypo.fontSizePx,
                  fontWeight: titleTypo.fontWeight,
                  color: rgbaToCss(ink.primary),
                }}
              >
                No mail account yet
              </h2>
              <div style={{ width: '100%', marginTop: SPACE.m }}>
                <InfoCard tone="plain">
                  <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m, alignItems: 'flex-start' }}>
                    <div
                      style={{
                        fontFamily: bodyTypo.fontFamily,
                        fontSize: bodyTypo.fontSizePx,
                        color: rgbaToCss(ink.primary),
                      }}
                    >
                      Connect Gmail, Outlook, or any IMAP mailbox to start reading your mail here.
                    </div>
                    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
                      <MailButton
                        title="Connect account"
                        role="primary"
                        onClick={() => setAccountsModalOpen(true)}
                      />
                      <TextButton
                        title="Run setup guide"
                        tone="accent"
                        onClick={() => openFtue(false)}
                      />
                    </div>
                  </div>
                </InfoCard>
              </div>
            </>
          ) : (
            <>
              {preview ? (
                <>
                  <div className="woozy-type-note" style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, color: rgbaToCss(ink.secondary), fontWeight: 600 }}>
                    {searching ? <Search aria-hidden size={ICON_SIZE.control} /> : <InboxIcon aria-hidden size={ICON_SIZE.control} />}
                    {context}
                  </div>
                  <div style={{ display: 'grid', gap: SPACE.s }}>
                    <h2 className="woozy-type-title" style={{
                      margin: 0, color: rgbaToCss(ink.primary), display: '-webkit-box',
                      WebkitBoxOrient: 'vertical', WebkitLineClamp: 2, overflow: 'hidden',
                    }}>
                      {preview.thread.subject || 'No subject'}
                    </h2>
                    <div className="woozy-type-note" style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, color: rgbaToCss(ink.secondary) }}>
                      <Dot color={accountDot(ink, preview.account.colorIndex)} size={6} />
                      <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                        {cursor || scoped ? `${rowPrimaryAddress(preview).displayName} · ` : ''}{preview.account.label}
                      </span>
                      <span className="woozy-tabular-nums" style={{ whiteSpace: 'nowrap' }}>{formatRowTime(preview.thread.lastDate, now, is24)}</span>
                    </div>
                  </div>
                  {previewBrief?.want && (
                    <p className="woozy-type-body" aria-label={`AI brief: ${previewBrief.want}`} style={{
                      margin: 0, color: rgbaToCss(ink.primary), lineHeight: 1.45, display: '-webkit-box',
                      WebkitBoxOrient: 'vertical', WebkitLineClamp: 3, overflow: 'hidden',
                    }}>{previewBrief.want}</p>
                  )}
                  <div style={{ display: 'flex', gap: SPACE.m, alignItems: 'center', paddingTop: SPACE.xs }}>
                    <MailButton title={openTitle} icon="envelope.open" help={openKey ? `${openTitle}, ${openKey}` : openTitle}
                      style={{ minWidth: 0, overflow: 'hidden' }} onClick={() => void selectThread(preview.id)} />
                    {openKey && <KeyCap text={openKey} />}
                  </div>
                </>
              ) : (
                <>
                  <h2 className="woozy-type-title" style={{ margin: 0, color: rgbaToCss(ink.primary) }}>{context}</h2>
                  {searching && (
                    <TextButton title="Back to mail" tone="accent" style={{ alignSelf: 'flex-start' }}
                      onClick={() => { app.setSearchQuery(''); app.setSearchOpen(false); }} />
                  )}
                </>
              )}
              <div className="woozy-type-note" style={{
                display: 'flex', flexWrap: 'wrap', gap: SPACE.l, color: rgbaToCss(ink.secondary),
                borderTop: `1px solid ${rgbaToCss(ink.rule)}`, paddingTop: SPACE.l, marginTop: SPACE.s,
              }}>
                {[[ 'J  K', 'Move' ], [ '/', 'Search' ], [ 'Ctrl+K', 'Commands' ]].map(([key, label]) =>
                  key === 'J  K' && rows.length === 0 ? null : (
                    <span key={key} style={{ display: 'inline-flex', gap: SPACE.s, alignItems: 'center' }}>
                      <KeyCap text={key} style={{ padding: `${SPACE.xs}px ${SPACE.s}px`, backgroundColor: rgbaToCss(ink.wash), borderRadius: ink.radius.compact }} />
                      {label}
                    </span>
                  )
                )}
              </div>
            </>
          )}
        </div>
      </div>
    );
  }

  // Open Thread Rendering
  const primaryFrom = rowPrimaryAddress(row);
  const deadline = freshBrief?.deadline
    ? formatDeadlineInfo(freshBrief.deadline, now, is24)
    : null;
  const smartLabel = smartAutoSort ? getSmartLabelMeta(row) : null;
  const isPromoFolded = isPromoAutoFoldedRow(row, promoAutoFold);
  const activeFollowUp = row.followUp ?? followUps[row.id] ?? null;

  const showBriefCard =
    Boolean(freshBrief && !row.thread.isBulk) ||
    Boolean(freshBrief?.event && !invite) ||
    Boolean(row.event && !invite) ||
    Boolean(row.thread.isBulk && freshBrief?.deadline);

  const latestMessage = row.thread.messages[row.thread.messages.length - 1];
  const unsubInfo = extractUnsubscribeInfo(
    latestMessage?.listUnsubscribe,
    latestMessage?.listUnsubscribePost
  );
  const showDonePrompt =
    Boolean(row.link && !row.link.done) &&
    (donePromptThreadKey === row.id || localDonePromptKey === row.id);
  const showNextLine =
    !showDonePrompt && sentNextThreadKey === row.id && nextNeedingRow && nextNeedingName;
  const plainTextPref = plainTextByThread[row.id] ?? preferences.plainTextFirst;
  const remoteImagesLoaded =
    preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id]);

  const addedEventId = addedEventByThread[row.id] ?? row.event?.created.id ?? null;
  const currentRsvp = rsvpStateByThread[row.id]?.answer ?? invite?.myAnswer ?? null;
  const sendingRsvp = rsvpStateByThread[row.id]?.sending ?? null;

  const canMarkHandled = !row.isHandled && !row.thread.isBulk && !isArchivedRow;
  const showToolbarAddCalendar = !addedEventId && !freshBrief?.event && !invite;
  const hasWaitingDraft = Boolean(
    parkedDrafts[row.id]?.text?.trim() ||
      predrafts[row.id]?.text?.trim() ||
      predraftingKey === row.id
  );

  // Dynamically switch ToolGroup to compact icon-only mode before buttons clip
  const toolButtonCount =
    1 + // Archive / Move to inbox
    (!isArchivedRow ? 2 : 1) + // Snooze + Follow-up
    1 + // Labels
    (canMarkHandled ? 1 : 0) +
    (!row.link ? 1 : 0) +
    (showToolbarAddCalendar ? 1 : 0);
  const perToolWordWidth = ink.style.label.uppercase ? 128 : 114;
  const requiredWordToolbarWidth = Math.round(
    (270 + toolButtonCount * perToolWordWidth + (showTodayToggle ? 44 : 0)) *
      Math.max(1, ink.face.sizeScale)
  );
  // The actions share the reading column's cap. On short lines keep Reply, More and
  // Close in reach and give the icon group its own row rather than hiding the end of it.
  const toolbarWidth = Math.min(paneWidth, READING_COLUMN_MAX) - 2 * gutter;
  const toolbarShowsWords = toolbarWidth >= requiredWordToolbarWidth;
  const actionWidth = (row.thread.isReplied ? 160 : 110) * Math.max(1, ink.face.sizeScale);
  const splitToolbar = toolbarWidth < actionWidth + toolButtonCount * (ICON_SIZE.control + 24)
    + 3 * HEIGHT.regular + SPACE.m * 5 + (showTodayToggle ? HEIGHT.regular + SPACE.m : 0);

  const messages = row.thread.messages;
  const foldableCount = openedCount >= 3 ? openedCount - 2 : 0;
  const hasAnyFolded =
    foldableCount > 0 &&
    messages.slice(0, foldableCount).some((m) => !unfoldedMessages[m.id]);
  const providerLabel =
    row.account.kind === 'gmail'
      ? 'Gmail'
      : row.account.kind === 'outlook'
        ? 'Outlook'
        : 'your browser';

  return (
    <div
      ref={rootRef}
      data-testid="reading-pane"
      className={className ? `woozy-sheet ${className}` : 'woozy-sheet'}
      style={{
        display: 'flex',
        flexDirection: 'column',
        height: '100%',
        minWidth: 0,
        position: 'relative',
        ...style,
      }}
    >
      {/* Sticky Reading Toolbar */}
      <div
        className="woozy-sheet-fill"
        style={{
          position: 'sticky',
          top: 0,
          zIndex: 25,
          flexShrink: 0,
          width: '100%',
        }}
      >
        <div
          style={{
            width: '100%',
            maxWidth: READING_COLUMN_MAX,
            margin: '0 auto',
            paddingLeft: gutter,
            paddingRight: gutter,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.m,
            display: 'flex',
            alignItems: 'center',
            gap: splitToolbar ? SPACE.s : SPACE.m,
            flexWrap: 'wrap',
            minHeight: HEIGHT.regular + SPACE.l + SPACE.m,
          }}
        >
          {compact && (
            <GlassIconButton
              icon="chevron.left"
              label={activeReadingPane !== 'none' ? 'Close pane' : 'Back to inbox'}
              help={activeReadingPane !== 'none' ? 'Close, Esc' : 'Back, Esc'}
              onClick={handleToolbarClose}
            />
          )}

          {activeReadingPane === 'none' && (
            <>
              {/* One Primary action: Reply */}
              <MailButton
                title={row.thread.isReplied ? 'Reply again' : 'Reply'}
                icon="arrowshape.turn.up.left"
                role="primary"
                help="Reply, R (Reply all, A)"
                onClick={() => startReply(row.id)}
              />

              {/* Action ToolGroup (never Delete/Trash!) */}
              <div style={splitToolbar ? { order: 1, width: '100%', display: 'flex' } : { display: 'contents' }}>
                <ToolGroup style={{ maxWidth: '100%', flexWrap: 'wrap' }}>
                  {isArchivedRow ? (
                    <ToolButton
                      title="Move to inbox"
                      icon={<InboxIcon size={14} strokeWidth={1.75} />}
                      compact={!toolbarShowsWords}
                      onClick={() => void unarchiveThread(row.id)}
                    />
                  ) : (
                    <ToolButton
                      title="Archive"
                      icon="archivebox"
                      shortcutKey="E"
                      compact={!toolbarShowsWords}
                      onClick={() => void archiveThread(row.id)}
                    />
                  )}

                  {!isArchivedRow && (
                    <div ref={snoozeWrapRef} style={{ position: 'relative', display: 'inline-flex' }}>
                      <ToolButton
                        title="Snooze"
                        icon="clock"
                        shortcutKey="B"
                        compact={!toolbarShowsWords}
                        onClick={() => {
                          setFollowUpOpen(false);
                          setMoreMenuOpen(false);
                          setSnoozeOpen(!snoozeOpen);
                        }}
                      />
                      {snoozeOpen && (
                        <SnoozeFloatingMenu
                          now={now}
                          preferences={preferences}
                          onClose={() => setSnoozeOpen(false)}
                          onPick={(iso) => {
                            setSnoozeOpen(false);
                            void snoozeThread(row.id, iso);
                          }}
                        />
                      )}
                    </div>
                  )}

                  {/* Follow-Up ToolButton directly in primary ToolGroup (W) */}
                  <div ref={followUpWrapRef} style={{ position: 'relative', display: 'inline-flex' }}>
                    <ToolButton
                      title={activeFollowUp ? 'Reminder set' : 'Remind me'}
                      icon="bell"
                      shortcutKey="W"
                      compact={!toolbarShowsWords}
                      help={
                        activeFollowUp
                          ? 'Follow-up reminder active — click to update or clear, W'
                          : 'Remind me if no reply, W'
                      }
                      onClick={() => {
                        setSnoozeOpen(false);
                        setMoreMenuOpen(false);
                        setFollowUpOpen(!followUpOpen);
                      }}
                    />
                    {followUpOpen && (
                      <FollowUpFloatingMenu
                        now={now}
                        hasActive={Boolean(activeFollowUp)}
                        onClear={() => {
                          setFollowUpOpen(false);
                          void clearFollowUp(row.id);
                        }}
                        onClose={() => setFollowUpOpen(false)}
                        onPick={(iso) => {
                          setFollowUpOpen(false);
                          void setFollowUp(row.id, iso);
                        }}
                      />
                    )}
                  </div>

                  {/* Labels ToolButton directly in primary ToolGroup (L) */}
                  <div ref={labelsWrapRef} style={{ position: 'relative', display: 'inline-flex' }}>
                    <ToolButton
                      title="Labels"
                      icon="tag"
                      shortcutKey="L"
                      compact={!toolbarShowsWords}
                      help="Labels, L"
                      data-testid="toolbar-labels-btn"
                      onClick={() => {
                        setSnoozeOpen(false);
                        setFollowUpOpen(false);
                        setMoreMenuOpen(false);
                        if (labelPickerThreadKey === row.id) {
                          closeLabelPicker();
                        } else {
                          openLabelPicker(row.id, labelsWrapRef.current?.getBoundingClientRect() ?? null);
                        }
                      }}
                    />
                  </div>

                  {canMarkHandled && (
                    <ToolButton
                      title="Mark handled"
                      icon={<CheckCheck size={14} strokeWidth={1.75} />}
                      shortcutKey="H"
                      compact={!toolbarShowsWords}
                      onClick={() => void toggleHandled(row.id)}
                    />
                  )}

                  {!row.link && (
                    <ToolButton
                      title="Add task"
                      icon="checklist"
                      shortcutKey="T"
                      compact={!toolbarShowsWords}
                      help="Add task, T"
                      onClick={() => setActiveReadingPane('task')}
                    />
                  )}

                  {showToolbarAddCalendar && (
                    <ToolButton
                      title="Add to calendar"
                      icon={<CalendarPlus size={14} strokeWidth={1.75} />}
                      compact={!toolbarShowsWords}
                      onClick={() => {
                        openNewEventForm({
                          title: row.thread.subject,
                          notes: `From ${primaryFrom.displayName} <${primaryFrom.email}>`,
                        });
                        setActivePlace('calendar');
                      }}
                    />
                  )}
                </ToolGroup>
              </div>

              {/* Direct Print Email button */}
              <IconButton
                icon={<Printer size={14} strokeWidth={1.8} />}
                label="Print email"
                help="Print email, Ctrl+P"
                size="regular"
                onClick={handlePrintEmail}
              />

              {/* More Menu */}
              <div ref={moreMenuRef} style={{ position: 'relative', display: 'inline-flex' }}>
                <IconButton
                  icon="ellipsis"
                  label="More actions"
                  help="Forward, mark unread, print, save as PDF, open in browser"
                  size="regular"
                  on={moreMenuOpen}
                  onClick={() => {
                    setFollowUpOpen(false);
                    setSnoozeOpen(false);
                    setMoreMenuOpen((o) => !o);
                  }}
                />
                {moreMenuOpen && (
                  <MoreActionsMenu
                    row={row}
                    now={now}
                    onClose={() => setMoreMenuOpen(false)}
                    onForward={handleForward}
                    onToggleUnread={() => {
                      if (row.thread.isUnread) void markThreadRead(row.id);
                      else void markThreadUnread(row.id);
                    }}
                    onToggleHandled={() => void toggleHandled(row.id)}
                    onSetFollowUp={(iso) => void setFollowUp(row.id, iso)}
                    onPrint={handlePrintEmail}
                    onSavePdf={() => void handleSaveEmailPdf()}
                    onOpenBrowser={
                      row.thread.webUrl
                        ? () => void openExternalUrlSafely(row.thread.webUrl!)
                        : undefined
                    }
                  />
                )}
              </div>
            </>
          )}

          <div style={{ flex: 1 }} />

          {showTodayToggle && onShowToday && activeReadingPane === 'none' && (
            <IconButton
              icon={<PanelRightOpen size={14} strokeWidth={1.75} />}
              label="Show Today strip"
              help="Show Today strip"
              size="regular"
              onClick={onShowToday}
            />
          )}

          {!compact && (
            <GlassIconButton
              icon="xmark"
              label={activeReadingPane !== 'none' ? 'Close pane' : 'Close email'}
              help={
                activeReadingPane === 'draft'
                  ? 'Close reply, Esc. Your draft is kept.'
                  : 'Close, Esc'
              }
              onClick={handleToolbarClose}
            />
          )}
        </div>
      </div>

      {/* Scrollable Email Reading Column */}
      <div
        ref={scrollContainerRef}
        data-testid="reading-scroll"
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          paddingBottom: 72,
        }}
      >
        <div
          style={{
            width: '100%',
            maxWidth: READING_COLUMN_MAX,
            margin: '0 auto',
            paddingLeft: gutter,
            paddingRight: gutter,
            paddingTop: SPACE.s,
            display: 'flex',
            flexDirection: 'column',
            gap: 0,
          }}
        >
          {/* Subject Header + Smart Label Pill + Star IconButton */}
          <div style={{ display: 'flex', alignItems: 'flex-start', gap: SPACE.s }}>
            <h2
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
                userSelect: 'text',
                overflowWrap: 'break-word',
              }}
            >
              {row.thread.subject}
            </h2>
            {smartLabel && (
              <span
                data-testid="reading-pane-smart-label"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  height: 22,
                  padding: '0 8px',
                  marginTop: 4,
                  borderRadius: ink.style.squareShapes ? 0 : 9999,
                  backgroundColor: rgbaToCss(ink.wash),
                  fontFamily: smallTypo.fontFamily,
                  fontSize: 11,
                  fontWeight: 600,
                  color: rgbaToCss(ink.secondary),
                  flexShrink: 0,
                }}
              >
                {smartLabel.displayName}
              </span>
            )}
            <IconButton
              icon={row.thread.isStarred ? 'star.fill' : 'star'}
              label={row.thread.isStarred ? 'Remove star' : 'Star'}
              help={row.thread.isStarred ? 'Remove star, S' : 'Star, S'}
              on={row.thread.isStarred}
              onColour={ink.amber}
              onClick={() => void toggleStarred(row.id)}
            />
          </div>

          {/* Sender / Time / Address / Account line */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs, marginTop: SPACE.s }}>
            <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
              <span
                style={{
                  flex: 1,
                  minWidth: 0,
                  fontFamily: bodySemibold.fontFamily,
                  fontSize: bodySemibold.fontSizePx,
                  fontWeight: 600,
                  lineHeight: bodySemibold.lineHeightCss,
                  color: rgbaToCss(ink.primary),
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                {primaryFrom.displayName}
              </span>
              <span
                className="woozy-tabular-nums"
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                  flexShrink: 0,
                }}
              >
                {formatFullTime(row.thread.lastDate, now, is24)}
              </span>
            </div>

            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: 6,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
                minWidth: 0,
              }}
            >
              <span
                title={primaryFrom.email}
                style={{
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                  userSelect: 'text',
                }}
              >
                {primaryFrom.email},
              </span>
              <span style={{ flexShrink: 0 }}>to</span>
              <Dot color={accountDot(ink, row.account.colorIndex)} size={6} />
              <span style={{ flexShrink: 0 }}>
                {row.account.label} (
                {row.account.kind === 'gmail'
                  ? 'Gmail'
                  : row.account.kind === 'outlook'
                    ? 'Outlook'
                    : 'IMAP'}
                )
              </span>
            </div>
          </div>

          {/* User-managed email label pills + AI suggestion chips + `+ Label` trigger */}
          <MailLabelBar
            row={row}
            suggestedLabels={suggestedLabelsForRow}
            onAcceptSuggestion={(label) => void acceptSuggestedLabel(row.id, label)}
            onDismissSuggestion={(label) => void dismissSuggestedLabel(row.id, label)}
          />

          {/* Active Follow-Up Reminder Status Bar */}
          {activeFollowUp && (
            <div
              data-testid="active-followup-banner"
              style={{
                marginTop: SPACE.m,
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.m,
                padding: `${SPACE.xs + 2}px ${SPACE.m}px`,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.primary),
              }}
            >
              <MailIcon icon="bell" size={ICON_SIZE.inline} color={rgbaToCss(ink.accentText)} />
              <span style={{ flex: 1 }}>
                Waiting for reply · due {formatSnoozeUntil(activeFollowUp.due, now, is24)}
              </span>
              <TextButton
                title="Done waiting"
                tone="accent"
                size="compact"
                onClick={() => void clearFollowUp(row.id)}
              />
            </div>
          )}

          {/* Promo Auto-Fold Guardrail Bar (v0.14.2) */}
          {isPromoFolded && (
            <div
              data-testid="reading-pane-promo-guardrail"
              style={{
                marginTop: SPACE.m,
                display: 'flex',
                alignItems: 'center',
                flexWrap: 'wrap',
                gap: SPACE.s,
                padding: `${SPACE.xs + 2}px ${SPACE.m}px`,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <span style={{ flex: 1 }}>
                Auto-folded as promo out of Needs you.
              </span>
              <TextButton
                title={`Always show ${primaryFrom.displayName}`}
                tone="accent"
                size="compact"
                onClick={() => void setSenderRule(primaryFrom.email, 'show')}
              />
            </div>
          )}

          {/* Cross-Thread Context Strip (when related threads from the same sender exist) */}
          {relatedThreads.length > 0 && (
            <div
              data-testid="cross-thread-context-strip"
              style={{
                marginTop: SPACE.m,
                display: 'flex',
                flexWrap: 'wrap',
                alignItems: 'center',
                gap: SPACE.s,
                padding: `${SPACE.xs + 2}px ${SPACE.m}px`,
                borderRadius: ink.radius.compact,
                backgroundColor: rgbaToCss(ink.wash),
                fontFamily: noteTypo.fontFamily,
                fontSize: 12.5,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <Layers size={13} strokeWidth={1.9} aria-hidden="true" />
              <span style={{ fontWeight: 600 }}>
                Related threads ({relatedThreads.length}):
              </span>
              {relatedThreads.map((rel) => (
                <TextButton
                  key={rel.id}
                  title={rel.thread.subject}
                  tone="accent"
                  size="compact"
                  help={`Jump to thread: ${rel.thread.subject}`}
                  onClick={() => void selectThread(rel.id)}
                  style={{ maxWidth: 220 }}
                />
              ))}
            </div>
          )}

          {/* Safe RFC 2369 / RFC 8058 List-Unsubscribe line (supports https & mailto + post-action Archive offer) */}
          {unsubInfo && (
            <div
              data-testid="unsubscribe-bar"
              style={{
                marginTop: SPACE.xs,
                display: 'flex',
                alignItems: 'center',
                flexWrap: 'wrap',
                gap: SPACE.s,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {unsubscribeStage === 'done' ? (
                <>
                  <span>Unsubscribe opened.</span>
                  {!isArchivedRow && (
                    <TextButton
                      title="Archive it too"
                      tone="accent"
                      onClick={() => void archiveThread(row.id)}
                    />
                  )}
                </>
              ) : unsubscribeStage === 'confirming' ? (
                <>
                  <span>
                    {unsubInfo.httpsUrl
                      ? `Open unsubscribe page for ${primaryFrom.displayName}?`
                      : `Send unsubscribe email to ${unsubInfo.mailto?.address}?`}
                  </span>
                  <TextButton
                    title={unsubInfo.supportsOneClick ? 'Unsubscribe (one-click page)' : 'Unsubscribe'}
                    tone="accent"
                    leaves={Boolean(unsubInfo.httpsUrl)}
                    onClick={() => {
                      setUnsubscribeStage('done');
                      if (unsubInfo.httpsUrl) {
                        void openExternalUrlSafely(unsubInfo.httpsUrl);
                      } else if (unsubInfo.mailto) {
                        openCompose({
                          accountId: row.account.id,
                          to: unsubInfo.mailto.address,
                          cc: '',
                          bcc: '',
                          showsCc: false,
                          showsBcc: false,
                          subject: unsubInfo.mailto.subject,
                          body: unsubInfo.mailto.body,
                          line: '',
                          files: [],
                        });
                      }
                    }}
                  />
                  <TextButton
                    title="Cancel"
                    tone="quiet"
                    onClick={() => setUnsubscribeStage('idle')}
                  />
                </>
              ) : (
                <TextButton
                  title="Unsubscribe"
                  tone="quiet"
                  help="Uses the sender's List-Unsubscribe header"
                  onClick={() => setUnsubscribeStage('confirming')}
                />
              )}
            </div>
          )}

          {/* Calendar Invite RSVP Card (Accept / Maybe / Decline with conflict check & clean copy) */}
          {invite && (
            <div style={{ marginTop: SPACE.l }} data-testid="invite-rsvp-card">
              <InfoCard>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
                  <div
                    style={{
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      fontWeight: 600,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {invite.isCancelled
                      ? `Cancelled${invite.organizer ? ` by ${invite.organizer.displayName}` : ''}`
                      : `${invite.isUpdate ? 'Updated invitation' : 'Invitation'}${
                          invite.organizer ? ` from ${invite.organizer.displayName}` : ''
                        }`}
                  </div>
                  <div
                    style={{
                      fontFamily: bodySemibold.fontFamily,
                      fontSize: bodySemibold.fontSizePx,
                      fontWeight: 600,
                      color: rgbaToCss(ink.primary),
                      userSelect: 'text',
                    }}
                  >
                    {invite.title}
                  </div>
                  <div
                    style={{
                      fontFamily: bodyTypo.fontFamily,
                      fontSize: bodyTypo.fontSizePx,
                      color: rgbaToCss(ink.primary),
                    }}
                  >
                    {formatInvitationWhen(invite, now, is24)}
                  </div>
                  {invite.location && (
                    <div
                      style={{
                        fontFamily: noteTypo.fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        color: rgbaToCss(ink.secondary),
                      }}
                    >
                      {invite.location}
                    </div>
                  )}
                  {inviteConflict && (
                    <div
                      style={{
                        fontFamily: noteTypo.fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        fontWeight: inviteConflict.clash ? 600 : 400,
                        color: rgbaToCss(inviteConflict.clash ? ink.amber : ink.secondary),
                      }}
                    >
                      {inviteConflict.text}
                    </div>
                  )}
                  {!invite.isCancelled && (
                    <div
                      style={{
                        display: 'flex',
                        flexWrap: 'wrap',
                        alignItems: 'center',
                        gap: SPACE.xl,
                        marginTop: SPACE.s,
                      }}
                    >
                      <span
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        Going?
                      </span>
                      {(
                        [
                          ['accepted', 'Accept'],
                          ['tentative', 'Maybe'],
                          ['declined', 'Decline'],
                        ] as const
                      ).map(([ans, label]) => (
                        <Chip
                          key={ans}
                          kind="choice"
                          title={label}
                          on={(sendingRsvp ?? currentRsvp) === ans}
                          busy={sendingRsvp === ans}
                          disabled={sendingRsvp !== null}
                          onClick={() => {
                            const prevAnswer: InviteAnswer | null =
                              currentRsvp === 'accepted' ||
                              currentRsvp === 'tentative' ||
                              currentRsvp === 'declined'
                                ? currentRsvp
                                : null;
                            setRsvpStateByThread((prev) => ({
                              ...prev,
                              [row.id]: { answer: prevAnswer, sending: ans },
                            }));
                            void (async () => {
                              try {
                                await bridge.calendar.respondInvite({
                                  threadKey: row.id,
                                  answer: ans,
                                });
                                setRsvpStateByThread((prev) => ({
                                  ...prev,
                                  [row.id]: { answer: ans, sending: null },
                                }));
                                void refreshCalendar().catch(() => {});
                                pushToast({
                                  text: RSVP_TOAST_WORDS[ans],
                                  tone: 'done',
                                  ...(prevAnswer
                                    ? {
                                        action: 'Undo',
                                        onAction: () => {
                                          void bridge.calendar
                                            .respondInvite({ threadKey: row.id, answer: prevAnswer })
                                            .then(() => {
                                              setRsvpStateByThread((p) => ({
                                                ...p,
                                                [row.id]: { answer: prevAnswer, sending: null },
                                              }));
                                              void refreshCalendar().catch(() => {});
                                            });
                                        },
                                      }
                                    : {}),
                                });
                              } catch (err) {
                                setRsvpStateByThread((prev) => ({
                                  ...prev,
                                  [row.id]: { answer: prevAnswer, sending: null },
                                }));
                                pushToast({
                                  text:
                                    err instanceof Error
                                      ? err.message
                                      : 'Could not send RSVP.',
                                  tone: 'failed',
                                });
                              }
                            })();
                          }}
                        />
                      ))}
                    </div>
                  )}
                </div>
              </InfoCard>
            </div>
          )}

          {/* AI Brief InfoCard (strictly freshBrief — never displays stale brief as current!) */}
          {showBriefCard && freshBrief ? (
            <div style={{ marginTop: SPACE.l }} data-testid="ai-brief-card">
              <InfoCard>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
                  {!row.thread.isBulk && freshBrief.want && (
                    <div className="woozy-type-note" style={{ color: rgbaToCss(ink.secondary), fontWeight: 600 }}>AI brief</div>
                  )}
                  {!row.thread.isBulk && freshBrief.want && (
                    <div
                      style={{
                        fontFamily: bodyTypo.fontFamily,
                        fontSize: bodyTypo.fontSizePx,
                        lineHeight: 1.45,
                        color: rgbaToCss(ink.primary),
                        userSelect: 'text',
                      }}
                    >
                      {freshBrief.want}
                    </div>
                  )}

                  {freshBrief.deadline && deadline && (
                    <div
                      data-testid="brief-deadline-pill"
                      style={{
                        display: 'flex',
                        flexWrap: 'wrap',
                        alignItems: 'center',
                        gap: SPACE.s,
                      }}
                    >
                      <span
                        style={{
                          display: 'inline-flex',
                          alignItems: 'center',
                          padding: '2px 8px',
                          borderRadius: ink.radius.compact,
                          backgroundColor: rgbaToCss(
                            withAlpha(
                              deadlineToneColor(ink, deadline.tone),
                              deadline.tone === 'plain' ? 0.1 : 0.14
                            )
                          ),
                          fontFamily: smallTypo.fontFamily,
                          fontSize: smallTypo.fontSizePx,
                          fontWeight: 600,
                          color: rgbaToCss(deadlineToneColor(ink, deadline.tone)),
                        }}
                      >
                        Due {deadline.full}
                      </span>
                      <span
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        “{freshBrief.deadline.quote}”
                      </span>
                    </div>
                  )}

                  {freshBrief.event && !invite && (
                    <div
                      data-testid="brief-calendar-event"
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: SPACE.xs,
                        paddingTop: SPACE.xs,
                        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
                      }}
                    >
                      <div
                        style={{
                          fontFamily: bodyTypo.fontFamily,
                          fontSize: bodyTypo.fontSizePx,
                          color: rgbaToCss(ink.primary),
                        }}
                      >
                        <strong style={{ fontWeight: 600 }}>{freshBrief.event.title}</strong>{' '}
                        <span>{formatBriefEventWhen(freshBrief.event, now, is24)}</span>
                      </div>
                      <div
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        “{freshBrief.event.quote}”
                      </div>
                      {briefEventConflict && (
                        <div
                          style={{
                            fontFamily: noteTypo.fontFamily,
                            fontSize: noteTypo.fontSizePx,
                            fontWeight: briefEventConflict.clash ? 600 : 400,
                            color: rgbaToCss(briefEventConflict.clash ? ink.amber : ink.secondary),
                          }}
                        >
                          {briefEventConflict.text}
                        </div>
                      )}
                      {addedEventId ? (
                        <div
                          style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: SPACE.s,
                            minHeight: HEIGHT.compact,
                          }}
                        >
                          <MailIcon
                            icon="checkmark.circle.fill"
                            size={ICON_SIZE.control}
                            color={rgbaToCss(doneMark(ink))}
                          />
                          <span
                            style={{
                              fontFamily: noteTypo.fontFamily,
                              fontSize: noteTypo.fontSizePx,
                              color: rgbaToCss(ink.secondary),
                            }}
                          >
                            In your calendar
                          </span>
                          <TextButton
                            title="Show"
                            tone="accent"
                            help="Show in calendar, Ctrl+2"
                            onClick={() => openEventInCalendar(addedEventId)}
                          />
                        </div>
                      ) : (
                        <div style={{ paddingTop: SPACE.xs }}>
                          <TextButton
                            title={addingCalendarEvent ? 'Adding…' : 'Add to calendar'}
                            tone="accent"
                            busy={addingCalendarEvent}
                            onClick={() => void handleAddBriefEvent(freshBrief.event!, row.id)}
                          />
                        </div>
                      )}
                    </div>
                  )}

                  {!row.thread.isBulk &&
                    ((activeReadingPane !== 'draft' && freshBrief.directions.length > 0) || !row.link) && (
                      <div
                        style={{
                          display: 'flex',
                          flexWrap: 'wrap',
                          alignItems: 'center',
                          gap: SPACE.xl,
                          rowGap: SPACE.s,
                          paddingTop: SPACE.xs,
                        }}
                      >
                        {activeReadingPane !== 'draft' &&
                          freshBrief.directions.map((dir) => (
                            <Chip
                              key={dir}
                              kind="choice"
                              title={dir}
                              on={replyDraft?.threadKey === row.id && replyDraft.direction === dir}
                              help={`Draft a reply: ${dir}`}
                              onClick={() => void generateReplyDraft(row.id, dir)}
                            />
                          ))}
                        {!row.link && (
                          <TextButton
                            title="Make task"
                            tone="accent"
                            help="Review and save a task from this email, T"
                            onClick={() => setActiveReadingPane('task')}
                          />
                        )}
                      </div>
                    )}
                </div>
              </InfoCard>
            </div>
          ) : staleBrief ? (
            <div
              data-testid="stale-brief-notice"
              style={{
                marginTop: SPACE.l,
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.s,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <ProgressDot decorative />
              <span>Newer message arrived — updating summary…</span>
              <TextButton
                title={rescanningBrief ? 'Scanning…' : 'Re-scan'}
                tone="accent"
                size="compact"
                disabled={rescanningBrief}
                onClick={() => void handleRescanBrief()}
              />
            </div>
          ) : !row.thread.isBulk && !freshBrief ? (
            <div
              style={{
                marginTop: SPACE.l,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {engineStatus.state === 'signedOut'
                ? 'AI writer is signed out — reading plain mail.'
                : 'No brief for this email yet.'}
            </div>
          ) : null}

          {/* Post-reply "Is it done?" -> "Mark done" prompt (CONTRACT.md: never auto-completes!) */}
          {showDonePrompt && row.link && (
            <div
              data-testid="post-reply-done-prompt"
              style={{
                marginTop: SPACE.l,
                display: 'flex',
                flexWrap: 'wrap',
                alignItems: 'center',
                gap: SPACE.m,
              }}
            >
              <span
                style={{
                  fontFamily: bodyTypo.fontFamily,
                  fontSize: bodyTypo.fontSizePx,
                  color: rgbaToCss(ink.primary),
                }}
              >
                You replied. Is <strong style={{ fontWeight: 600 }}>{row.link.title}</strong> done?
              </span>
              <MailButton
                title="Mark done"
                role="primary"
                size="compact"
                onClick={() => {
                  setLocalDonePromptKey(null);
                  void completeLinkedTask(row.id);
                }}
              />
              <TextButton
                title="Not yet"
                tone="quiet"
                onClick={() => {
                  setLocalDonePromptKey(null);
                  dismissDonePrompt();
                }}
              />
              {nextNeedingRow && nextNeedingName && (
                <TextButton
                  title={`Next: ${nextNeedingName}`}
                  tone="quiet"
                  onClick={() => void selectThread(nextNeedingRow.id)}
                />
              )}
            </div>
          )}

          {/* Post-reply NextLine ("Sent. Next: <Name>") when no open linked task exists */}
          {showNextLine && nextNeedingRow && nextNeedingName && (
            <div
              data-testid="post-reply-next-line"
              style={{
                marginTop: SPACE.l,
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.l,
                minHeight: HEIGHT.compact,
              }}
            >
              <span
                style={{
                  fontFamily: bodyTypo.fontFamily,
                  fontSize: bodyTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Sent.
              </span>
              <TextButton
                title={`Next: ${nextNeedingName}`}
                tone="accent"
                help={`Next: ${nextNeedingName}, N`}
                onClick={() => void selectThread(nextNeedingRow.id)}
              />
            </div>
          )}

          {/* Linked Task .object card */}
          {row.link && (
            <div style={{ marginTop: SPACE.l }} data-testid="linked-task-card">
              <InfoCard elevation="object">
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                  <button
                    type="button"
                    aria-label={row.link.done ? `Undo done for ${row.link.title}` : `Mark ${row.link.title} done`}
                    title={row.link.done ? 'Restore task' : 'Mark done'}
                    onClick={() => {
                      if (row.link!.done) void undoLinkedTask(row.id);
                      else void completeLinkedTask(row.id);
                    }}
                    className="woozy-focusable"
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      justifyContent: 'center',
                      width: HEIGHT.compact,
                      height: HEIGHT.compact,
                      marginLeft: -4,
                      padding: 0,
                      border: 'none',
                      background: 'transparent',
                      cursor: 'pointer',
                    }}
                  >
                    <Tick done={row.link.done} />
                  </button>
                  <span
                    style={{
                      flex: 1,
                      minWidth: 0,
                      fontFamily: bodyTypo.fontFamily,
                      fontSize: bodyTypo.fontSizePx,
                      color: rgbaToCss(row.link.done ? ink.secondary : ink.primary),
                      textDecoration: row.link.done ? 'line-through' : 'none',
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    {row.link.title}
                  </span>
                  {projectDot(ink, row.link.project) && (
                    <span title={row.link.project ?? undefined} style={{ display: 'inline-flex' }}>
                      <Dot color={projectDot(ink, row.link.project)!} size={8} />
                    </span>
                  )}
                  <span
                    style={{
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(
                        row.link.dueDate
                          ? deadlineToneColor(
                              ink,
                              formatDeadlineInfo({ date: row.link.dueDate, time: null }, now, is24)
                                ?.tone ?? 'plain'
                            )
                          : ink.secondary
                      ),
                      flexShrink: 0,
                    }}
                  >
                    {row.link.dueDate
                      ? formatDeadlineInfo({ date: row.link.dueDate, time: null }, now, is24)
                          ?.short ?? row.link.dueDate
                      : 'No date'}
                  </span>
                </div>
              </InfoCard>
            </div>
          )}

          {/* Canonical WaitingReplyCard (unified with compose/WaitingReplyCard.tsx + Quick Rewrite!) */}
          {activeReadingPane === 'none' && hasWaitingDraft && (
            <div style={{ marginTop: SPACE.xl }}>
              <WaitingReplyCard
                row={row}
                testId="waiting-reply-box"
                predrafting={predraftingKey === row.id}
                showQuickAdjust
                onDidSend={() => {
                  if (row.link && !row.link.done) {
                    setLocalDonePromptKey(row.id);
                  } else {
                    setSentNextThreadKey(row.id);
                  }
                }}
              />
            </div>
          )}

          {/* Canonical ScheduledReplyLine (waiting / sending / failed / retry / Edit / Cancel) */}
          {scheduledForThread && (
            <div style={{ marginTop: SPACE.l }}>
              <ScheduledReplyLine item={scheduledForThread} now={now} />
            </div>
          )}

          {/* Inline Editable Task Strip (strictly read-only quoted deadline per CONTRACT.md) */}
          {activeReadingPane === 'task' && (
            <div style={{ marginTop: SPACE.xl }}>
              <InlineTaskStrip
                row={row}
                projects={projects.map((p) => p.name)}
                now={now}
                is24Hour={is24}
                onCancel={() => setActiveReadingPane('none')}
                onSave={async ({ title, project, priority, includeDeadline }) => {
                  await makeTaskFromThread(row.id, {
                    title,
                    project,
                    priority,
                    includeDeadline,
                  });
                  if (priority !== (freshBrief?.task.priority ?? 'medium')) {
                    const updatedRow = mailRows.find((r) => r.id === row.id);
                    if (updatedRow?.link?.taskId) {
                      await updateTask({ taskId: updatedRow.link.taskId, priority });
                    }
                  }
                  await refreshTasksAndProjects();
                  setActiveReadingPane('none');
                }}
              />
            </div>
          )}

          {/* Inline Reply Draft Pane */}
          {activeReadingPane === 'draft' && (
            <div style={{ marginTop: SPACE.xl }}>
              {renderDraftPane ? (
                renderDraftPane(row)
              ) : (
                <InlineReplyDraftPane
                  row={row}
                  draft={replyDraft}
                  onUpdate={updateReplyDraft}
                  onPickDirection={(dir) => void generateReplyDraft(row.id, dir)}
                  onAdjust={(instruction) => adjustReplyDraft(instruction)}
                  onSend={(skipAttachmentCheck) =>
                    void sendReply({ skipAttachmentCheck }).then(() => {
                      if (!row.link || row.link.done) {
                        setSentNextThreadKey(row.id);
                      }
                    })
                  }
                  onKeepAndClose={() => void closeReplyPane(false)}
                  onDiscard={() => void closeReplyPane(true)}
                />
              )}
            </div>
          )}

          {/* Thread Messages (oldest first) */}
          <div
            style={{
              marginTop: SPACE.xl,
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xl,
            }}
          >
            {loadingThread && messages.length === 0 && (
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
                <ProgressDot />
                <span style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  Loading messages…
                </span>
              </div>
            )}

            {messages.length === 1 && (activeReadingPane !== 'none' || hasWaitingDraft) && (
              <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), marginBottom: -SPACE.m }} />
            )}

            {hasAnyFolded && (
              <div>
                <TextButton
                  title={`Show all ${messages.length} messages`}
                  tone="accent"
                  onClick={() => {
                    const all: Record<string, boolean> = {};
                    for (const m of messages) all[m.id] = true;
                    setUnfoldedMessages(all);
                  }}
                />
              </div>
            )}

            {messages.map((msg, index) => {
              const isFolded = index < foldableCount && !unfoldedMessages[msg.id];
              const isNewest = index === messages.length - 1;
              const showHeader = messages.length >= 2;
              const msgHtml = messagesHtml[msg.id] ?? null;

              if (isFolded) {
                return (
                  <button
                    key={msg.id}
                    type="button"
                    onClick={() =>
                      setUnfoldedMessages((prev) => ({ ...prev, [msg.id]: true }))
                    }
                    className="woozy-focusable"
                    style={{
                      display: 'flex',
                      flexDirection: 'column',
                      gap: SPACE.s,
                      width: '100%',
                      padding: 0,
                      border: 'none',
                      background: 'none',
                      cursor: 'pointer',
                      textAlign: 'left',
                    }}
                  >
                    <div style={{ height: 'var(--ink-hairline)', width: '100%', backgroundColor: rgbaToCss(ink.rule) }} />
                    <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s, width: '100%' }}>
                      <span
                        style={{
                          fontFamily: bodySemibold.fontFamily,
                          fontSize: bodySemibold.fontSizePx,
                          fontWeight: 600,
                          color: rgbaToCss(ink.secondary),
                          flexShrink: 0,
                        }}
                      >
                        {msg.from.displayName}
                      </span>
                      <span
                        style={{
                          flex: 1,
                          minWidth: 0,
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                        }}
                      >
                        {firstSentence(msg.bodyText)}
                      </span>
                      <span
                        className="woozy-tabular-nums"
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                          flexShrink: 0,
                        }}
                      >
                        {formatFullTime(msg.date, now, is24)}
                      </span>
                    </div>
                  </button>
                );
              }

              return (
                <article
                  key={msg.id}
                  ref={isNewest ? newestMessageRef : undefined}
                  style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}
                >
                  {showHeader && (
                    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
                      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule) }} />
                      <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
                        <span
                          style={{
                            flex: 1,
                            minWidth: 0,
                            fontFamily: bodySemibold.fontFamily,
                            fontSize: bodySemibold.fontSizePx,
                            fontWeight: 600,
                            color: rgbaToCss(ink.primary),
                          }}
                        >
                          {msg.isFromMe ? 'You' : msg.from.displayName}
                        </span>
                        <span
                          className="woozy-tabular-nums"
                          style={{
                            fontFamily: noteTypo.fontFamily,
                            fontSize: noteTypo.fontSizePx,
                            color: rgbaToCss(ink.secondary),
                            flexShrink: 0,
                          }}
                        >
                          {formatFullTime(msg.date, now, is24)}
                        </span>
                      </div>
                    </div>
                  )}

                  <EmailHtmlFrame
                    threadKey={row.id}
                    message={msg}
                    messageHtml={msgHtml}
                    plainTextMode={plainTextPref}
                    onTogglePlainText={() => togglePlainTextForThread(row.id)}
                    remoteImagesLoaded={remoteImagesLoaded}
                    onLoadRemoteImages={() => void loadRemoteImagesForThread(row.id)}
                    blockTrackers={preferences.blockTrackers}
                    webUrl={row.thread.webUrl}
                    providerLabel={providerLabel}
                    onInspectLink={(warning) => setLinkWarning(warning)}
                    onHoverLink={setHoverUrlLine}
                    onClickMailto={(email) =>
                      openCompose({
                        accountId: row.account.id,
                        to: email,
                        cc: '',
                        bcc: '',
                        showsCc: false,
                        showsBcc: false,
                        subject: '',
                        body: '',
                        line: '',
                        files: [],
                      })
                    }
                  />

                  {msg.attachments.length > 0 && (
                    <AttachmentRow
                      attachments={msg.attachments}
                      busyId={busyAttachmentId}
                      onOpen={(att) => void handleAttachmentAction(att, 'open')}
                      onSave={(att) => void handleAttachmentAction(att, 'save')}
                      onSaveAll={() => void handleSaveAllAttachments(msg.attachments)}
                    />
                  )}
                </article>
              );
            })}
          </div>
        </div>
      </div>

      {/* Bottom-left link hover status line */}
      {hoverUrlLine && (
        <div
          data-testid="link-hover-status"
          style={{
            position: 'absolute',
            left: SPACE.m,
            bottom: SPACE.m,
            maxWidth: '70%',
            padding: '4px 10px',
            borderRadius: ink.radius.compact,
            backgroundColor: rgbaToCss(ink.raised),
            border: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
            boxShadow: shadowsToCss(ink.floatingShadows),
            fontFamily: noteTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
            overflow: 'hidden',
            textOverflow: 'ellipsis',
            whiteSpace: 'nowrap',
            pointerEvents: 'none',
            zIndex: 35,
          }}
        >
          {hoverUrlLine}
        </div>
      )}

      {/* Phishing / Suspicious Link Warning Modal (topmost zIndex: 170) */}
      {linkWarning && (
        <div
          role="dialog"
          aria-modal="true"
          aria-label="Suspicious link warning"
          style={{
            position: 'fixed',
            inset: 0,
            backgroundColor: rgbaToCss(ink.veil),
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
            padding: SPACE.l,
            zIndex: 170,
          }}
          onClick={() => setLinkWarning(null)}
        >
          <div onClick={(e) => e.stopPropagation()}>
            <FloatingCard width={420}>
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.s,
                    color: rgbaToCss(ink.amber),
                    fontFamily: bodySemibold.fontFamily,
                    fontSize: bodySemibold.fontSizePx,
                    fontWeight: 600,
                  }}
                >
                  <ShieldAlert size={18} strokeWidth={2} aria-hidden="true" />
                  <span>Check this link before opening</span>
                </div>

                <div
                  style={{
                    fontFamily: bodyTypo.fontFamily,
                    fontSize: bodyTypo.fontSizePx,
                    lineHeight: bodyTypo.lineHeightCss,
                    color: rgbaToCss(ink.primary),
                  }}
                >
                  {linkWarning.sentence}
                </div>

                <div
                  style={{
                    padding: SPACE.s,
                    borderRadius: ink.radius.compact,
                    backgroundColor: rgbaToCss(ink.wash),
                    fontFamily: 'var(--font-mono)',
                    fontSize: 12,
                    color: rgbaToCss(ink.secondary),
                    wordBreak: 'break-all',
                    userSelect: 'text',
                  }}
                >
                  {linkWarning.url}
                </div>

                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, paddingTop: SPACE.xs }}>
                  <MailButton
                    title="Don't open"
                    role="primary"
                    size="compact"
                    onClick={() => setLinkWarning(null)}
                  />
                  {linkWarning.reason !== 'unsafeScheme' && (
                    <TextButton
                      title="Open anyway"
                      tone="destructive"
                      leaves
                      onClick={() => {
                        const target = linkWarning.url;
                        setLinkWarning(null);
                        void openExternalUrlSafely(target);
                      }}
                    />
                  )}
                </div>
              </div>
            </FloatingCard>
          </div>
        </div>
      )}

      {hostsLabelPicker && labelPickerThreadKey === row.id && (
        <MailLabelPicker
          row={row}
          anchorRect={labelPickerAnchorRect}
          onClose={closeLabelPicker}
        />
      )}
    </div>
  );
}

// MARK: - 1-Line Quick Adjust Bar (fallback InlineReplyDraftPane)

function QuickAdjustBar({
  adjustLine,
  onAdjustLineChange,
  adjusting,
  onRun,
}: {
  readonly adjustLine: string;
  readonly onAdjustLineChange: (val: string) => void;
  readonly adjusting: string | null;
  readonly onRun: (instruction: string) => void;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const typed = adjustLine.trim();
  const isCustomAdjusting =
    adjusting !== null && !(QUICK_ADJUSTMENTS as readonly string[]).includes(adjusting);

  return (
    <div
      data-testid="quick-adjust-bar"
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        columnGap: SPACE.l,
        rowGap: SPACE.s,
      }}
    >
      {QUICK_ADJUSTMENTS.map((label) => (
        <TextButton
          key={label}
          title={label}
          tone="accent"
          busy={adjusting === label}
          disabled={adjusting !== null && adjusting !== label}
          help={`Make the reply ${label.toLowerCase()}`}
          onClick={() => onRun(label)}
        />
      ))}

      <div
        style={{
          position: 'relative',
          flex: '1 1 160px',
          minWidth: 150,
          display: 'flex',
          alignItems: 'center',
        }}
      >
        <LineField
          label="Say what to change in the reply"
          value={adjustLine}
          onChange={onAdjustLineChange}
          placeholder="or say what to change"
          typeStyle="note"
          disabled={adjusting !== null}
          trailingInset={typed || isCustomAdjusting ? 76 : 0}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && typed) {
              e.preventDefault();
              onRun(typed);
            }
          }}
        />
        <div
          style={{
            position: 'absolute',
            right: 0,
            display: 'inline-flex',
            alignItems: 'center',
          }}
        >
          {isCustomAdjusting ? (
            <span
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: 6,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <ProgressDot decorative />
              <span>Changing…</span>
            </span>
          ) : typed ? (
            <TextButton
              title="Change it"
              tone="accent"
              help="Apply change, Enter"
              onClick={() => onRun(typed)}
            />
          ) : null}
        </div>
      </div>
    </div>
  );
}

// MARK: - Inline Editable Task Strip (strictly read-only quoted deadline per CONTRACT.md)

interface InlineTaskStripProps {
  readonly row: InboxRow;
  readonly projects: readonly string[];
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onSave: (values: {
    title: string;
    project: string | null;
    priority: TaskPriority;
    includeDeadline: boolean;
  }) => Promise<void>;
  readonly onCancel: () => void;
}

function InlineTaskStrip({
  row,
  projects,
  now,
  is24Hour,
  onSave,
  onCancel,
}: InlineTaskStripProps): React.ReactElement {
  const ink = useInk();
  const brief = getFreshBrief(row);
  const [title, setTitle] = useState(brief?.task.title || row.thread.subject);
  const [project, setProject] = useState<string>(brief?.task.project ?? '__none__');
  const [priority, setPriority] = useState<TaskPriority>(brief?.task.priority ?? 'medium');
  const [includeDeadline, setIncludeDeadline] = useState<boolean>(Boolean(brief?.deadline));
  const [saving, setSaving] = useState(false);

  const bodySemibold = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  // Quoted deadline ONLY from freshBrief.deadline (CONTRACT.md: never invent dates!)
  const quotedDeadline = brief?.deadline ?? null;
  const deadlineInfo = quotedDeadline
    ? formatDeadlineInfo(quotedDeadline, now, is24Hour)
    : null;

  const projectOptions = useMemo<MenuOption[]>(() => {
    const names = new Set<string>(projects);
    if (brief?.task.project) names.add(brief.task.project);
    return [
      { value: '__none__', label: 'None' },
      ...Array.from(names).map((name) => ({
        value: name,
        label: name,
        dot: projectDot(ink, name) ?? undefined,
      })),
    ];
  }, [projects, brief?.task.project, ink]);

  const handleSubmit = async (): Promise<void> => {
    const cleanTitle = title.trim();
    if (!cleanTitle || saving) return;
    setSaving(true);
    try {
      await onSave({
        title: cleanTitle,
        project: project === '__none__' ? null : project,
        priority,
        includeDeadline: Boolean(quotedDeadline) && includeDeadline,
      });
    } finally {
      setSaving(false);
    }
  };

  return (
    <div
      data-testid="inline-task-strip"
      style={{
        paddingTop: SPACE.l,
        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
      }}
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
        <div
          style={{
            fontFamily: bodySemibold.fontFamily,
            fontSize: bodySemibold.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(ink.primary),
          }}
        >
          New task
        </div>
        <div
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {brief
            ? 'Filled in from the email. Change anything before adding it.'
            : 'Change anything before adding it.'}
        </div>
      </div>

      <FactRow label="Task">
        <BoxField
          label="Task title"
          value={title}
          onChange={setTitle}
          placeholder="What to do"
          autoFocus
          onKeyDown={(e) => {
            if (e.key === 'Enter') {
              e.preventDefault();
              void handleSubmit();
            } else if (e.key === 'Escape') {
              e.preventDefault();
              onCancel();
            }
          }}
        />
      </FactRow>

      {/* Strictly read-only quoted deadline with optional clear toggle (CONTRACT.md) */}
      <FactRow label="Due">
        {quotedDeadline && deadlineInfo ? (
          includeDeadline ? (
            <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: SPACE.s }}>
              <span
                data-testid="task-strip-deadline-badge"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  padding: '2px 8px',
                  borderRadius: ink.radius.compact,
                  backgroundColor: rgbaToCss(
                    withAlpha(
                      deadlineToneColor(ink, deadlineInfo.tone),
                      deadlineInfo.tone === 'plain' ? 0.1 : 0.14
                    )
                  ),
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  fontWeight: 600,
                  color: rgbaToCss(deadlineToneColor(ink, deadlineInfo.tone)),
                }}
              >
                {deadlineInfo.full}
              </span>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                from the email: “{quotedDeadline.quote}”
              </span>
              <TextButton
                title="No due date"
                tone="quiet"
                size="compact"
                onClick={() => setIncludeDeadline(false)}
              />
            </div>
          ) : (
            <div style={{ display: 'flex', flexWrap: 'wrap', alignItems: 'center', gap: SPACE.s }}>
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                No due date set.
              </span>
              <TextButton
                title={`Use ${deadlineInfo.short}`}
                tone="accent"
                size="compact"
                onClick={() => setIncludeDeadline(true)}
              />
            </div>
          )
        ) : (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            No date. The email doesn&apos;t give one, so none is set.
          </span>
        )}
      </FactRow>

      <FactRow label="Project">
        <Dropdown
          label="Project"
          value={project}
          options={projectOptions}
          onChange={setProject}
        />
      </FactRow>

      <FactRow label="Priority">
        <Dropdown
          label="Priority"
          value={priority}
          options={PRIORITY_OPTIONS}
          onChange={(val) => setPriority(val as TaskPriority)}
        />
      </FactRow>

      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, paddingTop: SPACE.xs }}>
        <MailButton
          title={saving ? 'Saving…' : 'Save'}
          role="primary"
          busy={saving}
          disabled={!title.trim()}
          help="Save task, Enter"
          onClick={() => void handleSubmit()}
        />
        <TextButton
          title="Cancel"
          tone="quiet"
          size="regular"
          help="Cancel, Esc"
          onClick={onCancel}
        />
      </div>
    </div>
  );
}

function FactRow({
  label,
  children,
}: {
  readonly label: string;
  readonly children: React.ReactNode;
}): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  return (
    <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
      <span
        style={{
          width: 68,
          flexShrink: 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </span>
      <div style={{ flex: 1, minWidth: 0 }}>{children}</div>
    </div>
  );
}

// MARK: - Inline Reply Draft Pane (fallback when shell doesn't pass renderDraftPane)

function InlineReplyDraftPane({
  row,
  draft,
  onUpdate,
  onPickDirection,
  onAdjust,
  onSend,
  onKeepAndClose,
  onDiscard,
}: {
  readonly row: InboxRow;
  readonly draft: ReturnType<typeof useApp>['replyDraft'];
  readonly onUpdate: ReturnType<typeof useApp>['updateReplyDraft'];
  readonly onPickDirection: (dir: string) => void;
  readonly onAdjust: (instruction: string) => Promise<void>;
  readonly onSend: (skipAttachmentCheck?: boolean) => void;
  readonly onKeepAndClose: () => void;
  readonly onDiscard: () => void;
}): React.ReactElement {
  const ink = useInk();
  const [adjustLine, setAdjustLine] = useState('');
  const [adjustingLabel, setAdjustingLabel] = useState<string | null>(null);

  const bodySemibold = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const senderName = rowPrimaryAddress(row).displayName;
  const freshBrief = getFreshBrief(row);
  const text = draft?.text ?? '';
  const hasMultipleRecipients =
    (row.thread.messages[row.thread.messages.length - 1]?.cc.length ?? 0) > 0 ||
    (row.thread.messages[row.thread.messages.length - 1]?.to.length ?? 0) > 1;
  const missingAttachment =
    (draft?.files.length ?? 0) === 0 &&
    (draft?.missingAttachmentPrompt || mentionsAttachment(text));

  const runAdjust = async (instruction: string): Promise<void> => {
    const clean = instruction.trim();
    if (!clean || !text.trim() || adjustingLabel) return;
    setAdjustingLabel(clean);
    try {
      await onAdjust(clean);
      if (clean === adjustLine.trim()) setAdjustLine('');
    } finally {
      setAdjustingLabel(null);
    }
  };

  return (
    <div
      data-testid="inline-reply-pane"
      style={{
        paddingTop: SPACE.l,
        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s }}>
        <span
          style={{
            fontFamily: bodySemibold.fontFamily,
            fontSize: bodySemibold.fontSizePx,
            fontWeight: 600,
            color: rgbaToCss(ink.primary),
          }}
        >
          Reply to {senderName}
        </span>
        {hasMultipleRecipients && draft && (
          <TextButton
            title={draft.replyAll ? 'Reply all' : 'Reply only'}
            tone="quiet"
            onClick={() => onUpdate({ replyAll: !draft.replyAll })}
          />
        )}
      </div>

      {freshBrief && freshBrief.directions.length > 0 && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.xl, rowGap: SPACE.s }}>
          {freshBrief.directions.map((dir) => (
            <Chip
              key={dir}
              kind="choice"
              title={dir}
              on={draft?.direction === dir}
              busy={Boolean(draft?.generating && draft.direction === dir)}
              onClick={() => onPickDirection(dir)}
            />
          ))}
        </div>
      )}

      <BoxField
        label={`Reply to ${senderName}`}
        value={text}
        onChange={(val) => onUpdate({ text: val, missingAttachmentPrompt: false })}
        multiline
        minHeight={160}
        rows={6}
        autoFocus
        placeholder={draft?.generating ? 'Drafting…' : 'Write your reply…'}
        onKeyDown={(e) => {
          if ((e.ctrlKey || e.metaKey) && e.key === 'Enter') {
            e.preventDefault();
            onSend(Boolean(draft?.missingAttachmentPrompt));
          } else if (e.key === 'Escape') {
            e.preventDefault();
            onKeepAndClose();
          }
        }}
      />

      {draft?.generating && (
        <div
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          <ProgressDot decorative />
          <span>Drafting reply…</span>
        </div>
      )}

      {missingAttachment && (
        <InfoCard tone="amber">
          <div
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.primary),
            }}
          >
            Your reply mentions an attachment, but no files are attached. Click{' '}
            <strong>Send anyway</strong> if you meant to send without one.
          </div>
        </InfoCard>
      )}

      {text.trim().length > 0 && (
        <QuickAdjustBar
          adjustLine={adjustLine}
          onAdjustLineChange={setAdjustLine}
          adjusting={draft?.adjusting ? adjustingLabel ?? 'Adjusting' : null}
          onRun={(inst) => void runAdjust(inst)}
        />
      )}

      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
        <MailButton
          title={draft?.missingAttachmentPrompt ? 'Send anyway' : 'Send'}
          icon={<Send size={13} strokeWidth={2} />}
          role="primary"
          disabled={!text.trim() || Boolean(draft?.generating)}
          help="Send reply, Ctrl+Enter"
          onClick={() => onSend(Boolean(draft?.missingAttachmentPrompt))}
        />
        <TextButton
          title="Keep & close"
          tone="quiet"
          size="regular"
          help="Keep draft and close, Esc"
          onClick={onKeepAndClose}
        />
        <div style={{ flex: 1 }} />
        <TextButton
          title="Discard draft"
          tone="destructive"
          size="regular"
          onClick={onDiscard}
        />
      </div>
    </div>
  );
}

// MARK: - Attachment Chip(.file) Row

function AttachmentRow({
  attachments,
  busyId,
  onOpen,
  onSave,
  onSaveAll,
}: {
  readonly attachments: readonly MailAttachment[];
  readonly busyId: string | null;
  readonly onOpen: (att: MailAttachment) => void;
  readonly onSave: (att: MailAttachment) => void;
  readonly onSaveAll: () => void;
}): React.ReactElement {
  return (
    <div
      data-testid="attachments-row"
      style={{
        display: 'flex',
        flexWrap: 'wrap',
        alignItems: 'center',
        gap: SPACE.s,
        paddingTop: SPACE.xs,
      }}
    >
      {attachments.map((att) => (
        <div
          key={att.id}
          style={{ display: 'inline-flex', alignItems: 'center', gap: 2, maxWidth: '100%' }}
        >
          <Chip
            kind="file"
            title={att.name}
            icon="doc"
            detail={formatFileSize(att.size)}
            busy={busyId === att.id}
            help={`Open ${att.name} (${formatFileSize(att.size)}) — quarantined for safety`}
            onClick={() => onOpen(att)}
          />
          <IconButton
            icon={<Download size={13} strokeWidth={1.85} />}
            label={`Save ${att.name}`}
            help={`Save ${att.name}`}
            disabled={busyId === att.id}
            onClick={() => onSave(att)}
          />
        </div>
      ))}
      {attachments.length >= 2 && (
        <TextButton
          title="Save all"
          tone="accent"
          help="Save all attachments in this message"
          onClick={onSaveAll}
          style={{ marginLeft: SPACE.xs }}
        />
      )}
    </div>
  );
}

/** Keep menus inside the clipped reading sheet as its width or toolbar arrangement changes. */
function useReadingMenuBounds(): React.RefObject<HTMLDivElement> {
  const ref = useRef<HTMLDivElement>(null);
  useLayoutEffect(() => {
    const menu = ref.current;
    const pane = menu?.closest<HTMLElement>('[data-testid="reading-pane"]');
    if (!menu || !pane) return; // List popovers already have a viewport-relative anchor.
    const fit = (): void => {
      menu.style.translate = '';
      const bounds = pane.getBoundingClientRect();
      const rect = menu.getBoundingClientRect();
      const shift = Math.max(bounds.left + SPACE.s - rect.left, Math.min(0, bounds.right - SPACE.s - rect.right));
      menu.style.translate = `${shift}px`;
    };
    fit();
    if (typeof ResizeObserver === 'undefined') return;
    const observer = new ResizeObserver(fit);
    observer.observe(pane);
    observer.observe(menu);
    return () => observer.disconnect();
  }, []);
  return ref;
}

// MARK: - Keyboard-navigable Snooze Floating Menu (Later today, Tomorrow morning, This weekend, Next week, Pick date/time)

export function SnoozeFloatingMenu({
  now,
  preferences,
  onClose,
  onPick,
}: {
  readonly now: Date;
  readonly preferences: ReturnType<typeof useApp>['preferences'];
  readonly onClose?: () => void;
  readonly onPick: (untilIso: string) => void;
}): React.ReactElement {
  const menuRef = useReadingMenuBounds();
  const ink = useInk();
  const [pickingCustom, setPickingCustom] = useState(false);
  const [selectedIndex, setSelectedIndex] = useState(0);
  const [customDate, setCustomDate] = useState(() => {
    const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    const y = tomorrow.getFullYear();
    const m = String(tomorrow.getMonth() + 1).padStart(2, '0');
    const d = String(tomorrow.getDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
  });
  const [customTime, setCustomTime] = useState('09:00');
  const [customError, setCustomError] = useState<string | null>(null);

  const presets = useMemo(() => computeSnoozePresets(now, preferences), [now, preferences]);
  const totalMenuCount = presets.length + 1; // presets + Pick date/time
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  // ArrowUp / ArrowDown / Enter keyboard navigation matching macOS handleSnoozeMenu
  useEffect(() => {
    if (pickingCustom) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        e.stopPropagation();
        setSelectedIndex((prev) => (prev + 1) % totalMenuCount);
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        setSelectedIndex((prev) => (prev - 1 + totalMenuCount) % totalMenuCount);
      } else if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        if (selectedIndex < presets.length) {
          onPick(presets[selectedIndex].iso);
        } else {
          setPickingCustom(true);
        }
      } else if (e.key === 'Escape' && onClose) {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    document.addEventListener('keydown', onKey, true);
    return () => document.removeEventListener('keydown', onKey, true);
  }, [pickingCustom, totalMenuCount, selectedIndex, presets, onPick, onClose]);

  const submitCustom = (): void => {
    const day = parseIsoDate(customDate);
    if (!day) {
      setCustomError('Pick a valid date.');
      return;
    }
    const [hh, mm] = customTime.split(':').map(Number);
    if (!Number.isFinite(hh) || !Number.isFinite(mm)) {
      setCustomError('Pick a valid time.');
      return;
    }
    const chosen = new Date(day.getFullYear(), day.getMonth(), day.getDate(), hh, mm, 0, 0);
    if (chosen.getTime() <= Date.now()) {
      setCustomError('Choose a time in the future.');
      return;
    }
    setCustomError(null);
    onPick(chosen.toISOString());
  };

  return (
    <div
      ref={menuRef}
      data-testid="snooze-floating-menu"
      style={{
        position: 'absolute',
        top: '100%',
        left: 0,
        marginTop: SPACE.xs,
        zIndex: 80,
      }}
    >
      <FloatingCard width={290} role="menu" aria-label="Snooze until">
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <div
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.secondary),
              paddingLeft: SPACE.xs,
              paddingBottom: SPACE.xs,
            }}
          >
            Snooze until
          </div>

          {presets.map((preset, idx) => (
            <button
              key={preset.id}
              type="button"
              role="menuitem"
              onClick={() => onPick(preset.iso)}
              onMouseEnter={() => setSelectedIndex(idx)}
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: SPACE.s,
                width: '100%',
                minHeight: HEIGHT.compact,
                paddingLeft: SPACE.s,
                paddingRight: SPACE.s,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: !pickingCustom && selectedIndex === idx ? rgbaToCss(ink.hover) : 'transparent',
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span>{preset.label}</span>
              <span
                className="woozy-tabular-nums"
                style={{ color: rgbaToCss(ink.secondary), fontSize: 13 }}
              >
                {preset.hint}
              </span>
            </button>
          ))}

          <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 0' }} />

          {!pickingCustom ? (
            <button
              type="button"
              role="menuitem"
              onClick={() => setPickingCustom(true)}
              onMouseEnter={() => setSelectedIndex(presets.length)}
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                width: '100%',
                minHeight: HEIGHT.compact,
                paddingLeft: SPACE.s,
                paddingRight: SPACE.s,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: selectedIndex === presets.length ? rgbaToCss(ink.hover) : 'transparent',
                color: rgbaToCss(ink.accentText),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: 600,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span>Pick date/time</span>
            </button>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s, paddingTop: SPACE.xs }}>
              <div style={{ display: 'flex', gap: SPACE.s }}>
                <input
                  type="date"
                  aria-label="Snooze date"
                  value={customDate}
                  onChange={(e) => {
                    setCustomDate(e.target.value);
                    setCustomError(null);
                  }}
                  style={{
                    flex: 1,
                    minWidth: 0,
                    height: HEIGHT.compact,
                    padding: '0 8px',
                    borderRadius: ink.radius.compact,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    backgroundColor: rgbaToCss(ink.paper),
                    color: rgbaToCss(ink.primary),
                    fontFamily: noteTypo.fontFamily,
                    fontSize: 13,
                  }}
                />
                <input
                  type="time"
                  aria-label="Snooze time"
                  value={customTime}
                  onChange={(e) => {
                    setCustomTime(e.target.value);
                    setCustomError(null);
                  }}
                  style={{
                    width: 96,
                    height: HEIGHT.compact,
                    padding: '0 8px',
                    borderRadius: ink.radius.compact,
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    backgroundColor: rgbaToCss(ink.paper),
                    color: rgbaToCss(ink.primary),
                    fontFamily: noteTypo.fontFamily,
                    fontSize: 13,
                  }}
                />
              </div>
              {customError && (
                <span style={{ fontFamily: noteTypo.fontFamily, fontSize: 12, color: rgbaToCss(ink.red) }}>
                  {customError}
                </span>
              )}
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
                <MailButton title="Snooze" role="primary" size="compact" onClick={submitCustom} />
                <TextButton title="Back" tone="quiet" onClick={() => setPickingCustom(false)} />
              </div>
            </div>
          )}
        </div>
      </FloatingCard>
    </div>
  );
}

// MARK: - Keyboard-navigable Follow-Up Floating Menu (opened by `W` shortcut or Remind me button)

export function FollowUpFloatingMenu({
  now,
  hasActive = false,
  onClear,
  onClose,
  onPick,
}: {
  readonly now: Date;
  readonly hasActive?: boolean;
  readonly onClear?: () => void;
  readonly onClose: () => void;
  readonly onPick: (dueIso: string) => void;
}): React.ReactElement {
  const menuRef = useReadingMenuBounds();
  const ink = useInk();
  const [selectedIndex, setSelectedIndex] = useState(0);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const presets = useMemo(() => computeFollowUpPresets(now), [now]);
  const totalCount = presets.length + (hasActive && onClear ? 1 : 0);

  useEffect(() => {
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'ArrowDown') {
        e.preventDefault();
        e.stopPropagation();
        setSelectedIndex((prev) => (prev + 1) % totalCount);
      } else if (e.key === 'ArrowUp') {
        e.preventDefault();
        e.stopPropagation();
        setSelectedIndex((prev) => (prev - 1 + totalCount) % totalCount);
      } else if (e.key === 'Enter') {
        e.preventDefault();
        e.stopPropagation();
        if (selectedIndex < presets.length) {
          onClose();
          onPick(presets[selectedIndex].iso);
        } else if (hasActive && onClear) {
          onClear();
        }
      } else if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        onClose();
      }
    };
    document.addEventListener('keydown', onKey, true);
    return () => document.removeEventListener('keydown', onKey, true);
  }, [totalCount, selectedIndex, presets, hasActive, onClear, onClose, onPick]);

  return (
    <div
      ref={menuRef}
      data-testid="followup-floating-menu"
      style={{
        position: 'absolute',
        top: '100%',
        left: 0,
        marginTop: SPACE.xs,
        zIndex: 80,
      }}
    >
      <FloatingCard width={244} role="menu" aria-label="Remind me if no reply">
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <div
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.secondary),
              paddingLeft: SPACE.xs,
              paddingBottom: SPACE.xs,
            }}
          >
            Remind me if no reply
          </div>
          {presets.map((p, idx) => (
            <button
              key={p.id}
              type="button"
              role="menuitem"
              onClick={() => {
                onClose();
                onPick(p.iso);
              }}
              onMouseEnter={() => setSelectedIndex(idx)}
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                width: '100%',
                minHeight: HEIGHT.compact,
                paddingLeft: SPACE.s,
                paddingRight: SPACE.s,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: selectedIndex === idx ? rgbaToCss(ink.hover) : 'transparent',
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span>{p.label}</span>
              <span style={{ color: rgbaToCss(ink.secondary), fontSize: 12 }}>{p.hint}</span>
            </button>
          ))}
          {hasActive && onClear && (
            <>
              <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 0' }} />
              <button
                type="button"
                role="menuitem"
                onClick={onClear}
                onMouseEnter={() => setSelectedIndex(presets.length)}
                className="woozy-focusable"
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  width: '100%',
                  minHeight: HEIGHT.compact,
                  paddingLeft: SPACE.s,
                  paddingRight: SPACE.s,
                  border: 'none',
                  borderRadius: ink.radius.compact,
                  backgroundColor:
                    selectedIndex === presets.length ? rgbaToCss(ink.hover) : 'transparent',
                  color: rgbaToCss(ink.accentText),
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  fontWeight: 600,
                  cursor: 'pointer',
                  textAlign: 'left',
                }}
              >
                Done waiting
              </button>
            </>
          )}
        </div>
      </FloatingCard>
    </div>
  );
}

// MARK: - More Actions Popover Menu (NEVER Delete/Trash!)

function MoreActionsMenu({
  row,
  now,
  onClose,
  onForward,
  onToggleUnread,
  onToggleHandled,
  onSetFollowUp,
  onPrint,
  onSavePdf,
  onOpenBrowser,
}: {
  readonly row: InboxRow;
  readonly now: Date;
  readonly onClose: () => void;
  readonly onForward: () => void;
  readonly onToggleUnread: () => void;
  readonly onToggleHandled: () => void;
  readonly onSetFollowUp: (iso: string) => void;
  readonly onPrint: () => void;
  readonly onSavePdf: () => void;
  readonly onOpenBrowser?: () => void;
}): React.ReactElement {
  const menuRef = useReadingMenuBounds();
  const ink = useInk();
  const [hovered, setHovered] = useState<string | null>(null);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const followUpPresets = useMemo(() => computeFollowUpPresets(now), [now]);
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));

  const item = (
    id: string,
    label: string,
    onClick: () => void,
    trailing?: React.ReactNode
  ): React.ReactElement => (
    <button
      key={id}
      type="button"
      role="menuitem"
      onClick={() => {
        onClose();
        onClick();
      }}
      onMouseEnter={() => setHovered(id)}
      onMouseLeave={() => setHovered((p) => (p === id ? null : p))}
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
        backgroundColor: hovered === id ? rgbaToCss(ink.hover) : 'transparent',
        color: rgbaToCss(ink.primary),
        fontFamily: noteTypo.fontFamily,
        fontSize: noteTypo.fontSizePx,
        cursor: 'pointer',
        textAlign: 'left',
        whiteSpace: 'nowrap',
      }}
    >
      <span>{label}</span>
      {trailing}
    </button>
  );

  return (
    <div
      ref={menuRef}
      role="menu"
      aria-label="More email actions"
      style={{
        position: 'absolute',
        top: '100%',
        right: 0,
        marginTop: SPACE.xs,
        minWidth: 215,
        padding: SPACE.xs,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 80,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.hair,
      }}
    >
      {item('forward', 'Forward', onForward, <span style={{ color: rgbaToCss(ink.secondary), fontSize: 12 }}>F</span>)}
      {item(
        'unread',
        row.thread.isUnread ? 'Mark read' : 'Mark unread',
        onToggleUnread,
        <span style={{ color: rgbaToCss(ink.secondary), fontSize: 12 }}>U</span>
      )}
      {row.isHandled && item('not-handled', 'Mark as not handled', onToggleHandled)}

      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />

      {followUpPresets.map((p) =>
        item(p.id, `Remind me ${p.label.toLowerCase()}`, () => onSetFollowUp(p.iso))
      )}

      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />

      {item('print', 'Print…', onPrint, <span style={{ color: rgbaToCss(ink.secondary), fontSize: 11.5 }}>Ctrl+P</span>)}
      {item('pdf', 'Save as PDF…', onSavePdf)}

      {onOpenBrowser && (
        <>
          <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), margin: '4px 6px' }} />
          {item(
            'browser',
            row.account.kind === 'gmail'
              ? 'Open in Gmail'
              : row.account.kind === 'outlook'
                ? 'Open in Outlook'
                : 'Open in browser',
            onOpenBrowser,
            <ExternalLink size={12} strokeWidth={1.75} color={rgbaToCss(ink.secondary)} />
          )}
        </>
      )}
    </div>
  );
}
