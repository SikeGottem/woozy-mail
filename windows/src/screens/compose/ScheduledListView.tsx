// Scheduled Mail filter view listing every scheduled email with target send time, recipient, subject, snippet, account dot, live status (Scheduled / Waiting — account offline / Sending... / Didn't go), Edit, Send now, and Cancel (with Undo toast).
import React, {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from 'react';
import {
  BoxField,
  Dot,
  EmptyState,
  InfoCard,
  LineField,
  MailButton,
  MailIcon,
  ProgressDot,
  SectionHeader,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state';
import {
  accountDot,
  EDGE,
  ICON_SIZE,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  useInk,
} from '../../theme';
import {
  BridgeRpcError,
  RPC_ERROR_CODE,
  type ScheduledSend,
} from '../../types/models';
import { formatScheduledExact, makeBodySnippet } from './composeHelpers';
import { SendLaterPopover } from './SendLaterPopover';

export interface ScheduledListViewProps {
  /** Optional explicit scheduled items override (defaults to `useApp().scheduledSends`). */
  readonly items?: readonly ScheduledSend[];
  /** Optional clock override for deterministic display and tests. */
  readonly now?: Date;
  /** Optional callback when user wants to open a scheduled reply's thread. */
  readonly onOpenThread?: (threadKey: string) => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

interface InlineEditDraft {
  id: string;
  subject: string;
  body: string;
  sendAt: string;
}

interface LocalFailureOverlay {
  reason: string;
  maySent: boolean;
  newer: boolean;
}

export function ScheduledListView({
  items: itemsProp,
  now: injectedNow,
  onOpenThread,
  className,
  style,
}: ScheduledListViewProps): React.ReactElement {
  const ink = useInk();
  const {
    bridge,
    scheduledSends,
    accounts,
    accountFilter,
    searchQuery,
    status,
    accountErrors,
    preferences,
    hello,
    toasts,
    dismissToast,
    updateScheduledSend,
    cancelScheduledSend,
    openThreadInMail,
    startReply,
    updateReplyDraft,
    openCompose,
    pushToast,
  } = useApp();

  const [clockNow, setClockNow] = useState<Date>(() => injectedNow ?? new Date());
  const [sendingIds, setSendingIds] = useState<Set<string>>(() => new Set());
  const [savingEditId, setSavingEditId] = useState<string | null>(null);
  const [editing, setEditing] = useState<InlineEditDraft | null>(null);
  const [rescheduleOpen, setRescheduleOpen] = useState(false);
  const [localRestored, setLocalRestored] = useState<ScheduledSend[]>([]);
  const [localRemovedIds, setLocalRemovedIds] = useState<Set<string>>(() => new Set());
  const [localFailures, setLocalFailures] = useState<Record<string, LocalFailureOverlay>>({});
  const [localEdits, setLocalEdits] = useState<Record<string, Partial<ScheduledSend>>>({});

  // Dismiss AppContext's quiet "Scheduled send cancelled" toast when our Undo toast replaces it.
  const suppressCancelQuietToastRef = useRef(false);
  useEffect(() => {
    if (!suppressCancelQuietToastRef.current) return;
    const redundant = toasts.find(
      (t) => t.text === 'Scheduled send cancelled' && !t.action
    );
    if (redundant) {
      suppressCancelQuietToastRef.current = false;
      dismissToast(redundant.id);
    }
  }, [toasts, dismissToast]);

  // Refresh live clock every 30s when no injected test clock is supplied
  useEffect(() => {
    if (injectedNow) {
      setClockNow(injectedNow);
      return;
    }
    const timer = setInterval(() => setClockNow(new Date()), 30_000);
    return () => clearInterval(timer);
  }, [injectedNow]);

  const effectiveNow = injectedNow ?? clockNow;
  const is24Hour = preferences.clock === 'twentyFourHour';

  // Combine AppContext/prop items with any Undo-restored or locally-updated items
  const allItems = useMemo<ScheduledSend[]>(() => {
    const base = itemsProp ?? scheduledSends;
    const byId = new Map<string, ScheduledSend>();
    for (const item of base) {
      if (!localRemovedIds.has(item.id)) {
        const failure = localFailures[item.id];
        const editPatch = localEdits[item.id];
        byId.set(item.id, {
          ...item,
          ...(editPatch ?? {}),
          ...(failure
            ? {
                state: 'failed' as const,
                reason: failure.reason,
                maySent: failure.maySent,
                newer: failure.newer,
              }
            : {}),
        });
      }
    }
    for (const restored of localRestored) {
      if (!localRemovedIds.has(restored.id) && !byId.has(restored.id)) {
        const failure = localFailures[restored.id];
        const editPatch = localEdits[restored.id];
        byId.set(restored.id, {
          ...restored,
          ...(editPatch ?? {}),
          ...(failure
            ? {
                state: 'failed' as const,
                reason: failure.reason,
                maySent: failure.maySent,
                newer: failure.newer,
              }
            : {}),
        });
      }
    }
    return Array.from(byId.values()).sort(
      (a, b) => Date.parse(a.sendAt) - Date.parse(b.sendAt)
    );
  }, [itemsProp, scheduledSends, localRestored, localRemovedIds, localFailures, localEdits]);

  // Apply account filter and search query
  const visibleItems = useMemo(() => {
    const words = searchQuery.trim().toLowerCase().split(/\s+/).filter(Boolean);
    return allItems.filter((item) => {
      if (accountFilter && item.accountId !== accountFilter) return false;
      if (words.length === 0) return true;
      const haystack = [
        item.name,
        item.subject,
        item.body,
        ...item.to,
        ...item.cc,
      ]
        .join(' ')
        .toLowerCase();
      return words.every((w) => haystack.includes(w));
    });
  }, [allItems, accountFilter, searchQuery]);

  const accountById = useMemo(() => {
    const map = new Map(accounts.map((a) => [a.id.toLowerCase(), a]));
    return map;
  }, [accounts]);

  // MARK: - Actions (Edit, Open in Composer, Send now, Cancel with Undo)

  const handleStartEdit = useCallback((item: ScheduledSend) => {
    setRescheduleOpen(false);
    setEditing({
      id: item.id,
      subject: item.subject,
      body: item.body,
      sendAt: item.sendAt,
    });
  }, []);

  const handleSaveEdit = useCallback(async () => {
    if (!editing || savingEditId) return;
    setSavingEditId(editing.id);
    try {
      await updateScheduledSend({
        id: editing.id,
        sendAt: editing.sendAt,
        subject: editing.subject,
        body: editing.body,
      });
      setLocalEdits((prev) => ({
        ...prev,
        [editing.id]: {
          sendAt: editing.sendAt,
          subject: editing.subject,
          body: editing.body,
        },
      }));
      setEditing(null);
      setRescheduleOpen(false);
    } finally {
      setSavingEditId(null);
    }
  }, [editing, savingEditId, updateScheduledSend]);

  const handleOpenInComposer = useCallback(
    async (item: ScheduledSend) => {
      suppressCancelQuietToastRef.current = true;
      await cancelScheduledSend(item.id, true);
      setLocalRemovedIds((prev) => new Set(prev).add(item.id));
      setLocalRestored((prev) => prev.filter((s) => s.id !== item.id));
      setEditing(null);
      setRescheduleOpen(false);

      if (item.threadKey) {
        if (onOpenThread) {
          onOpenThread(item.threadKey);
        } else {
          await openThreadInMail(item.threadKey);
        }
        startReply(item.threadKey, { replyAll: item.replyAll });
        // Populate body/files directly so ReplyPane never opens empty before parkedDrafts re-renders (UX-040).
        updateReplyDraft({
          text: item.body,
          replyAll: item.replyAll,
          files: item.files,
          answering: item.answering,
        });
      } else {
        openCompose({
          accountId: item.accountId,
          to: item.to.join(', '),
          cc: item.cc.join(', '),
          bcc: item.bcc.join(', '),
          showsCc: item.cc.length > 0,
          showsBcc: item.bcc.length > 0,
          subject: item.subject,
          body: item.body,
          line: '',
          files: item.files,
        });
      }
    },
    [cancelScheduledSend, onOpenThread, openThreadInMail, startReply, updateReplyDraft, openCompose]
  );

  /** Explicit user click to send a scheduled email immediately (never called automatically!).
   * On the live Electron Swift bridge, routes through `updateScheduledSend` so Swift's `ScheduledSender`
   * persists `state = "sending"` durably on disk BEFORE provider dispatch (CONTRACT.md crash-safety).
   * In browser/test demo mode (where DemoBridgeAdapter has no background scheduler timer), delivers cleanly once.
   */
  const handleSendNow = useCallback(
    async (item: ScheduledSend) => {
      if (item.state === 'sending' || sendingIds.has(item.id)) return;
      if (item.newer) {
        pushToast({
          text: 'A newer message arrived on this thread. Edit to review it before sending.',
          tone: 'failed',
        });
        return;
      }

      setSendingIds((prev) => new Set(prev).add(item.id));
      setLocalFailures((prev) => {
        if (!(item.id in prev)) return prev;
        const copy = { ...prev };
        delete copy[item.id];
        return copy;
      });

      try {
        if (bridge.mode === 'electron') {
          // Crash-safe bridge scheduler dispatch: Swift persists `state = .sending` before calling provider!
          const soonIso = new Date(Date.now() + 1_200).toISOString();
          await updateScheduledSend({
            id: item.id,
            sendAt: soonIso,
            retryFailed: true,
          });
          setLocalEdits((prev) => ({
            ...prev,
            [item.id]: {
              ...(prev[item.id] ?? {}),
              sendAt: soonIso,
              state: 'sending',
            },
          }));
          if (editing?.id === item.id) setEditing(null);
          pushToast({
            text: `Sending to ${item.name || item.to[0] || 'recipient'}…`,
            tone: 'note',
          });
          return;
        }

        if (item.threadKey) {
          await bridge.mail.sendReply({
            threadKey: item.threadKey,
            body: item.body,
            replyAll: item.replyAll,
            files: item.files,
            answering: item.answering,
            skipAttachmentCheck: true,
            sendAnyway: item.maySent,
          });
        } else {
          await bridge.mail.sendNew({
            accountId: item.accountId,
            to: item.to,
            cc: item.cc,
            bcc: item.bcc,
            subject: item.subject,
            body: item.body,
            files: item.files,
            skipAttachmentCheck: true,
          });
        }

        // Remove from Scheduled store without parking a duplicate draft
        suppressCancelQuietToastRef.current = true;
        await cancelScheduledSend(item.id, false);
        setLocalRemovedIds((prev) => new Set(prev).add(item.id));
        setLocalRestored((prev) => prev.filter((s) => s.id !== item.id));
        if (editing?.id === item.id) setEditing(null);

        pushToast({
          text: `Sent to ${item.name || item.to[0] || 'recipient'}`,
          tone: 'done',
        });
      } catch (err) {
        const message = err instanceof Error ? err.message : 'Email could not be sent.';
        const maySent =
          err instanceof BridgeRpcError &&
          err.code === RPC_ERROR_CODE.SEND_UNKNOWN_MAY_HAVE_SENT;
        const newer =
          err instanceof BridgeRpcError &&
          err.code === RPC_ERROR_CODE.SEND_NEWER_MESSAGE;
        setLocalFailures((prev) => ({
          ...prev,
          [item.id]: { reason: message, maySent, newer },
        }));
        pushToast({ text: message, tone: 'failed', durationMs: 6000 });
      } finally {
        setSendingIds((prev) => {
          const next = new Set(prev);
          next.delete(item.id);
          return next;
        });
      }
    },
    [bridge, cancelScheduledSend, editing?.id, pushToast, sendingIds, updateScheduledSend]
  );

  /** Explicit Cancel with Undo toast that re-schedules cleanly if Undo is clicked. */
  const handleCancelWithUndo = useCallback(
    async (item: ScheduledSend) => {
      if (item.state === 'sending' || sendingIds.has(item.id)) return;
      const snapshot: ScheduledSend = { ...item };

      suppressCancelQuietToastRef.current = true;
      setLocalRemovedIds((prev) => new Set(prev).add(item.id));
      setLocalRestored((prev) => prev.filter((s) => s.id !== item.id));
      if (editing?.id === item.id) {
        setEditing(null);
        setRescheduleOpen(false);
      }

      try {
        await cancelScheduledSend(item.id, true);
      } catch {
        setLocalRemovedIds((prev) => {
          const next = new Set(prev);
          next.delete(item.id);
          return next;
        });
        return;
      }

      pushToast({
        text: `Cancelled scheduled email to ${snapshot.name || snapshot.to[0] || 'recipient'}`,
        tone: 'note',
        action: 'Undo',
        durationMs: preferences.undoSeconds * 1000,
        onAction: () => {
          void (async () => {
            try {
              const originalMs = Date.parse(snapshot.sendAt);
              const safeSendAt =
                Number.isFinite(originalMs) && originalMs > Date.now() + 10_000
                  ? snapshot.sendAt
                  : new Date(Date.now() + 15 * 60_000).toISOString();

              const res = await bridge.mail.scheduledCreate({
                sendAt: safeSendAt,
                accountId: snapshot.accountId,
                threadKey: snapshot.threadKey,
                replyAll: snapshot.replyAll,
                answering: snapshot.answering,
                to: snapshot.to,
                cc: snapshot.cc,
                bcc: snapshot.bcc,
                subject: snapshot.subject,
                body: snapshot.body,
                files: snapshot.files,
                name: snapshot.name,
                skipAttachmentCheck: true,
              });
              setLocalRemovedIds((prev) => {
                const next = new Set(prev);
                next.delete(snapshot.id);
                next.delete(res.item.id);
                return next;
              });
              setLocalRestored((prev) => [
                ...prev.filter((s) => s.id !== res.item.id),
                res.item,
              ]);
              pushToast({
                text: `Restored scheduled email (${formatScheduledExact(res.item.sendAt, new Date(), is24Hour)})`,
                tone: 'done',
              });
            } catch (err) {
              pushToast({
                text:
                  err instanceof Error
                    ? err.message
                    : 'Could not restore scheduled email.',
                tone: 'failed',
              });
            }
          })();
        },
      });
    },
    [
      bridge,
      cancelScheduledSend,
      editing?.id,
      is24Hour,
      preferences.undoSeconds,
      pushToast,
      sendingIds,
    ]
  );

  const bodyBoldTypo = resolveRoleTypography(ink, 'body', 600, 'body');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteBoldTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const smallBoldTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  const listMargin = EDGE.text - EDGE.box; // 22px matching ScheduledViews.swift
  const isSearching = searchQuery.trim().length > 0;

  return (
    <section
      aria-label="Scheduled emails"
      data-testid="scheduled-list-view"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.hair,
        width: '100%',
        ...style,
      }}
    >
      {visibleItems.length === 0 ? (
        <div style={{ paddingLeft: listMargin, paddingRight: SPACE.m, paddingTop: SPACE.m }}>
          <EmptyState
            title={
              isSearching
                ? `Nothing scheduled matches “${searchQuery.trim()}”.`
                : 'Nothing scheduled.'
            }
            detail={
              isSearching
                ? undefined
                : 'Send later, beside Send, keeps an email to go at a time you pick.'
            }
          />
        </div>
      ) : (
        <>
          <div style={{ paddingLeft: listMargin, paddingRight: SPACE.m }}>
            <SectionHeader title="Scheduled" count={visibleItems.length} />
          </div>

          <div
            role="list"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.xs,
            }}
          >
            {visibleItems.map((item) => {
              const account = accountById.get(item.accountId.toLowerCase());
              const accountError =
                accountErrors[item.accountId] ?? status.accountErrors[item.accountId];
              const isSending = item.state === 'sending' || sendingIds.has(item.id);
              const isOffline =
                !isSending &&
                item.state === 'waiting' &&
                (status.isOffline || Boolean(accountError));
              const isFailed = !isSending && item.state === 'failed';
              const isEditingThis = editing?.id === item.id;
              const isDue =
                !isSending &&
                item.state === 'waiting' &&
                Date.parse(item.sendAt) <= effectiveNow.getTime();

              const targetTimeLabel = formatScheduledExact(
                item.sendAt,
                effectiveNow,
                is24Hour
              );
              const recipientLabel = item.name || item.to.join(', ') || 'Recipient';
              const subjectLabel = item.threadKey
                ? `Reply: ${item.subject || '(No subject)'}`
                : item.subject || '(No subject)';
              const snippetText = makeBodySnippet(item.body);

              const statusText = isSending
                ? 'Sending...'
                : isFailed
                  ? "Didn't go"
                  : isOffline
                    ? 'Waiting — account offline'
                    : isDue
                      ? 'Scheduled · goes in a moment'
                      : 'Scheduled';

              const statusColor = isSending
                ? ink.secondary
                : isFailed
                  ? ink.red
                  : isOffline
                    ? ink.amber
                    : ink.green;

              return (
                <article
                  key={item.id}
                  role="listitem"
                  aria-label={`${recipientLabel}, ${subjectLabel}, ${targetTimeLabel}, ${statusText}`}
                  data-testid={`scheduled-item-${item.id}`}
                  className={ink.style.rowRules ? 'woozy-row-ruled' : undefined}
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: SPACE.xs,
                    padding: `${SPACE.m}px ${SPACE.m}px ${SPACE.m}px ${listMargin}px`,
                    borderRadius: ink.radius.control,
                    backgroundColor: isEditingThis ? rgbaToCss(ink.paper) : 'transparent',
                    border: isEditingThis
                      ? `1px solid ${rgbaToCss(ink.rule)}`
                      : undefined,
                  }}
                >
                  {/* Line 1: Account dot + Recipient + Target send time */}
                  <div
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: SPACE.s,
                      minWidth: 0,
                    }}
                  >
                    {account && (
                      <span
                        title={`${account.label} (${account.email})`}
                        style={{ display: 'inline-flex', alignItems: 'center', flexShrink: 0 }}
                      >
                        <Dot color={accountDot(ink, account.colorIndex)} size={8} />
                      </span>
                    )}
                    <span
                      style={{
                        flex: 1,
                        minWidth: 0,
                        overflow: 'hidden',
                        textOverflow: 'ellipsis',
                        whiteSpace: 'nowrap',
                        fontFamily: bodyBoldTypo.fontFamily,
                        fontSize: bodyBoldTypo.fontSizePx,
                        fontWeight: bodyBoldTypo.fontWeight,
                        lineHeight: bodyBoldTypo.lineHeightCss,
                        color: rgbaToCss(ink.primary),
                      }}
                    >
                      {recipientLabel}
                    </span>
                    <span
                      className="woozy-tabular-nums"
                      style={{
                        flexShrink: 0,
                        fontFamily: (isFailed ? noteBoldTypo : noteTypo).fontFamily,
                        fontSize: noteTypo.fontSizePx,
                        fontWeight: isFailed ? 600 : 400,
                        lineHeight: noteTypo.lineHeightCss,
                        color: rgbaToCss(isFailed ? ink.red : ink.secondary),
                      }}
                    >
                      {targetTimeLabel}
                    </span>
                  </div>

                  {/* Line 2: Subject */}
                  <div
                    style={{
                      fontFamily: noteBoldTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      fontWeight: 500,
                      lineHeight: noteTypo.lineHeightCss,
                      color: rgbaToCss(ink.primary),
                      overflow: 'hidden',
                      textOverflow: 'ellipsis',
                      whiteSpace: 'nowrap',
                    }}
                  >
                    {subjectLabel}
                  </div>

                  {/* Line 3: Snippet + attachment count */}
                  {(snippetText || item.files.length > 0) && (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        gap: SPACE.s,
                        minWidth: 0,
                      }}
                    >
                      {snippetText && (
                        <span
                          style={{
                            flex: 1,
                            minWidth: 0,
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                            whiteSpace: 'nowrap',
                            fontFamily: noteTypo.fontFamily,
                            fontSize: noteTypo.fontSizePx,
                            lineHeight: noteTypo.lineHeightCss,
                            color: rgbaToCss(ink.secondary),
                          }}
                        >
                          {snippetText}
                        </span>
                      )}
                      {item.files.length > 0 && (
                        <span
                          title={`${item.files.length} attached ${item.files.length === 1 ? 'file' : 'files'}`}
                          style={{
                            display: 'inline-flex',
                            alignItems: 'center',
                            gap: SPACE.xs,
                            flexShrink: 0,
                            fontFamily: smallTypo.fontFamily,
                            fontSize: smallTypo.fontSizePx,
                            color: rgbaToCss(ink.secondary),
                          }}
                        >
                          <MailIcon
                            icon="paperclip"
                            size={ICON_SIZE.inline}
                            color={rgbaToCss(ink.secondary)}
                          />
                          <span>{item.files.length}</span>
                        </span>
                      )}
                    </div>
                  )}

                  {/* Line 4: Status badge */}
                  <div
                    style={{
                      display: 'inline-flex',
                      alignItems: 'center',
                      gap: SPACE.xs + 2,
                      paddingTop: SPACE.hair,
                    }}
                  >
                    {isSending ? (
                      <ProgressDot decorative />
                    ) : (
                      <Dot color={statusColor} size={6} />
                    )}
                    <span
                      data-testid={`scheduled-status-${item.id}`}
                      style={{
                        fontFamily: smallBoldTypo.fontFamily,
                        fontSize: smallBoldTypo.fontSizePx,
                        fontWeight: smallBoldTypo.fontWeight,
                        lineHeight: smallBoldTypo.lineHeightCss,
                        color: rgbaToCss(statusColor),
                      }}
                    >
                      {statusText}
                    </span>
                    {isOffline && accountError && (
                      <span
                        style={{
                          fontFamily: smallTypo.fontFamily,
                          fontSize: smallTypo.fontSizePx,
                          color: rgbaToCss(ink.secondary),
                        }}
                      >
                        · {accountError}
                      </span>
                    )}
                  </div>

                  {/* Failure reason / guardrails */}
                  {isFailed && (
                    <InfoCard
                      tone={item.maySent || item.newer ? 'amber' : 'red'}
                      style={{ marginLeft: 0, marginRight: 0, width: '100%', marginTop: SPACE.xs }}
                    >
                      <span
                        style={{
                          fontFamily: noteTypo.fontFamily,
                          fontSize: noteTypo.fontSizePx,
                          lineHeight: noteTypo.lineHeightCss,
                          color: rgbaToCss(ink.primary),
                        }}
                      >
                        {item.maySent
                          ? 'This email may already have been sent. Check Sent before sending it again.'
                          : item.newer
                            ? 'A newer message arrived on this thread. Open to review before sending.'
                            : item.reason || "This email couldn't be sent."}
                      </span>
                    </InfoCard>
                  )}

                  {/* Inline Edit drawer */}
                  {isEditingThis && editing && (
                    <div
                      data-testid={`scheduled-editor-${item.id}`}
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: SPACE.s,
                        paddingTop: SPACE.s,
                      }}
                    >
                      {!item.threadKey && (
                        <LineField
                          label="Scheduled subject"
                          value={editing.subject}
                          onChange={(val) =>
                            setEditing((prev) => (prev ? { ...prev, subject: val } : prev))
                          }
                          placeholder="Subject"
                        />
                      )}

                      <BoxField
                        label="Scheduled body"
                        value={editing.body}
                        onChange={(val) =>
                          setEditing((prev) => (prev ? { ...prev, body: val } : prev))
                        }
                        multiline
                        minHeight={96}
                        rows={4}
                      />

                      <div
                        style={{
                          display: 'flex',
                          flexWrap: 'wrap',
                          alignItems: 'center',
                          gap: SPACE.m,
                        }}
                      >
                        <div style={{ position: 'relative', display: 'inline-flex' }}>
                          <TextButton
                            title={`Time: ${formatScheduledExact(editing.sendAt, effectiveNow, is24Hour)}`}
                            tone="accent"
                            icon="clock"
                            onClick={() => setRescheduleOpen((prev) => !prev)}
                          />
                          {rescheduleOpen && (
                            <div
                              style={{
                                position: 'absolute',
                                top: '100%',
                                left: 0,
                                marginTop: SPACE.xs,
                                zIndex: 80,
                              }}
                            >
                              <SendLaterPopover
                                onSchedule={(nextIso) => {
                                  setEditing((prev) =>
                                    prev ? { ...prev, sendAt: nextIso } : prev
                                  );
                                  setRescheduleOpen(false);
                                }}
                                onClose={() => setRescheduleOpen(false)}
                                initialDate={new Date(editing.sendAt)}
                                morningHour={preferences.snoozeMorningHour}
                                laterHours={preferences.snoozeLaterHours}
                                is24Hour={is24Hour}
                                timeZone={hello?.timeZone ?? null}
                                now={effectiveNow}
                              />
                            </div>
                          )}
                        </div>

                        <MailButton
                          title={savingEditId === item.id ? 'Saving…' : 'Save changes'}
                          size="compact"
                          busy={savingEditId === item.id}
                          disabled={!editing.body.trim()}
                          onClick={() => void handleSaveEdit()}
                        />

                        <TextButton
                          title="Open in composer"
                          tone="quiet"
                          help="Move back to the full composer to change recipients or attachments"
                          onClick={() => void handleOpenInComposer(item)}
                        />

                        <TextButton
                          title="Close"
                          tone="quiet"
                          onClick={() => {
                            setEditing(null);
                            setRescheduleOpen(false);
                          }}
                        />
                      </div>
                    </div>
                  )}

                  {/* Row action buttons (hidden/disabled while Sending...) */}
                  {!isSending && !isEditingThis && (
                    <div
                      style={{
                        display: 'flex',
                        flexWrap: 'wrap',
                        alignItems: 'center',
                        gap: SPACE.l,
                        paddingTop: SPACE.xs,
                      }}
                    >
                      <TextButton
                        title="Edit"
                        tone={item.newer ? 'accent' : 'quiet'}
                        help="Edit text or reschedule this email"
                        onClick={() => handleStartEdit(item)}
                      />

                      {!item.newer && (
                        <TextButton
                          title={item.maySent ? 'Send anyway' : 'Send now'}
                          tone={item.maySent ? 'quiet' : 'accent'}
                          disabled={isOffline}
                          help={
                            isOffline
                              ? 'Waiting — account offline'
                              : item.maySent
                                ? 'Check Sent first. This sends it again now.'
                                : 'Send this email right now'
                          }
                          onClick={() => void handleSendNow(item)}
                        />
                      )}

                      <TextButton
                        title="Cancel"
                        tone="destructive"
                        help="Cancel scheduled send and keep it as a draft"
                        onClick={() => void handleCancelWithUndo(item)}
                      />
                    </div>
                  )}
                </article>
              );
            })}
          </div>

          <p
            style={{
              margin: 0,
              paddingLeft: listMargin,
              paddingRight: SPACE.m,
              paddingTop: SPACE.m,
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              lineHeight: smallTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Scheduled emails wait on this PC. Each goes at its time while Woozy Mail is running, or as soon as it next opens.
          </p>
        </>
      )}
    </section>
  );
}
