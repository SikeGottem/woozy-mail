// "Anything left?" pieces around the inbox rows (macOS AnythingLeft.swift): the head saying what was checked, Reply / No reply needed, and drafts never sent.
import React from 'react';
import { EmptyState, SectionHeader, TextButton } from '../../components/ui';
import { resolveRoleTypography } from '../../theme/themes';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, SPACE } from '../../theme/types';
import type { LeftDraft, LeftHead } from './looseEnds';
import { formatRowTime } from './mailHelpers';

const MARGIN_LEFT = EDGE.text - EDGE.box;

export function LeftHeadView({
  head,
  onTryAgain,
}: {
  readonly head: LeftHead;
  readonly onTryAgain: () => void;
}): React.ReactElement {
  return (
    <div
      data-testid="left-head"
      aria-live="polite"
      style={{ padding: `${SPACE.s}px ${SPACE.m}px ${SPACE.xs}px ${MARGIN_LEFT}px` }}
    >
      <EmptyState
        title={head.title}
        detail={head.detail}
        busy={head.busy}
        actionTitle={head.tryAgain ? 'Try again' : undefined}
        onAction={head.tryAgain ? onTryAgain : undefined}
      />
    </div>
  );
}

/** Reply and No reply needed on their own line at the foot of a row under Waiting on you. */
export function OwedActions({
  onReply,
  onNoReplyNeeded,
}: {
  readonly onReply: () => void;
  readonly onNoReplyNeeded: () => void;
}): React.ReactElement {
  return (
    <div
      onClick={(e) => e.stopPropagation()}
      style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, marginTop: SPACE.xs }}
    >
      <TextButton title="Reply" tone="accent" help="Write back" onClick={onReply} />
      <TextButton
        title="No reply needed"
        tone="quiet"
        help="Take it off this list until they write again"
        onClick={onNoReplyNeeded}
      />
    </div>
  );
}

/** Unsent drafts: written here, or saved in a mailbox. */
export function LeftDraftList({
  drafts,
  now,
  is24Hour,
  onOpen,
  onNotNeeded,
}: {
  readonly drafts: readonly LeftDraft[];
  readonly now: Date;
  readonly is24Hour: boolean;
  readonly onOpen: (draft: LeftDraft) => void;
  readonly onNotNeeded: (draftId: string) => void;
}): React.ReactElement | null {
  const ink = useInk();
  if (drafts.length === 0) return null;
  const body = resolveRoleTypography(ink, 'body', 400, 'body');
  const note = resolveRoleTypography(ink, 'note', 400, 'body');
  const oneLine: React.CSSProperties = {
    minWidth: 0,
    overflow: 'hidden',
    textOverflow: 'ellipsis',
    whiteSpace: 'nowrap',
  };
  const noteText: React.CSSProperties = {
    fontFamily: note.fontFamily,
    fontSize: note.fontSizePx,
    lineHeight: note.lineHeightCss,
    color: rgbaToCss(ink.secondary),
  };
  return (
    <>
      <SectionHeader
        title="Unsent drafts"
        count={drafts.length}
        style={{ paddingLeft: MARGIN_LEFT, paddingTop: SPACE.m }}
      />
      {drafts.map((item) => (
        <div
          key={item.id}
          role="listitem"
          aria-label={`Unsent draft, ${item.name}, ${item.subject}`}
          data-testid={`left-draft-${item.id}`}
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.hair,
            padding: `${SPACE.s}px ${SPACE.m}px ${SPACE.s}px ${MARGIN_LEFT}px`,
          }}
        >
          <div style={{ display: 'flex', alignItems: 'baseline', gap: SPACE.s }}>
            <span
              style={{
                ...oneLine,
                flex: 1,
                fontFamily: body.fontFamily,
                fontSize: body.fontSizePx,
                lineHeight: body.lineHeightCss,
                color: rgbaToCss(ink.primary),
              }}
            >
              {item.name}
            </span>
            {item.kind === 'mailbox' && (
              <span className="woozy-tabular-nums" style={{ ...noteText, whiteSpace: 'nowrap' }}>
                {formatRowTime(item.draft.savedAt, now, is24Hour)}
              </span>
            )}
          </div>
          <span style={{ ...noteText, ...oneLine }}>{item.subject}</span>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, marginTop: SPACE.xs }}>
            {item.kind === 'mailbox' ? (
              <>
                {item.draft.webUrl && (
                  <TextButton
                    title={item.account?.kind === 'outlook' ? 'Open in Outlook' : 'Open in Gmail'}
                    tone="accent"
                    leaves
                    onClick={() => onOpen(item)}
                  />
                )}
                <TextButton
                  title="Not needed"
                  tone="quiet"
                  help="Take it off this list. The draft stays in your mailbox"
                  onClick={() => onNotNeeded(item.id)}
                />
              </>
            ) : (
              <TextButton title="Go on writing" tone="accent" onClick={() => onOpen(item)} />
            )}
          </div>
        </div>
      ))}
    </>
  );
}
