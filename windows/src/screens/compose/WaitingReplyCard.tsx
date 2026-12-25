// Canonical WaitingReplyCard (parked or pre-written reply with To-recipient line, unified AppContext sendReply, Undo Discard, Quick Rewrite, and predrafting indicator) and ScheduledReplyLine (full waiting / sending / failed / retry states).
import React, { useEffect, useState, type CSSProperties } from 'react';
import {
  InfoCard,
  MailButton,
  MailIcon,
  ProgressDot,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state';
import {
  HEIGHT,
  ICON_SIZE,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
} from '../../theme';
import type { InboxRow, ParkedDraft, ScheduledSend } from '../../types/models';
import { mentionsAttachment } from '../../utils/dateParser';
import { formatSnoozeUntil } from '../mail/mailHelpers';
import { getReplyRecipientsSummary } from './composeHelpers';
import {
  callV14WritingRewrite,
  useWritingTones,
  type WritingToneStarter,
} from './v14WritingBridge';
import { WritingToneChips } from './WritingToneChips';

export interface WaitingReplyCardProps {
  readonly row: InboxRow;
  /** Optional testid override (defaults to `waiting-reply-card`; ReadingPane passes `waiting-reply-box`). */
  readonly testId?: string;
  /** True while a background predraft is being written for this thread (`WaitingReply.swift:70-77`). */
  readonly predrafting?: boolean;
  /** Show 1-line Quick Rewrite / Tone Chips directly under the card (enabled in ReadingPane). */
  readonly showQuickAdjust?: boolean;
  /** Optional callback fired once Send is confirmed. */
  readonly onDidSend?: () => void;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/**
 * Canonical waiting-reply card for a parked user draft or pre-written AI draft.
 * Never sends automatically; routes Send through `AppContext.sendReply({ overrideDraft })` so
 * `undoSendSeconds`, `donePromptThreadKey`, Sent updates, and `NextLine` work identically everywhere.
 */
export function WaitingReplyCard({
  row,
  testId = 'waiting-reply-card',
  predrafting = false,
  showQuickAdjust = false,
  onDidSend,
  className,
  style,
}: WaitingReplyCardProps): React.ReactElement | null {
  const ink = useInk();
  const {
    accounts,
    parkedDrafts,
    predrafts,
    preferences,
    engineStatus,
    bridge,
    startReply,
    updateReplyDraft,
    sendReply,
    pushToast,
  } = useApp();

  const { tones, activePreset } = useWritingTones(showQuickAdjust);

  const [localDraftOverride, setLocalDraftOverride] = useState<ParkedDraft | null | undefined>(
    undefined
  );
  const [sending, setSending] = useState(false);
  const [confirmMissingAtt, setConfirmMissingAtt] = useState(false);
  const [rewritingLabel, setRewritingLabel] = useState<string | null>(null);
  const [activeToneId, setActiveToneId] = useState<string>(activePreset);
  const [undoRewriteText, setUndoRewriteText] = useState<string | null>(null);

  // Reset local overrides cleanly whenever thread changes (fixes stale override bug)
  useEffect(() => {
    setLocalDraftOverride(undefined);
    setConfirmMissingAtt(false);
    setRewritingLabel(null);
    setUndoRewriteText(null);
  }, [row.id]);

  useEffect(() => {
    setActiveToneId(activePreset);
  }, [activePreset]);

  const parked =
    localDraftOverride !== undefined ? localDraftOverride : parkedDrafts[row.id] ?? null;
  const predraft = !parked && localDraftOverride === undefined ? predrafts[row.id] : undefined;
  const text = parked?.text ?? predraft?.text ?? '';

  const noteBoldTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const smallBoldTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  if (!text.trim()) {
    if (predrafting) {
      return (
        <div
          role="status"
          data-testid={testId === 'waiting-reply-card' ? 'waiting-reply-predrafting' : testId}
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            gap: SPACE.s,
            minHeight: HEIGHT.compact,
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
            ...style,
          }}
        >
          <ProgressDot decorative />
          <span>Drafting a reply…</span>
        </div>
      );
    }
    return null;
  }

  const isKept = Boolean(parked);
  const replyAll = parked?.replyAll ?? preferences.replyDefault === 'replyAll';
  const files = parked?.files ?? [];
  const account = accounts.find((a) => a.id === row.account.id) ?? accounts[0];
  const recipients = getReplyRecipientsSummary(row, account?.email ?? '');
  const answeringId = parked?.answering ?? predraft?.messageId ?? null;
  const newerSince = Boolean(
    answeringId &&
      recipients.latestIncoming &&
      recipients.latestIncoming.id !== answeringId
  );
  const maySent = Boolean(parked?.maySent);
  const canSendFromCard = !maySent && !newerSince;
  const missingAttachment = files.length === 0 && mentionsAttachment(text);
  const sendToLabel = replyAll ? recipients.everyoneLabel : recipients.senderName;

  const isRuled = ink.style.cards === 'ruled';

  const handleQuickSend = async (): Promise<void> => {
    if (!canSendFromCard || sending) return;
    if (missingAttachment && !confirmMissingAtt) {
      setConfirmMissingAtt(true);
      return;
    }
    setConfirmMissingAtt(false);
    setSending(true);
    const snapshotDraft: ParkedDraft = {
      text,
      replyAll,
      files,
      answering: answeringId,
      maySent,
    };
    setLocalDraftOverride(null);
    try {
      await sendReply({
        skipAttachmentCheck: missingAttachment,
        overrideDraft: {
          threadKey: row.id,
          text: snapshotDraft.text,
          replyAll: snapshotDraft.replyAll,
          files: snapshotDraft.files,
          answering: snapshotDraft.answering,
        },
      });
      onDidSend?.();
    } catch {
      setLocalDraftOverride(snapshotDraft);
    } finally {
      setSending(false);
    }
  };

  const handleDiscard = async (): Promise<void> => {
    const previous: ParkedDraft = {
      text,
      replyAll,
      files,
      answering: answeringId,
      maySent,
    };
    setLocalDraftOverride(null);
    await bridge.mail.draftsDeleteReply(row.id).catch(() => {});
    pushToast({
      text: 'Draft discarded',
      tone: 'note',
      action: 'Undo',
      durationMs: preferences.undoSeconds * 1000,
      onAction: () => {
        setLocalDraftOverride(previous);
        void bridge.mail.draftsSaveReply(row.id, previous).catch(() => {});
      },
    });
  };

  const handleRewrite = async (params: {
    instruction: string;
    toneId?: string;
    label: string;
  }): Promise<void> => {
    if (!text.trim() || rewritingLabel) return;
    setRewritingLabel(params.label);
    if (params.toneId) setActiveToneId(params.toneId);
    try {
      const res = await callV14WritingRewrite(bridge, {
        text,
        instruction: params.instruction,
        tone: params.toneId ?? activeToneId,
        threadKey: row.id,
      });
      setUndoRewriteText(res.originalText || text);
      const nextDraft: ParkedDraft = {
        text: res.text,
        replyAll,
        files,
        answering: answeringId,
        maySent,
      };
      setLocalDraftOverride(nextDraft);
      await bridge.mail.draftsSaveReply(row.id, nextDraft).catch(() => {});
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not update draft.',
        tone: 'failed',
      });
    } finally {
      setRewritingLabel(null);
    }
  };

  const handleSelectTone = (starter: WritingToneStarter): void => {
    setActiveToneId(starter.id);
    void handleRewrite({
      instruction: starter.title,
      toneId: starter.id,
      label: starter.title,
    });
  };

  const handleUndoRewrite = (): void => {
    if (undoRewriteText === null) return;
    const restored: ParkedDraft = {
      text: undoRewriteText,
      replyAll,
      files,
      answering: answeringId,
      maySent,
    };
    setLocalDraftOverride(restored);
    setUndoRewriteText(null);
    void bridge.mail.draftsSaveReply(row.id, restored).catch(() => {});
  };

  return (
    <div
      data-testid={testId}
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.m,
        ...style,
      }}
    >
      <div
        role="region"
        aria-label={isKept ? 'Your draft' : 'Draft reply'}
        style={{
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.s,
          padding: SPACE.l,
          borderRadius: ink.radius.box,
          backgroundColor: isRuled ? 'transparent' : rgbaToCss(ink.card),
          border:
            isRuled || ink.increaseContrast
              ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
              : undefined,
        }}
      >
        {/* Header row: pencil icon + heading + "Not sent" badge */}
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
          <MailIcon
            icon="pencil.line"
            size={ICON_SIZE.inline}
            weight={600}
            color={rgbaToCss(ink.secondary)}
          />
          <span
            style={{
              flex: 1,
              minWidth: 0,
              fontFamily: noteBoldTypo.fontFamily,
              fontSize: noteBoldTypo.fontSizePx,
              fontWeight: noteBoldTypo.fontWeight,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {isKept ? (
              'Your draft'
            ) : predraft?.line ? (
              <>
                Draft reply, saying{' '}
                <span style={{ color: rgbaToCss(ink.primary) }}>{predraft.line}</span>
              </>
            ) : (
              'Draft reply'
            )}
          </span>
          <span
            data-testid="waiting-reply-not-sent"
            style={{
              fontFamily: smallBoldTypo.fontFamily,
              fontSize: smallBoldTypo.fontSizePx,
              fontWeight: smallBoldTypo.fontWeight,
              color: rgbaToCss(ink.secondary),
              flexShrink: 0,
            }}
          >
            Not sent
          </span>
        </div>

        {/* Recipient subtitle line matching macOS WaitingReply.swift:23-28 */}
        {canSendFromCard && sendToLabel && (
          <div
            data-testid="waiting-reply-recipient"
            style={{
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            To {sendToLabel}
          </div>
        )}

        {/* Draft text */}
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
          {text}
        </div>

        {predraft?.calendar && predraft.calendar.startsWith('Clashes') && (
          <span
            style={{
              fontFamily: noteBoldTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.amber),
            }}
          >
            Your calendar: {predraft.calendar.charAt(0).toLowerCase() + predraft.calendar.slice(1)}
          </span>
        )}

        {missingAttachment && (
          <span
            data-testid="missing-attachment-warning"
            style={{
              fontFamily: noteBoldTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.amber),
            }}
          >
            You mentioned an attachment, but no files are attached.
          </span>
        )}

        {maySent ? (
          <span
            style={{
              fontFamily: noteBoldTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.amber),
            }}
          >
            This reply may already have been sent. Open it to check before sending again.
          </span>
        ) : newerSince ? (
          <span
            style={{
              fontFamily: noteBoldTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.amber),
            }}
          >
            A newer message arrived after you wrote this. Open it to check it still fits.
          </span>
        ) : null}

        {/* Actions */}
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
              title={sending ? 'Sending…' : confirmMissingAtt ? 'Send anyway' : 'Send'}
              role="primary"
              size="compact"
              busy={sending}
              help={`Send this reply to ${sendToLabel}`}
              onClick={() => void handleQuickSend()}
            />
          )}
          <TextButton
            title="Edit"
            tone="accent"
            help="Edit reply, R"
            onClick={() => {
              startReply(row.id, { replyAll });
              updateReplyDraft({
                text,
                replyAll,
                files,
                answering: answeringId,
              });
            }}
          />
          <div style={{ flex: 1 }} />
          <TextButton
            title="Discard"
            tone="destructive"
            help="Discard this unsent reply"
            onClick={() => void handleDiscard()}
          />
        </div>
      </div>

      {/* Optional 1-line Tone Chips & Quick Rewrite bar directly under card */}
      {showQuickAdjust && (
        <WritingToneChips
          tones={tones}
          activeToneId={activeToneId}
          onSelectTone={handleSelectTone}
          hasText={text.trim().length > 0}
          onRewrite={handleRewrite}
          busyLabel={rewritingLabel}
          canUndoRewrite={undoRewriteText !== null}
          onUndoRewrite={handleUndoRewrite}
          disabled={engineStatus.state !== 'ready'}
        />
      )}
    </div>
  );
}

