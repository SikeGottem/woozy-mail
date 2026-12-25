// The inside of an open email: its details in the left column, the email and the answers to it in the middle, and its actions down the right. Holds the invite, event, linked task, task strip, sandboxed messages, attachments and the check on suspicious links, plus the Snooze and Remind me menus.
import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Download, ShieldAlert } from 'lucide-react';
import {
  BoxField,
  Chip,
  Dot,
  Dropdown,
  FloatingCard,
  IconButton,
  InfoCard,
  MailButton,
  ProgressDot,
  TextButton,
  Tick,
  type MenuOption,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { deadlineToneColor, projectDot, rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, SPACE } from '../../theme/types';
import type {
  BriefEvent,
  InboxRow,
  Invitation,
  InviteAnswer,
  MailAttachment,
  TaskPriority,
  SanitizedMessageHtml,
} from '../../types/models';
import { formatIsoDate, parseIsoDate } from '../../utils/dateParser';
import { keepUnchangedByKey } from '../../utils/keepUnchanged';
import { ScheduledReplyLine } from '../compose/WaitingReplyCard';
import type { AnswerPick, MailActions } from '../unfold/mailActions';
import { EmailActions } from '../unfold/UnfoldActions';
import { useColumns, useNoteStyle } from '../unfold/UnfoldKit';
import { UnfoldReply } from '../unfold/UnfoldReply';
import { UNFOLD, wordsStyle } from '../unfold/unfoldStyle';
import { freeLineFor, offeredAnswers, takesReply } from '../unfold/unfoldWords';
import { EmailHtmlFrame } from './EmailHtmlFrame';
import { findLinkWarningForClickedUrl } from './linkSafety';
import { MailLabelBar } from './MailLabelPill';
import {
  briefEventToRange,
  checkCalendarConflict,
  computeFollowUpPresets,
  computeSnoozePresets,
  extractUnsubscribeInfo,
  firstSentence,
  formatBriefEventWhen,
  formatDeadlineInfo,
  formatFileSize,
  formatFullTime,
  formatInvitationWhen,
  formatSnoozeUntil,
  getFreshBrief,
  getWoozyPlatformApi,
  is24HourClock,
  isBriefStale,
  openExternalUrlSafely,
  rowPrimaryAddress,
} from './mailHelpers';

export interface ReadingPaneProps {
  readonly row: InboxRow;
  /** What the band's headline says, so the details can name what it was made from. */
  readonly headline: string;
  /** How far down the sticky headline reaches: the actions are held under it. */
  readonly headerHeight: number;
  readonly archived: boolean;
  readonly act: MailActions;
  readonly pick: AnswerPick | null;
  /** The next email that needs you, offered once this one is answered. */
  readonly nextUnread: InboxRow | null;
}

const PRIORITY_OPTIONS: readonly MenuOption[] = [
  { value: 'critical', label: 'Critical' },
  { value: 'high', label: 'High' },
  { value: 'medium', label: 'Medium' },
  { value: 'low', label: 'Low' },
];

const RSVP_TOAST_WORDS: Record<InviteAnswer, string> = {
  accepted: 'Answered Yes',
  tentative: 'Answered Maybe',
  declined: 'Answered No',
};

const QUOTE_MARK = 'unfold-quote';

/** Why there is no brief, said once in the details. */
function noBriefWords(row: InboxRow, engine: string): string {
  if (row.thread.isReplied) return 'You replied before this was read, so it has no brief yet.';
  if (engine === 'signedOut') return 'AI is signed out, so there is no brief. You can still reply and make a task.';
  if (engine === 'missing') return "Mail can't be read by AI on this PC right now, so there is no brief. You can still reply and make a task.";
  if (engine === 'failing') return "This one couldn't be read. You can still reply and make a task.";
  return "This one hasn't been read yet.";
}

/** Underlines the first place `quote` stands in the plain words under `root`, without touching the email itself. */
function useQuoteMark(root: React.RefObject<HTMLElement>, quote: string | null, ready: unknown): void {
  useEffect(() => {
    const registry = typeof CSS === 'undefined' ? undefined : (CSS as unknown as { highlights?: Map<string, unknown> }).highlights;
    const Mark = (globalThis as unknown as { Highlight?: new (range: Range) => unknown }).Highlight;
    const wanted = quote?.trim().toLowerCase();
    if (!registry || !Mark || !wanted || !root.current) return;
    const walker = document.createTreeWalker(root.current, NodeFilter.SHOW_TEXT);
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      const from = (node.textContent ?? '').toLowerCase().indexOf(wanted);
      if (from < 0) continue;
      const range = document.createRange();
      range.setStart(node, from);
      range.setEnd(node, from + wanted.length);
      registry.set(QUOTE_MARK, new Mark(range));
      return () => void registry.delete(QUOTE_MARK);
    }
    return undefined;
  }, [root, quote, ready]);
}

