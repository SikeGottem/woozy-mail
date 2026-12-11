// Mail Reading Pane sheet: sticky glass toolbar, subject/sender header, Invite RSVP card, AI Brief + Task Strip, Linked Task + post-reply DonePrompt, Waiting Reply + Quick Adjust, sandboxed HTML messages, attachments, Snooze menu, and Idle Empty pane.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  CalendarPlus,
  CheckCheck,
  Download,
  ExternalLink,
  Inbox as InboxIcon,
  PanelRightOpen,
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
  ParkedDraft,
  Predraft,
  TaskPriority,
} from '../../types/models';
import { formatIsoDate, mentionsAttachment, parseIsoDate } from '../../utils/dateParser';
import { EmailHtmlFrame } from './EmailHtmlFrame';
import {
  briefEventToRange,
  checkCalendarConflict,
  computeFollowUpPresets,
  computeSnoozePresets,
  extractSafeUnsubscribeUrl,
  firstSentence,
  formatBriefEventWhen,
  formatDeadlineInfo,
  formatFileSize,
  formatFullTime,
  formatInvitationWhen,
  formatSnoozeUntil,
  getWoozyPlatformApi,
  is24HourClock,
  openExternalUrlSafely,
  rowPrimaryAddress,
} from './mailHelpers';

