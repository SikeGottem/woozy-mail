// "Anything left?" as Unfold draws it: one line saying how much is left and what was checked, and each unsent draft on a line of its own. Who is waiting and who hasn't answered are ordinary lines (macOS UnfoldLeft.swift).
import React from 'react';
import { ProgressDot, TextButton } from '../../components/ui';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import type { LeftDraft, LeftHead } from '../mail/looseEnds';
import { formatRowTime } from '../mail/mailHelpers';
import { PlainLine, UnfoldLine, useColumns, useNoteStyle } from './UnfoldKit';
import { headlineStyle, UNFOLD, wordsStyle } from './unfoldStyle';

export interface UnfoldLeft {
  readonly head: LeftHead;
  /** A look is out, the first or a later one. */
  readonly looking: boolean;
  readonly tryAgain: () => void;
  /** Written here first, then saved in a mailbox. */
  readonly drafts: readonly LeftDraft[];
  readonly notNeeded: (draftId: string) => void;
}

/** How much is left in the headline's face, with what was checked, and what wasn't, under it. */
export function LeftHeadLine({ left }: { readonly left: UnfoldLeft }): React.ReactElement {
  const ink = useInk();
  const columns = useColumns();
  const note = useNoteStyle();
  const { head } = left;
  return (
    <PlainLine tall ruled data-testid="left-head">
      <div style={{ display: 'flex', alignItems: 'baseline', gap: 16, padding: '8px 0' }}>
        <div aria-live="polite" style={{ flex: 1, minWidth: 0, display: 'grid', gap: 2 }}>
          <span style={{ display: 'flex', alignItems: 'center', gap: 12 }}>
            <h2
              className="woozy-role-display"
              style={{ ...headlineStyle(ink, columns.line, 500), color: rgbaToCss(ink.primary), margin: 0 }}
            >
              {head.title}
            </h2>
            {(head.busy || left.looking) && <ProgressDot />}
          </span>
          {head.detail && <span style={note}>{head.detail}</span>}
        </div>
        {head.tryAgain && <TextButton title="Try again" tone="accent" onClick={left.tryAgain} />}
      </div>
    </PlainLine>
  );
}

/** One unsent draft: who to, what about, and the way back into it. */
export function LeftDraftLine({
  draft,
  now,
  is24,
  onOpen,
  onNotNeeded,
}: {
  readonly draft: LeftDraft;
  readonly now: Date;
  readonly is24: boolean;
  readonly onOpen: () => void;
  readonly onNotNeeded: () => void;
}): React.ReactElement {
  const ink = useInk();
  const note = useNoteStyle();
  const words = { ...wordsStyle(ink, 15), color: rgbaToCss(ink.primary) };
  const inMailbox = draft.kind === 'mailbox';
  const open = !inMailbox ? (
    <TextButton title="Go on writing" tone="accent" onClick={onOpen} />
  ) : draft.draft.webUrl ? (
    <TextButton title={draft.account?.kind === 'outlook' ? 'Open in Outlook' : 'Open in Gmail'} tone="accent" leaves onClick={onOpen} />
  ) : null;
  return (
    <div
      role="group"
      aria-label={`Unsent draft, ${draft.name}, ${draft.subject}`}
      data-testid={`left-draft-${draft.id}`}
      className="unfold-ruled"
    >
      <UnfoldLine height={UNFOLD.read} who={<span className="unfold-cut" style={{ ...words, display: 'block' }}>{draft.name}</span>} end={open}>
        <span style={{ display: 'flex', alignItems: 'baseline', gap: 16 }}>
          <span className="unfold-cut" style={{ ...words, flex: 1 }}>
            {draft.subject}
          </span>
          <span className="woozy-tabular-nums" style={{ ...note, whiteSpace: 'nowrap' }}>
            {inMailbox ? `Saved ${formatRowTime(draft.draft.savedAt, now, is24)}` : 'Not sent'}
          </span>
          {inMailbox && (
            <TextButton title="Not needed" help="Take it off this list. The draft stays in your mailbox" onClick={onNotNeeded} />
          )}
        </span>
      </UnfoldLine>
    </div>
  );
}