export function ReadingPane({
  row,
  headline,
  headerHeight,
  archived,
  act,
  pick,
  nextUnread,
}: ReadingPaneProps): React.ReactElement {
  const ink = useInk();
  const columns = useColumns();
  const note = useNoteStyle();
  const {
    bridge,
    mailRows,
    openThreadDetail,
    loadingThread,
    selectThread,
    archiveThread,
    clearFollowUp,
    followUps,
    makeTaskFromThread,
    completeLinkedTask,
    undoLinkedTask,
    setActivePlace,
    setCalendarAnchorDate,
    refreshCalendar,
    refreshTasksAndProjects,
    parkedDrafts,
    scheduledSends,
    activeReadingPane,
    setActiveReadingPane,
    donePromptThreadKey,
    dismissDonePrompt,
    replyDraft,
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
    linkWarning,
    setLinkWarning,
    pushToast,
    userLabels,
    getSuggestedLabelsForRow,
    acceptSuggestedLabel,
    dismissSuggestedLabel,
  } = useApp();

  const is24 = is24HourClock(preferences);
  const messagesRef = useRef<HTMLDivElement>(null);
  const [now, setNow] = useState<Date>(() => new Date());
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

  // How many messages the thread had when it was opened. A reply landing while it is read goes below and folds nothing that is
  // being read (EmailView.swift, ThreadFold). The list's own scrolling is HoldPlace's.
  const shownKey = row?.id ?? null;
  const messageCount = row?.thread.messages.length ?? 0;
  const [opened, setOpened] = useState<{ key: string; count: number } | null>(null);
  if (!shownKey && opened) setOpened(null);
  if (shownKey && messageCount > 0 && opened?.key !== shownKey) {
    setOpened({ key: shownKey, count: messageCount });
  }
  const openedCount = opened?.key === shownKey ? opened?.count ?? 0 : messageCount;

  const scheduledForThread = useMemo(
    () => (row ? scheduledSends.find((s) => s.threadKey === row.id) ?? null : null),
    [row, scheduledSends]
  );

  const nextName = nextUnread ? rowPrimaryAddress(nextUnread).displayName : null;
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

  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const bodySemibold = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  const from = rowPrimaryAddress(row);
  const messages = row.thread.messages;
  const latestMessage = messages[messages.length - 1];
  const unsubInfo = extractUnsubscribeInfo(latestMessage?.listUnsubscribe, latestMessage?.listUnsubscribePost);
  const activeFollowUp = row.followUp ?? followUps[row.id] ?? null;
  const showDonePrompt =
    Boolean(row.link && !row.link.done) && (donePromptThreadKey === row.id || localDonePromptKey === row.id);
  const showNextLine = !showDonePrompt && sentNextThreadKey === row.id && nextUnread && nextName;
  const plainTextPref = plainTextByThread[row.id] ?? preferences.plainTextFirst;
  const remoteImagesLoaded = preferences.remoteImages === 'load' || Boolean(remoteImagesLoadedByThread[row.id]);
  const addedEventId = addedEventByThread[row.id] ?? row.event?.created.id ?? null;
  const currentRsvp = rsvpStateByThread[row.id]?.answer ?? invite?.myAnswer ?? null;
  const sendingRsvp = rsvpStateByThread[row.id]?.sending ?? null;
  const providerLabel =
    row.account.kind === 'gmail' ? 'Gmail' : row.account.kind === 'outlook' ? 'Outlook' : 'your browser';
  const hasLabels =
    suggestedLabelsForRow.length > 0 ||
    userLabels.some((l) => l.accountId === row.account.id && (row.thread.labelIds ?? []).includes(l.id));
  const event = invite ? null : (freshBrief?.event ?? null);

  const drafting = activeReadingPane === 'draft' && replyDraft?.threadKey === row.id;
  const answers = offeredAnswers(row, scheduledForThread !== null);
  const free = preferences.showsCalendar
    ? freeLineFor(
        row,
        calendarEvents.filter((e) => !hiddenCalendarIds.includes(e.calendarId)),
        now,
        is24
      )
    : null;

  useQuoteMark(messagesRef, freshBrief?.deadline?.quote ?? null, messages.length + (plainTextPref ? 1000 : 0));

  const copyAddress = (): void => {
    if (!navigator.clipboard?.writeText) return;
    void navigator.clipboard.writeText(from.email).then(() => pushToast({ text: 'Copied the address', tone: 'done' }));
  };

  const details = (
    <div style={{ ...note, display: 'flex', flexDirection: 'column', gap: 10, minWidth: 0, paddingTop: 1 }}>
      {freshBrief && !row.thread.isBulk ? (
        headline !== row.thread.subject && <span>AI summary of “{row.thread.subject}”</span>
      ) : staleBrief ? (
        <span data-testid="stale-brief-notice">
          A newer message came in since this was read, so its brief is out of date.{' '}
          <TextButton
            title={rescanningBrief ? 'Reading…' : 'Read it again'}
            size="compact"
            tone="accent"
            disabled={rescanningBrief}
            onClick={() => void handleRescanBrief()}
          />
        </span>
      ) : (
        !row.thread.isBulk && <span>{noBriefWords(row, engineStatus.state)}</span>
      )}
      <span style={{ display: 'grid', gap: 2 }}>
        <span
          aria-label={from.email}
          title={`${from.email}. Click to copy it.`}
          onClick={copyAddress}
          style={{ overflowWrap: 'anywhere', cursor: 'copy' }}
        >
          {addressPieces(from.email)}
        </span>
        <span>To {row.account.label}</span>
      </span>
      {hasLabels && (
        <MailLabelBar
          row={row}
          adds={false}
          suggestedLabels={suggestedLabelsForRow}
          onAcceptSuggestion={(label) => void acceptSuggestedLabel(row.id, label)}
          onDismissSuggestion={(label) => void dismissSuggestedLabel(row.id, label)}
          style={{ marginTop: 0 }}
        />
      )}
      {activeFollowUp && (
        <span data-testid="active-followup-banner">
          Waiting for a reply, due {formatSnoozeUntil(activeFollowUp.due, now, is24)}{' '}
          <TextButton title="Done waiting" size="compact" onClick={() => void clearFollowUp(row.id)} />
        </span>
      )}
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
              {!archived && (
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
                  ? `Open unsubscribe page for ${from.displayName}?`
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
    </div>
  );

  const eventLine = event && (
    <div data-testid="brief-calendar-event" style={{ borderTop: 'var(--unfold-rule)', borderBottom: messages.length === 1 ? 'var(--unfold-rule)' : undefined }}>
      <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.l, padding: '10px 0' }}>
        <div style={{ flex: 1, minWidth: 0, display: 'grid', gap: 2, color: rgbaToCss(ink.primary) }}>
          <span style={{ ...wordsStyle(ink, 15, 600) }}>{event.title}</span>
          <span style={wordsStyle(ink, 15)}>{formatBriefEventWhen(event, now, is24)}</span>
          <span
            title={`“${event.quote}”`}
            style={{ ...note, ...(briefEventConflict?.clash && !addedEventId ? { color: rgbaToCss(ink.amber), fontWeight: 600 } : {}) }}
          >
            {addedEventId ? 'In your calendar' : (briefEventConflict?.text ?? `“${event.quote}”`)}
          </span>
        </div>
        {addedEventId ? (
          <TextButton
            title="Show"
            tone="accent"
            help="Show it in the calendar, Ctrl+2"
            onClick={() => openEventInCalendar(addedEventId)}
          />
        ) : (
          <TextButton
            title={addingCalendarEvent ? 'Adding…' : 'Add to calendar'}
            tone="accent"
            busy={addingCalendarEvent}
            help={`“${event.quote}”`}
            onClick={() => void handleAddBriefEvent(event, row.id)}
          />
        )}
      </div>
    </div>
  );

  const messageList = (
    <div ref={messagesRef} style={{ display: 'flex', flexDirection: 'column', minWidth: 0 }}>
      {loadingThread && messages.length === 0 && (
        <span style={{ ...note, display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
          <ProgressDot />
          Getting the messages
        </span>
      )}
      {messages.map((msg, index) => {
        const newest = index === messages.length - 1;
        const folded = !newest && !(unfoldedMessages[msg.id] ?? index >= openedCount - 1);
        const msgHtml = messagesHtml[msg.id] ?? null;
        const designed = Boolean(msgHtml?.sanitizedHtml) && !plainTextPref;
        const name = msg.isFromMe ? 'You replied' : msg.from.displayName;
        const sentAt = (
          <span className="woozy-tabular-nums" style={{ ...note, flexShrink: 0 }}>
            {formatFullTime(msg.date, now, is24)}
          </span>
        );
        const face = (
          <>
            <span style={{ ...wordsStyle(ink, 15, 600), color: rgbaToCss(folded ? ink.secondary : ink.primary), flexShrink: 0 }}>
              {name}
            </span>
            <span className="unfold-cut" style={{ ...note, flex: 1, minWidth: 0 }}>
              {folded ? firstSentence(msg.bodyText) : ''}
            </span>
            {sentAt}
          </>
        );
        return (
          <article key={msg.id} style={{ minWidth: 0 }}>
            {messages.length > 1 &&
              (newest ? (
                <div className="unfold-message-head">{face}</div>
              ) : (
                <button
                  type="button"
                  className="unfold-message-head woozy-focusable"
                  aria-expanded={!folded}
                  title={folded ? 'Show this message' : 'Fold this message'}
                  onClick={() => setUnfoldedMessages((prev) => ({ ...prev, [msg.id]: folded }))}
                >
                  {face}
                </button>
              ))}
            {!folded && (
              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  gap: SPACE.m,
                  maxWidth: designed ? undefined : UNFOLD.words,
                  paddingBottom: newest ? 0 : SPACE.l,
                }}
              >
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
              </div>
            )}
          </article>
        );
      })}
    </div>
  );

  const reply = (
    <UnfoldReply
      row={row}
      answers={answers}
      takesReply={takesReply(row)}
      drafting={drafting}
      direction={drafting ? (replyDraft?.direction ?? null) : null}
      hasKeptDraft={Boolean(parkedDrafts[row.id])}
      pick={pick}
      free={
        free && {
          words: free.words,
          open: () => {
            setCalendarAnchorDate(formatIsoDate(free.day));
            setActivePlace('calendar');
          },
        }
      }
      act={act}
      onDidSend={() => {
        if (row.link && !row.link.done) setLocalDonePromptKey(row.id);
        else setSentNextThreadKey(row.id);
      }}
    >
      {scheduledForThread && (
        <div style={{ marginBottom: SPACE.m }}>
          <ScheduledReplyLine item={scheduledForThread} now={now} />
        </div>
      )}
      {showDonePrompt && row.link && (
        <div
          data-testid="post-reply-done-prompt"
          style={{
            marginBottom: SPACE.m,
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
          {nextUnread && nextName && (
            <TextButton
              title={`Next: ${nextName}`}
              tone="quiet"
              onClick={() => act.open(nextUnread.id)}
            />
          )}
        </div>
      )}

      {/* Post-reply NextLine ("Sent. Next: <Name>") when no open linked task exists */}
      {showNextLine && nextUnread && nextName && (
        <div
          data-testid="post-reply-next-line"
          style={{
            marginBottom: SPACE.m,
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
            title={`Next: ${nextName}`}
            tone="accent"
            help={`Next: ${nextName}, N`}
            onClick={() => act.open(nextUnread.id)}
          />
        </div>
      )}
      {showNextLine && nextUnread && nextName && (
        <div
          data-testid="post-reply-next-line"
          style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, minHeight: HEIGHT.compact, marginBottom: SPACE.m }}
        >
          <span style={{ ...wordsStyle(ink, 15), color: rgbaToCss(ink.secondary) }}>Sent.</span>
          <TextButton
            title={`Next: ${nextName}`}
            tone="accent"
            help={`Next: ${nextName}, N`}
            onClick={() => act.open(nextUnread.id)}
          />
        </div>
      )}
    </UnfoldReply>
  );

  const middle = (
    <div style={{ minWidth: 0, maxWidth: UNFOLD.answers, display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {invite && (
        <div data-testid="invite-rsvp-card" >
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
      {eventLine}
      {row.link && (
        <div data-testid="linked-task-card">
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
      {activeReadingPane === 'task' && (
        <div>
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
      {messageList}
      {reply}
    </div>
  );

  return (
    <div
      data-testid="reading-pane"
      className="unfold-body"
      data-stacked={columns.stacked}
      role="region"
      aria-label={headline}
    >
      {details}
      {middle}
      {!columns.stacked && (
        <div className="unfold-actions" style={{ top: headerHeight }}>
          <EmailActions row={row} archived={archived} busy={activeReadingPane !== 'none'} act={act} />
        </div>
      )}

      {typeof document !== 'undefined' &&
        createPortal(
          <>
            {/* Where a link under the pointer goes. */}
            {hoverUrlLine && (
              <div
                data-testid="link-hover-status"
                style={{
                  position: 'fixed',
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
                  zIndex: 135,
                }}
              >
                {hoverUrlLine}
              </div>
            )}

            {/* Said before a link that is not what it says it is opens. */}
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
          </>,
          document.body
        )}
    </div>
  );
}

/** The address with breaks offered after the @ and before each dot, so a long one wraps where it reads. */
function addressPieces(email: string): React.ReactNode[] {
  return email
    .split(/(?<=@)|(?=\.)/)
    .flatMap((piece, i) => (i === 0 ? [piece] : [<wbr key={i} />, piece]));
}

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

// MARK: - Keyboard-navigable Snooze Floating Menu (Later today, Tomorrow morning, This weekend, Next week, Pick a time)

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
  const totalMenuCount = presets.length + 1; // presets + Pick a time
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const smallNote = useNoteStyle('small');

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
                color: rgbaToCss(ink.primary),
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              <span>Pick a time…</span>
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
          <span style={{ ...smallNote, padding: `${SPACE.xs}px ${SPACE.s}px 0` }}>Hidden here until then. Gmail still shows it.</span>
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