export interface ReadingPaneProps {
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

// Module-level Undo-send hold timers keyed by threadKey so navigating away never drops an outgoing reply
// and concurrent sends on different threads never overwrite each other (UX-031).
const activeWaitingSendTimers = new Map<string, ReturnType<typeof setTimeout>>();

interface WaitingReplyViewModel {
  readonly kind: 'parked' | 'predraft';
  readonly text: string;
  readonly saying: string | null;
  readonly replyAll: boolean;
  readonly files: ParkedDraft['files'];
  readonly answering: string | null;
  readonly maySent: boolean;
  readonly newerSince: boolean;
  readonly calendarNote: string | null;
}

export function ReadingPane({
  compact = false,
  snoozeMenuOpen: controlledSnoozeOpen,
  onSnoozeMenuOpenChange,
  followUpMenuOpen: controlledFollowUpOpen,
  onFollowUpMenuOpenChange,
  showTodayToggle = false,
  onShowToday,
  renderDraftPane,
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
    completeLinkedTask,
    undoLinkedTask,
    setActivePlace,
    setCalendarAnchorDate,
    refreshTasksAndProjects,
    predrafts,
    parkedDrafts,
    scheduledSends,
    cancelScheduledSend,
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
    linkWarning,
    setLinkWarning,
    pushToast,
  } = app;

  const is24 = is24HourClock(preferences);
  const rootRef = useRef<HTMLDivElement | null>(null);
  const [paneWidth, setPaneWidth] = useState(760);
  const [internalSnoozeOpen, setInternalSnoozeOpen] = useState(false);
  const [internalFollowUpOpen, setInternalFollowUpOpen] = useState(false);
  const [moreMenuOpen, setMoreMenuOpen] = useState(false);
  const [hoverUrlLine, setHoverUrlLine] = useState<string | null>(null);
  const [unfoldedMessages, setUnfoldedMessages] = useState<Record<string, boolean>>({});
  const [addedEventByThread, setAddedEventByThread] = useState<Record<string, string>>({});
  const [addingCalendarEvent, setAddingCalendarEvent] = useState(false);
  const [localDonePromptKey, setLocalDonePromptKey] = useState<string | null>(null);
  const [rsvpStateByThread, setRsvpStateByThread] = useState<
    Record<string, { answer: InviteAnswer | null; sending: InviteAnswer | null }>
  >({});
  const [waitingOverrides, setWaitingOverrides] = useState<Record<string, ParkedDraft | null>>({});
  const [unsubscribeConfirming, setUnsubscribeConfirming] = useState(false);
  const [busyAttachmentId, setBusyAttachmentId] = useState<string | null>(null);
  const [downloadedAttachments, setDownloadedAttachments] = useState<
    Record<string, { localPath: string; name: string }>
  >({});

  const moreMenuRef = useRef<HTMLDivElement | null>(null);
  const snoozeWrapRef = useRef<HTMLDivElement | null>(null);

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

  // Track pane width for responsive gutter (20px < 560px, 32px >= 560px) and toolbar compact mode
  useEffect(() => {
    const el = rootRef.current;
    if (!el) return;
    const measure = (): void => {
      if (el.clientWidth > 0) setPaneWidth(el.clientWidth);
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
    setUnsubscribeConfirming(false);
  }, [openThreadKey, setSnoozeOpen, setFollowUpOpen]);

  // Dismiss popovers on outside click / Esc (capture phase + stopPropagation so Esc never closes the email!)
  useEffect(() => {
    if (!moreMenuOpen && !snoozeOpen && !followUpOpen) return;
    const onDown = (e: MouseEvent): void => {
      if (moreMenuOpen && moreMenuRef.current && !moreMenuRef.current.contains(e.target as Node)) {
        setMoreMenuOpen(false);
      }
      if (followUpOpen && moreMenuRef.current && !moreMenuRef.current.contains(e.target as Node)) {
        setFollowUpOpen(false);
      }
      if (snoozeOpen && snoozeWrapRef.current && !snoozeWrapRef.current.contains(e.target as Node)) {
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
    () => Boolean(row && archivedRows.some((r) => r.id === row.id)),
    [row, archivedRows]
  );

  const invite: Invitation | null = useMemo(() => {
    if (!row || !openThreadDetail || openThreadDetail.row.id !== row.id) return null;
    return openThreadDetail.invite;
  }, [row, openThreadDetail]);

  const messagesHtml = useMemo(() => {
    if (!row || !openThreadDetail || openThreadDetail.row.id !== row.id) return {};
    return openThreadDetail.messagesHtml;
  }, [row, openThreadDetail]);

  // Compute waiting reply (parked draft or predraft, respecting local adjustment/discard overrides)
  const waitingReply: WaitingReplyViewModel | null = useMemo(() => {
    if (!row) return null;
    const lastIncoming = [...row.thread.messages].reverse().find((m) => !m.isFromMe);
    const hasOverride = Object.prototype.hasOwnProperty.call(waitingOverrides, row.id);
    if (hasOverride) {
      const ov = waitingOverrides[row.id];
      if (!ov) return null;
      return {
        kind: 'parked',
        text: ov.text,
        saying: null,
        replyAll: ov.replyAll,
        files: ov.files,
        answering: ov.answering,
        maySent: ov.maySent,
        newerSince: Boolean(ov.answering && lastIncoming && ov.answering !== lastIncoming.id),
        calendarNote: null,
      };
    }

    const parked: ParkedDraft | undefined = parkedDrafts[row.id];
    if (parked && parked.text.trim()) {
      return {
        kind: 'parked',
        text: parked.text,
        saying: null,
        replyAll: parked.replyAll,
        files: parked.files,
        answering: parked.answering,
        maySent: parked.maySent,
        newerSince: Boolean(
          parked.answering && lastIncoming && parked.answering !== lastIncoming.id
        ),
        calendarNote: null,
      };
    }

    const predraft: Predraft | undefined = predrafts[row.id];
    if (predraft && predraft.text.trim()) {
      return {
        kind: 'predraft',
        text: predraft.text,
        saying: predraft.line || predraft.chip,
        replyAll: preferences.replyDefault === 'replyAll',
        files: [],
        answering: predraft.messageId,
        maySent: false,
        newerSince: Boolean(lastIncoming && predraft.messageId !== lastIncoming.id),
        calendarNote: predraft.calendar,
      };
    }
    return null;
  }, [row, waitingOverrides, parkedDrafts, predrafts, preferences.replyDefault]);

  const scheduledForThread = useMemo(
    () => (row ? scheduledSends.find((s) => s.threadKey === row.id) ?? null : null),
    [row, scheduledSends]
  );

  // Next email needing you for idle state & DonePrompt
  const nextNeedingRow = useMemo(() => {
    return (
      mailRows.find(
        (r) =>
          r.id !== openThreadKey &&
          !r.thread.isBulk &&
          !r.thread.isReplied &&
          !r.isHandled &&
          r.brief?.kind === 'needsYou'
      ) ?? null
    );
  }, [mailRows, openThreadKey]);

  const nextNeedingName = nextNeedingRow ? rowPrimaryAddress(nextNeedingRow).displayName : null;

  const gutter = paneWidth < 560 ? EDGE.gutterCompact : EDGE.gutter;
  const now = useMemo(() => new Date(), [openThreadKey, mailRows.length]);

  // Calendar conflict check for brief event (declared before early return to obey Rules of Hooks)
  const briefEventConflict = useMemo(() => {
    const ev = row?.brief?.event;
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
  }, [row, invite, calendarEvents, hiddenCalendarIds, is24]);

  // Calendar conflict check for invitation (declared before early return to obey Rules of Hooks)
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

  // Add brief event to calendar in 1 click (or switch to Calendar with prefilled EventFormCard if no range/calendar)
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

  // Forward open thread via compose
  const handleForward = useCallback(() => {
    if (!row) return;
    const latest = row.thread.messages[row.thread.messages.length - 1];
    openCompose({
      accountId: row.account.id,
      subject: row.thread.subject.startsWith('Fwd:')
        ? row.thread.subject
        : `Fwd: ${row.thread.subject}`,
      body: `\n\n---------- Forwarded message ---------\nFrom: ${
        latest?.from.displayName ?? ''
      } <${latest?.from.email ?? ''}>\nSubject: ${row.thread.subject}\n\n${
        latest?.bodyText ?? ''
      }`,
    });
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

  // Batch save all attachments via single native folder picker when available (UX-011)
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

  // Send directly from WaitingReplyCard with Undo-send hold (CONTRACT.md explicit click only).
  // Timers live in module-level `activeWaitingSendTimers` keyed by threadKey so navigating away
  // never drops a pending send and concurrent sends never overwrite each other (UX-031).
  const handleSendWaitingReply = useCallback(
    async (targetRow: InboxRow, waiting: WaitingReplyViewModel, skipAttachmentCheck: boolean) => {
      const execute = async (): Promise<void> => {
        try {
          await bridge.mail.sendReply({
            threadKey: targetRow.id,
            body: waiting.text,
            replyAll: waiting.replyAll,
            files: waiting.files,
            answering: waiting.answering,
            skipAttachmentCheck,
          });
          await bridge.mail.draftsDeleteReply(targetRow.id).catch(() => {});
          setWaitingOverrides((prev) => ({ ...prev, [targetRow.id]: null }));
          // CONTRACT.md: Never auto-complete linked task — show explicit "Is it done?" prompt!
          if (targetRow.link && !targetRow.link.done) {
            setLocalDonePromptKey(targetRow.id);
          }
          pushToast({ text: 'Reply sent', tone: 'done' });
        } catch (err) {
          setWaitingOverrides((prev) => {
            const copy = { ...prev };
            delete copy[targetRow.id];
            return copy;
          });
          pushToast({
            text: err instanceof Error ? err.message : 'Reply could not be sent.',
            tone: 'failed',
          });
        }
      };

      // Hide card immediately on explicit click
      setWaitingOverrides((prev) => ({ ...prev, [targetRow.id]: null }));

      const holdMs = preferences.undoSendSeconds * 1000;
      if (holdMs <= 0) {
        await execute();
        return;
      }

      const existingTimer = activeWaitingSendTimers.get(targetRow.id);
      if (existingTimer) {
        clearTimeout(existingTimer);
        activeWaitingSendTimers.delete(targetRow.id);
      }

      const recipientName = rowPrimaryAddress(targetRow).displayName;
      const timer = setTimeout(() => {
        activeWaitingSendTimers.delete(targetRow.id);
        void execute();
      }, holdMs);
      activeWaitingSendTimers.set(targetRow.id, timer);

      pushToast({
        text: `Sending reply to ${recipientName}…`,
        tone: 'note',
        action: 'Undo',
        durationMs: holdMs,
        countdown: true,
        onAction: () => {
          const pending = activeWaitingSendTimers.get(targetRow.id);
          if (pending) {
            clearTimeout(pending);
            activeWaitingSendTimers.delete(targetRow.id);
          }
          setWaitingOverrides((prev) => ({
            ...prev,
            [targetRow.id]: {
              text: waiting.text,
              replyAll: waiting.replyAll,
              files: waiting.files,
              answering: waiting.answering,
              maySent: waiting.maySent,
            },
          }));
          pushToast({ text: 'Send cancelled — draft kept', tone: 'note' });
        },
      });
    },
    [bridge.mail, preferences.undoSendSeconds, pushToast]
  );

  // Idle Empty Pane when no thread is open
  if (!row) {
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
            maxWidth: READING_COLUMN_MAX,
            margin: '0 auto',
            paddingLeft: gutter,
            paddingRight: gutter,
            paddingTop: SPACE.l,
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'flex-start',
            gap: SPACE.s,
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
                    <MailButton
                      title="Connect account"
                      role="primary"
                      onClick={() => {
                        setAccountsModalOpen(true);
                      }}
                    />
                  </div>
                </InfoCard>
              </div>
            </>
          ) : needsYouCount === 0 ? (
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
              All clear
            </h2>
          ) : (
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
                {needsYouCount === 1 ? '1 email needs you' : `${needsYouCount} emails need you`}
              </h2>
              {nextNeedingRow && nextNeedingName && (
                <TextButton
                  title={`Next: ${nextNeedingName}`}
                  tone="accent"
                  size="regular"
                  help={`Next: ${nextNeedingName}, N`}
                  onClick={() => void selectThread(nextNeedingRow.id)}
                />
              )}
            </>
          )}
        </div>
      </div>
    );
  }

  // Open Thread Rendering
  const primaryFrom = rowPrimaryAddress(row);
  const brief = row.brief;
  const deadline = brief?.deadline
    ? formatDeadlineInfo(brief.deadline, now, is24)
    : null;
  const showBriefCard =
    Boolean(brief && !row.thread.isBulk) ||
    Boolean(brief?.event && !invite) ||
    Boolean(row.event && !invite) ||
    Boolean(row.thread.isBulk && brief?.deadline);
  const latestMessage = row.thread.messages[row.thread.messages.length - 1];
  const unsubscribeUrl = extractSafeUnsubscribeUrl(latestMessage?.listUnsubscribe);
  const showDonePrompt =
    Boolean(row.link && !row.link.done) &&
    (donePromptThreadKey === row.id || localDonePromptKey === row.id);
  const plainTextPref = plainTextByThread[row.id] ?? preferences.plainTextFirst;
  // Remote images honor Settings › Mail › Remote images ('load' vs default 'block' until explicit user click)
  const remoteImagesLoaded =
    preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id]);

  const addedEventId = addedEventByThread[row.id] ?? row.event?.created.id ?? null;

  const currentRsvp = rsvpStateByThread[row.id]?.answer ?? invite?.myAnswer ?? null;
  const sendingRsvp = rsvpStateByThread[row.id]?.sending ?? null;

  const canMarkHandled = !row.isHandled && !row.thread.isBulk && !isArchivedRow;
  const showToolbarAddCalendar = !addedEventId && !brief?.event && !invite;

  // Dynamically switch ToolGroup to compact icon-only mode before any button clips off the right edge (HIGH-01).
  const toolButtonCount =
    1 +
    (!isArchivedRow ? 1 : 0) +
    (canMarkHandled ? 1 : 0) +
    (!row.link ? 1 : 0) +
    (showToolbarAddCalendar ? 1 : 0);
  const perToolWordWidth = ink.style.label.uppercase ? 132 : 118;
  const requiredWordToolbarWidth = Math.round(
    (260 + toolButtonCount * perToolWordWidth + (showTodayToggle ? 44 : 0)) *
      Math.max(1, ink.face.sizeScale)
  );
  const toolbarShowsWords = paneWidth >= requiredWordToolbarWidth;

  const messages = row.thread.messages;
  const foldableCount = messages.length >= 3 ? messages.length - 2 : 0;
  const hasAnyFolded =
    foldableCount > 0 &&
    messages.slice(0, foldableCount).some((m) => !unfoldedMessages[m.id]);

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
            gap: SPACE.m,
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
              {/* One Primary action: Reply (keeps word at every width) */}
              <MailButton
                title={row.thread.isReplied ? 'Reply again' : 'Reply'}
                icon="arrowshape.turn.up.left"
                role="primary"
                help="Reply, R"
                onClick={() => startReply(row.id)}
              />

              {/* Glass / Solid Action ToolGroup: all words OR all icons, never mixed */}
              <ToolGroup>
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
                      onClick={() => setSnoozeOpen(!snoozeOpen)}
                    />
                    {snoozeOpen && (
                      <SnoozeFloatingMenu
                        now={now}
                        preferences={preferences}
                        onPick={(iso) => {
                          setSnoozeOpen(false);
                          void snoozeThread(row.id, iso);
                        }}
                      />
                    )}
                  </div>
                )}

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

