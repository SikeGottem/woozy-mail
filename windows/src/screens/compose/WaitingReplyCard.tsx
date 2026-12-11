// WaitingReplyCard (parked or pre-written reply shown in Reading Pane while ReplyPane is closed) and ScheduledReplyLine (quiet thread banner for a scheduled reply).
import React, { useState, type CSSProperties } from 'react';
import {
  MailButton,
  MailIcon,
  ProgressDot,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state';
import {
  ICON_SIZE,
  resolveRoleTypography,
  rgbaToCss,
  SPACE,
  STROKE,
  useInk,
} from '../../theme';
import type { InboxRow, ScheduledSend } from '../../types/models';
import { formatScheduledExact, getReplyRecipientsSummary } from './composeHelpers';

export interface WaitingReplyCardProps {
  readonly row: InboxRow;
  readonly className?: string;
  readonly style?: CSSProperties;
}

/**
 * Displays a parked user draft or pre-written AI draft in its own `wash` box under the brief
 * when `ReplyPane` is closed (docs/DESIGN.md:150). Never sends automatically!
 */
export function WaitingReplyCard({
  row,
  className,
  style,
}: WaitingReplyCardProps): React.ReactElement | null {
  const ink = useInk();
  const {
    accounts,
    parkedDrafts,
    predrafts,
    bridge,
    startReply,
    updateReplyDraft,
    closeReplyPane,
    pushToast,
  } = useApp();

  const [sending, setSending] = useState(false);
  const [dismissed, setDismissed] = useState(false);

  const parked = parkedDrafts[row.id];
  const predraft = !parked ? predrafts[row.id] : undefined;
  const text = parked?.text ?? predraft?.text ?? '';
  if (dismissed || !text.trim()) return null;

  const isKept = Boolean(parked);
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

  const noteBoldTypo = resolveRoleTypography(ink, 'note', 600, 'body');
  const bodyTypo = resolveRoleTypography(ink, 'body', 400, 'body');
  const smallBoldTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  const isRuled = ink.style.cards === 'ruled';

  const handleQuickSend = async (): Promise<void> => {
    if (!canSendFromCard || sending) return;
    setSending(true);
    try {
      await bridge.mail.sendReply({
        threadKey: row.id,
        body: text,
        replyAll: parked?.replyAll ?? true,
        files: parked?.files ?? [],
        answering: answeringId,
      });
      setDismissed(true);
      pushToast({ text: 'Reply sent', tone: 'done' });
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Reply could not be sent.',
        tone: 'failed',
      });
      startReply(row.id);
    } finally {
      setSending(false);
    }
  };

  const handleDiscard = async (): Promise<void> => {
    setDismissed(true);
    await bridge.mail.draftsDeleteReply(row.id).catch(() => {});
    await closeReplyPane(true);
  };

  return (
    <div
      role="region"
      aria-label={isKept ? 'Your draft' : 'Draft reply'}
      data-testid="waiting-reply-card"
      className={className}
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
        ...style,
      }}
    >
      {/* Header row */}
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
            fontFamily: noteBoldTypo.fontFamily,
            fontSize: noteBoldTypo.fontSizePx,
            fontWeight: noteBoldTypo.fontWeight,
            color: rgbaToCss(ink.secondary),
          }}
        >
          {isKept
            ? 'Your draft'
            : predraft?.line
              ? `Draft reply, saying ${predraft.line}`
              : 'Draft reply'}
        </span>
        <span
          style={{
            fontFamily: smallBoldTypo.fontFamily,
            fontSize: smallBoldTypo.fontSizePx,
            fontWeight: smallBoldTypo.fontWeight,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Not sent
        </span>
      </div>

      {/* Draft text */}
      <div
        style={{
          fontFamily: bodyTypo.fontFamily,
          fontSize: bodyTypo.fontSizePx,
          lineHeight: bodyTypo.lineHeightCss,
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
          Your calendar: {predraft.calendar}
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
          paddingTop: SPACE.xs,
        }}
      >
        {canSendFromCard && (
          <MailButton
            title={sending ? 'Sending…' : 'Send'}
            size="compact"
            busy={sending}
            onClick={() => void handleQuickSend()}
          />
        )}
        <TextButton
          title="Edit"
          tone="accent"
          help="Edit draft, R"
          onClick={() => {
            startReply(row.id, { replyAll: parked?.replyAll ?? true });
            updateReplyDraft({
              text,
              replyAll: parked?.replyAll ?? true,
              files: parked?.files ?? [],
              answering: answeringId,
            });
          }}
        />
        <div style={{ flex: 1 }} />
        <TextButton
          title="Discard draft"
          tone="destructive"
          onClick={() => void handleDiscard()}
        />
      </div>
    </div>
  );
}

export interface ScheduledReplyLineProps {
  readonly item: ScheduledSend;
  readonly now?: Date;
  readonly onEdit?: () => void;
  readonly onCancel?: () => void;
}

/** Quiet single-line notice on a thread that currently has a reply scheduled. */
export function ScheduledReplyLine({
  item,
  now = new Date(),
  onEdit,
  onCancel,
}: ScheduledReplyLineProps): React.ReactElement {
  const ink = useInk();
  const { preferences, cancelScheduledSend, startReply, updateReplyDraft } = useApp();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const is24Hour = preferences.clock === 'twentyFourHour';

  const handleEdit = onEdit ?? (() => {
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

  const handleCancel = onCancel ?? (() => {
    void cancelScheduledSend(item.id, true);
  });

  return (
    <div
      data-testid="scheduled-reply-line"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.xs,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m }}>
        <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.s }}>
          {item.state === 'sending' ? (
            <ProgressDot decorative />
          ) : (
            <MailIcon icon="clock" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
          )}
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(item.state === 'failed' ? ink.red : ink.secondary),
            }}
          >
            {item.state === 'sending'
              ? 'Sending scheduled reply…'
              : item.state === 'failed'
                ? "Your scheduled reply didn't go"
                : `Reply sends ${formatScheduledExact(item.sendAt, now, is24Hour)}`}
          </span>
        </div>

        {item.state !== 'sending' && (
          <div style={{ display: 'inline-flex', alignItems: 'center', gap: SPACE.l }}>
            <TextButton
              title="Edit"
              tone={item.newer ? 'accent' : 'quiet'}
              onClick={handleEdit}
            />
            <TextButton title="Cancel" tone="quiet" onClick={handleCancel} />
          </div>
        )}
      </div>

      {item.state === 'failed' && item.reason && (
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.red),
          }}
        >
          {item.reason}
        </span>
      )}
    </div>
  );
}