export interface ScheduledReplyLineProps {
  readonly item: ScheduledSend;
  readonly now?: Date;
  readonly onEdit?: () => void;
  readonly onCancel?: () => void;
}

/** Full-parity scheduled reply banner supporting waiting, sending, failed, maySent, newer, Retry, Edit & Cancel. */
export function ScheduledReplyLine({
  item,
  now = new Date(),
  onEdit,
  onCancel,
}: ScheduledReplyLineProps): React.ReactElement {
  const ink = useInk();
  const {
    preferences,
    cancelScheduledSend,
    updateScheduledSend,
    startReply,
    updateReplyDraft,
  } = useApp();
  const [retrying, setRetrying] = useState(false);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const is24Hour = preferences.clock === 'twentyFourHour';

  const handleEdit =
    onEdit ??
    (() => {
      void cancelScheduledSend(item.id, true).then(() => {
        if (item.threadKey) {
          startReply(item.threadKey, { replyAll: item.replyAll });
          updateReplyDraft({
            text: item.body,
            replyAll: item.replyAll,
            files: item.files,
            answering: item.answering,
          });
        }
      });
    });

  const handleCancel =
    onCancel ??
    (() => {
      void cancelScheduledSend(item.id, true);
    });

  const handleRetry = async (): Promise<void> => {
    if (retrying) return;
    setRetrying(true);
    try {
      await updateScheduledSend({
        id: item.id,
        sendAt: new Date(Date.now() + 2_000).toISOString(),
        retryFailed: true,
      });
    } finally {
      setRetrying(false);
    }
  };

  const isFailed = item.state === 'failed';
  const isSending = item.state === 'sending' || retrying;

  return (
    <div data-testid="scheduled-reply-line">
      <InfoCard tone={isFailed ? (item.maySent || item.newer ? 'amber' : 'red') : 'plain'}>
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.m,
              flexWrap: 'wrap',
            }}
          >
            <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s, flex: 1, minWidth: 160 }}>
              {isSending ? (
                <ProgressDot decorative />
              ) : (
                <MailIcon
                  icon="clock"
                  size={ICON_SIZE.inline}
                  color={rgbaToCss(isFailed ? ink.red : ink.secondary)}
                />
              )}
              <span
                style={{
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  color: rgbaToCss(isFailed ? ink.red : ink.primary),
                }}
              >
                {isSending
                  ? 'Sending scheduled reply…'
                  : isFailed
                    ? "Your scheduled reply didn't go"
                    : `Reply sends ${formatSnoozeUntil(item.sendAt, now, is24Hour)}`}
              </span>
            </div>

            {!isSending && (
              <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.m }}>
                {isFailed && !item.newer && (
                  <TextButton
                    title={item.maySent ? 'Send anyway' : 'Try again'}
                    tone="accent"
                    onClick={() => void handleRetry()}
                  />
                )}
                <TextButton
                  title="Edit"
                  tone={item.newer ? 'accent' : 'quiet'}
                  onClick={handleEdit}
                />
                <TextButton
                  title="Cancel send"
                  tone="destructive"
                  onClick={handleCancel}
                />
              </div>
            )}
          </div>

          {isFailed && (
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {item.maySent
                ? 'This reply may already have been sent. Check Sent before sending it again.'
                : item.newer
                  ? 'A newer message arrived on this thread. Edit to review before sending.'
                  : item.reason || "This reply couldn't be sent."}
            </span>
          )}
        </div>
      </InfoCard>
    </div>
  );
}