              {/* More Menu & Follow-Up (`W`) Menu */}
              <div ref={moreMenuRef} style={{ position: 'relative', display: 'inline-flex' }}>
                <IconButton
                  icon="ellipsis"
                  label="More actions"
                  help="Forward, mark unread, open in browser"
                  size="regular"
                  on={moreMenuOpen}
                  onClick={() => {
                    setFollowUpOpen(false);
                    setMoreMenuOpen((o) => !o);
                  }}
                />
                {followUpOpen && !moreMenuOpen && (
                  <FollowUpFloatingMenu
                    now={now}
                    onClose={() => setFollowUpOpen(false)}
                    onPick={(iso) => {
                      setFollowUpOpen(false);
                      void setFollowUp(row.id, iso);
                    }}
                  />
                )}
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
                    onPrint={() => {
                      const platform = getWoozyPlatformApi();
                      if (platform?.printPage) {
                        void platform.printPage();
                      } else if (typeof window.print === 'function') {
                        window.print();
                      }
                    }}
                    onSavePdf={() => {
                      const platform = getWoozyPlatformApi();
                      if (platform?.saveAsPdf) {
                        void platform.saveAsPdf(`${row.thread.subject}.pdf`);
                      } else {
                        pushToast({ text: 'PDF export is available in the desktop app.', tone: 'note' });
                      }
                    }}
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
          {/* Subject Header (22px bold, wraps) + Star IconButton (amber when set) */}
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
                {row.account.label} ({row.account.kind})
              </span>
            </div>
          </div>

          {/* Safe RFC 2369 List-Unsubscribe line (never parses body links, confirms explicitly) */}
          {unsubscribeUrl && (
            <div
              style={{
                marginTop: SPACE.xs,
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.s,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {unsubscribeConfirming ? (
                <>
                  <span>Open unsubscribe page for {primaryFrom.displayName}?</span>
                  <TextButton
                    title="Unsubscribe"
                    tone="accent"
                    leaves
                    onClick={() => {
                      setUnsubscribeConfirming(false);
                      void openExternalUrlSafely(unsubscribeUrl);
                    }}
                  />
                  <TextButton
                    title="Cancel"
                    tone="quiet"
                    onClick={() => setUnsubscribeConfirming(false)}
                  />
                </>
              ) : (
                <TextButton
                  title="Unsubscribe"
                  tone="quiet"
                  help="Uses the sender's List-Unsubscribe header"
                  onClick={() => setUnsubscribeConfirming(true)}
                />
              )}
            </div>
          )}

          {/* Calendar Invite RSVP Card (Accept / Maybe / Decline with conflict check) */}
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
                                pushToast({ text: `Responded: ${ans}`, tone: 'done' });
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

          {/* AI Brief InfoCard */}
          {showBriefCard && brief ? (
            <div style={{ marginTop: SPACE.l }} data-testid="ai-brief-card">
              <InfoCard>
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
                  {/* One-line summary (`want`) */}
                  {!row.thread.isBulk && brief.want && (
                    <div
                      style={{
                        fontFamily: bodyTypo.fontFamily,
                        fontSize: bodyTypo.fontSizePx,
                        lineHeight: bodyTypo.lineHeightCss,
                        color: rgbaToCss(ink.primary),
                        userSelect: 'text',
                      }}
                    >
                      {brief.want}
                    </div>
                  )}

                  {/* Deadline pill (quoted from email only — CONTRACT.md) */}
                  {brief.deadline && deadline && (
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
                        “{brief.deadline.quote}”
                      </span>
                    </div>
                  )}

                  {/* Detected Calendar Event with one-click Add to calendar */}
                  {brief.event && !invite && (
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
                        <strong style={{ fontWeight: 600 }}>{brief.event.title}</strong>{' '}
                        <span>{formatBriefEventWhen(brief.event, now, is24)}</span>
                      </div>
                      <div
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        “{brief.event.quote}”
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
                            onClick={() => void handleAddBriefEvent(brief.event!, row.id)}
                          />
                        </div>
                      )}
                    </div>
                  )}

                  {/* Reply direction Chip(.choice) row (hidden while ReplyPane is open so directions aren't duplicated) + Make task button */}
                  {!row.thread.isBulk &&
                    ((activeReadingPane !== 'draft' && brief.directions.length > 0) || !row.link) && (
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
                          brief.directions.map((dir) => (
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
          ) : !row.thread.isBulk && !brief ? (
            <div
              style={{
                marginTop: SPACE.l,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {engineStatus.state === 'signedOut'
                ? 'Claude is signed out — reading plain mail.'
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

          {/* Waiting Reply (Predraft / Kept Draft) Box + 1-line Quick Adjust */}
          {activeReadingPane === 'none' && waitingReply && (
            <div style={{ marginTop: SPACE.xl }}>
              <WaitingReplyBox
                row={row}
                waiting={waitingReply}
                onSend={(skipAttachmentCheck) =>
                  void handleSendWaitingReply(row, waitingReply, skipAttachmentCheck)
                }
                onEdit={() => {
                  startReply(row.id, { replyAll: waitingReply.replyAll });
                  updateReplyDraft({ text: waitingReply.text, files: waitingReply.files });
                }}
                onDiscard={() => {
                  setWaitingOverrides((prev) => ({ ...prev, [row.id]: null }));
                  void bridge.mail.draftsDeleteReply(row.id).catch(() => {});
                  pushToast({ text: 'Draft discarded', tone: 'note' });
                }}
                onAdjust={async (instruction) => {
                  const res = await bridge.mail.adjustDraft(row.id, waitingReply.text, instruction);
                  const nextDraft: ParkedDraft = {
                    text: res.draft,
                    replyAll: waitingReply.replyAll,
                    files: waitingReply.files,
                    answering: waitingReply.answering,
                    maySent: waitingReply.maySent,
                  };
                  setWaitingOverrides((prev) => ({ ...prev, [row.id]: nextDraft }));
                  await bridge.mail.draftsSaveReply(row.id, nextDraft).catch(() => {});
                }}
              />
            </div>
          )}

          {/* Scheduled Reply Notice */}
          {scheduledForThread && (
            <div style={{ marginTop: SPACE.l }}>
              <InfoCard>
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
                  <MailIcon icon="clock" size={ICON_SIZE.control} color={rgbaToCss(ink.secondary)} />
                  <span
                    style={{
                      flex: 1,
                      minWidth: 160,
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(ink.primary),
                    }}
                  >
                    Reply scheduled for{' '}
                    <strong>{formatSnoozeUntil(scheduledForThread.sendAt, now, is24)}</strong>
                  </span>
                  <TextButton
                    title="Cancel send"
                    tone="destructive"
                    onClick={() => void cancelScheduledSend(scheduledForThread.id, true)}
                  />
                </div>
              </InfoCard>
            </div>
          )}

          {/* Inline Editable Task Strip (opened by Make task / Add task) */}
          {activeReadingPane === 'task' && (
            <div style={{ marginTop: SPACE.xl }}>
              <InlineTaskStrip
                row={row}
                projects={projects.map((p) => p.name)}
                now={now}
                is24Hour={is24}
                onCancel={() => setActiveReadingPane('none')}
                onSave={async ({ title, project, priority, dueDate }) => {
                  try {
                    const res = await bridge.mail.makeTask({
                      threadKey: row.id,
                      title,
                      project,
                      dueDate,
                    });
                    if (
                      res.link?.taskId &&
                      priority !== (row.brief?.task.priority ?? 'medium')
                    ) {
                      await updateTask({ taskId: res.link.taskId, priority });
                    }
                    await refreshTasksAndProjects();
                    setActiveReadingPane('none');
                    pushToast({
                      text: `Task added: ${res.link.title}`,
                      tone: 'done',
                      action: 'Undo',
                      onAction: () => {
                        void bridge.mail.undoTask(row.id);
                      },
                    });
                  } catch (err) {
                    pushToast({
                      text: err instanceof Error ? err.message : 'Could not add task.',
                      tone: 'failed',
                    });
                  }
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
                  onSend={(skipAttachmentCheck) => void sendReply({ skipAttachmentCheck })}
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

            {/* Hairline rule above single message when a reply/task pane sits above it */}
            {messages.length === 1 && (activeReadingPane !== 'none' || waitingReply !== null) && (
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
                    onInspectLink={(warning) => setLinkWarning(warning)}
                    onHoverLink={setHoverUrlLine}
                  />

                  {/* Attachment Chip(.file) Row with Save/Open actions */}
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
    </div>
  );
}

// MARK: - WaitingReplyBox + 1-Line Quick Adjust

interface WaitingReplyBoxProps {
  readonly row: InboxRow;
  readonly waiting: WaitingReplyViewModel;
  readonly onSend: (skipAttachmentCheck: boolean) => void;
  readonly onEdit: () => void;
  readonly onDiscard: () => void;
  readonly onAdjust: (instruction: string) => Promise<void>;
}

function WaitingReplyBox({
  row,
  waiting,
  onSend,
  onEdit,
  onDiscard,
  onAdjust,
}: WaitingReplyBoxProps): React.ReactElement {
  const ink = useInk();
  const [adjustLine, setAdjustLine] = useState('');
  const [adjusting, setAdjusting] = useState<string | null>(null);
  const [confirmMissingAtt, setConfirmMissingAtt] = useState(false);

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  const missingAttachment =
    waiting.files.length === 0 && mentionsAttachment(waiting.text);
  const canSendFromCard = !waiting.maySent && !waiting.newerSince;

  const isRuled = ink.style.cards === 'ruled';
  const border = isRuled
    ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
    : ink.increaseContrast
      ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`
      : undefined;

  const runAdjust = async (instruction: string): Promise<void> => {
    const clean = instruction.trim();
    if (!clean || adjusting) return;
    setAdjusting(clean);
    try {
      await onAdjust(clean);
      if (clean === adjustLine.trim()) setAdjustLine('');
    } finally {
      setAdjusting(null);
    }
  };

  return (
    <div
      data-testid="waiting-reply-box"
      style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}
    >
      <div
        style={{
          padding: SPACE.l,
          borderRadius: ink.radius.box,
          backgroundColor: isRuled ? 'transparent' : rgbaToCss(ink.wash),
          border,
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.s,
        }}
      >
        {/* Header: pencil icon + heading + "Not sent" badge */}
        <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
          <MailIcon icon="pencil.line" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
          <span
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {waiting.kind === 'parked' ? (
              'Your draft'
            ) : waiting.saying ? (
              <>
                Draft reply, saying{' '}
                <span style={{ color: rgbaToCss(ink.primary) }}>{waiting.saying}</span>
              </>
            ) : (
              'Draft reply'
            )}
          </span>
          <span
            data-testid="waiting-reply-not-sent"
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.secondary),
              flexShrink: 0,
            }}
          >
            Not sent
          </span>
        </div>

        {/* Drafted reply text */}
        <div
          style={{
            marginTop: SPACE.xs,
            fontFamily: bodyTypo.fontFamily,
            fontSize: bodyTypo.fontSizePx,
            lineHeight: '1.55',
            color: rgbaToCss(ink.primary),
            whiteSpace: 'pre-wrap',
            userSelect: 'text',
          }}
        >
          {waiting.text}
        </div>

        {/* Warnings: calendar clash, missing attachment, maySent, newerSince */}
        {waiting.calendarNote && waiting.calendarNote.startsWith('Clashes') && (
          <div style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.amber) }}>
            Your calendar: {waiting.calendarNote.charAt(0).toLowerCase() + waiting.calendarNote.slice(1)}
          </div>
        )}

        {missingAttachment && (
          <div
            data-testid="missing-attachment-warning"
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.amber),
            }}
          >
            You mentioned an attachment, but no files are attached.
          </div>
        )}

        {waiting.maySent && (
          <div style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.amber) }}>
            This reply may already have been sent. Open it to check before sending again.
          </div>
        )}

        {!waiting.maySent && waiting.newerSince && (
          <div style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.amber) }}>
            A newer message arrived after you wrote this. Open it to check it still fits.
          </div>
        )}

        {/* Action row: compact Send primary, Edit accent, Discard destructive */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.l,
            paddingTop: SPACE.s,
            flexWrap: 'wrap',
          }}
        >
          {canSendFromCard && (
            <MailButton
              title={confirmMissingAtt ? 'Send anyway' : 'Send'}
              role="primary"
              size="compact"
              help={`Send reply to ${rowPrimaryAddress(row).displayName}`}
              onClick={() => {
                if (missingAttachment && !confirmMissingAtt) {
                  setConfirmMissingAtt(true);
                  return;
                }
                setConfirmMissingAtt(false);
                onSend(missingAttachment);
              }}
            />
          )}

          <TextButton
            title="Edit"
            tone="accent"
            help="Edit reply, R"
            onClick={onEdit}
          />

          <div style={{ flex: 1 }} />

          <TextButton
            title="Discard"
            tone="destructive"
            help="Discard this unsent reply"
            onClick={onDiscard}
          />
        </div>
      </div>

      {/* 1-Line Quick Adjust: Shorter, More formal, Friendlier + custom LineField */}
      <QuickAdjustBar
        adjustLine={adjustLine}
        onAdjustLineChange={setAdjustLine}
        adjusting={adjusting}
        onRun={(inst) => void runAdjust(inst)}
      />
    </div>
  );
}

// MARK: - 1-Line Quick Adjust Bar (shared by WaitingReplyBox & InlineReplyDraftPane)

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

// MARK: - Inline Editable Task Strip (Title, Project Dropdown, Priority Dropdown, Quoted Deadline Badge, Save/Cancel)

interface InlineTaskStripProps {
  readonly row: InboxRow;
  readonly projects: readonly string[];
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onSave: (values: {
    title: string;
    project: string | null;
    priority: TaskPriority;
    dueDate: string | null;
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
  const brief = row.brief;
  const [title, setTitle] = useState(brief?.task.title || row.thread.subject);
  const [project, setProject] = useState<string>(brief?.task.project ?? '__none__');
  const [priority, setPriority] = useState<TaskPriority>(brief?.task.priority ?? 'medium');
  const [saving, setSaving] = useState(false);

  const bodySemibold = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  // Quoted deadline ONLY from brief.deadline (CONTRACT.md: never invent dates!)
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
        dueDate: quotedDeadline?.date ?? null,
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

      {/* Title row */}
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

      {/* Quoted deadline badge (read-only per CONTRACT.md) */}
      <FactRow label="Due">
        {quotedDeadline && deadlineInfo ? (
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
          </div>
        ) : (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
            }}
          >
            No date. The email doesn't give one, so none is set.
          </span>
        )}
      </FactRow>

      {/* Project Dropdown */}
      <FactRow label="Project">
        <Dropdown
          label="Project"
          value={project}
          options={projectOptions}
          onChange={setProject}
        />
      </FactRow>

      {/* Priority Dropdown */}
      <FactRow label="Priority">
        <Dropdown
          label="Priority"
          value={priority}
          options={PRIORITY_OPTIONS}
          onChange={(val) => setPriority(val as TaskPriority)}
        />
      </FactRow>

      {/* Save / Cancel */}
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

// MARK: - Inline Reply Draft Pane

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

      {row.brief && row.brief.directions.length > 0 && (
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.xl, rowGap: SPACE.s }}>
          {row.brief.directions.map((dir) => (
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
            help={`Open ${att.name} (${formatFileSize(att.size)})`}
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

// MARK: - Snooze Floating Menu (290px: Later today, Tomorrow morning, Next week, Pick date/time)

function SnoozeFloatingMenu({
  now,
  preferences,
  onPick,
}: {
  readonly now: Date;
  readonly preferences: ReturnType<typeof useApp>['preferences'];
  readonly onPick: (untilIso: string) => void;
}): React.ReactElement {
  const ink = useInk();
  const [pickingCustom, setPickingCustom] = useState(false);
  const [customDate, setCustomDate] = useState(() => {
    const tomorrow = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
    const y = tomorrow.getFullYear();
    const m = String(tomorrow.getMonth() + 1).padStart(2, '0');
    const d = String(tomorrow.getDate()).padStart(2, '0');
    return `${y}-${m}-${d}`;
  });
  const [customTime, setCustomTime] = useState('09:00');
  const [customError, setCustomError] = useState<string | null>(null);
  const [hoveredId, setHoveredId] = useState<string | null>(null);

  const presets = useMemo(() => computeSnoozePresets(now, preferences), [now, preferences]);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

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

          {presets.map((preset) => (
            <button
              key={preset.id}
              type="button"
              role="menuitem"
              onClick={() => onPick(preset.iso)}
              onMouseEnter={() => setHoveredId(preset.id)}
              onMouseLeave={() => setHoveredId((prev) => (prev === preset.id ? null : prev))}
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
                backgroundColor: hoveredId === preset.id ? rgbaToCss(ink.hover) : 'transparent',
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
              onMouseEnter={() => setHoveredId('pick-custom')}
              onMouseLeave={() => setHoveredId((prev) => (prev === 'pick-custom' ? null : prev))}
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
                backgroundColor: hoveredId === 'pick-custom' ? rgbaToCss(ink.hover) : 'transparent',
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
                <MailButton
                  title="Snooze"
                  role="primary"
                  size="compact"
                  onClick={submitCustom}
                />
                <TextButton
                  title="Back"
                  tone="quiet"
                  onClick={() => setPickingCustom(false)}
                />
              </div>
            </div>
          )}
        </div>
      </FloatingCard>
    </div>
  );
}

// MARK: - Follow-Up Floating Menu (opened by `W` shortcut — Remind me if no reply)

function FollowUpFloatingMenu({
  now,
  onClose,
  onPick,
}: {
  readonly now: Date;
  readonly onClose: () => void;
  readonly onPick: (dueIso: string) => void;
}): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState<string | null>(null);
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const presets = useMemo(() => computeFollowUpPresets(now), [now]);

  return (
    <div
      data-testid="followup-floating-menu"
      style={{
        position: 'absolute',
        top: '100%',
        right: 0,
        marginTop: SPACE.xs,
        zIndex: 80,
      }}
    >
      <FloatingCard width={240} role="menu" aria-label="Remind me if no reply">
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
          {presets.map((p) => (
            <button
              key={p.id}
              type="button"
              role="menuitem"
              onClick={() => {
                onClose();
                onPick(p.iso);
              }}
              onMouseEnter={() => setHovered(p.id)}
              onMouseLeave={() => setHovered((prev) => (prev === p.id ? null : prev))}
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
                backgroundColor: hovered === p.id ? rgbaToCss(ink.hover) : 'transparent',
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span>{p.label}</span>
            </button>
          ))}
        </div>
      </FloatingCard>
    </div>
  );
}

// MARK: - More Actions Popover Menu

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
      role="menu"
      aria-label="More email actions"
      style={{
        position: 'absolute',
        top: '100%',
        right: 0,
        marginTop: SPACE.xs,
        minWidth: 210,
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

      {item('print', 'Print…', onPrint)}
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
