// One line of the mail list and what it unfolds into: who, what is wanted and the one fact that matters, then in the same place the whole email. Its header is the same button both ways: a click opens it, another closes it.
import React, { memo } from 'react';
import { MailIcon } from '../../components/ui';
import { deadlineToneColor, rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import type { InboxRow } from '../../types/models';
import { sameValues } from '../../utils/keepUnchanged';
import { formatRowTime, rowSenderDisplay } from '../mail/mailHelpers';
import type { MailActions } from './mailActions';
import { UnfoldLine, useColumns, useNoteStyle } from './UnfoldKit';
import { headlineStyle, openBandFill, UNFOLD, wordsStyle } from './unfoldStyle';
import { dueWords, followUpWords, isBig, lineFacts, lineHeadline, lineSpoken, lineTooltip, type LineState } from './unfoldWords';

export interface UnfoldBandProps {
  readonly row: InboxRow;
  readonly state: LineState;
  readonly selected: boolean;
  readonly archived: boolean;
  /** There is something here to archive or snooze. */
  readonly inReach: boolean;
  /** The same object at every draw, or every line is drawn again with it. */
  readonly act: MailActions;
  readonly headRef?: React.Ref<HTMLDivElement>;
  /** The open email's inside. */
  readonly children?: React.ReactNode;
}

/** The one thing done straight from the list, which takes the fact's place under the pointer. */
function quickFor(
  row: InboxRow,
  state: LineState,
  archived: boolean,
  inReach: boolean,
  act: MailActions
): { title: string; help: string; accent?: boolean; always?: boolean; run: () => void } | null {
  if (state.open) return null;
  if (row.snooze && Date.parse(row.snooze.until) > state.now.getTime()) {
    return { title: 'Wake now', help: 'Back in your inbox now', accent: true, run: () => act.wake(row.id) };
  }
  if (state.kind === 'noReply') {
    return { title: 'Nudge', help: 'Write to them again', accent: true, always: true, run: () => act.reply(row.id) };
  }
  const letGo = act.letGo(row);
  if (letGo) return { title: letGo.title, help: letGo.help, run: () => act.letGo(row)?.run() };
  if (!inReach) return null;
  return archived
    ? { title: 'Move to inbox', help: 'Move to inbox', run: () => act.archive(row) }
    : { title: 'Archive', help: 'Archive, E', run: () => act.archive(row) };
}

/** Two sets of props draw the same line. An open one is always drawn: its email is inside it. */
export function sameBand(a: UnfoldBandProps, b: UnfoldBandProps): boolean {
  if (a.state.open || b.state.open) return false;
  const { state: stateA, ...restA } = a;
  const { state: stateB, ...restB } = b;
  const { labels: labelsA, ...factsA } = stateA;
  const { labels: labelsB, ...factsB } = stateB;
  return sameValues(restA, restB) && sameValues(factsA, factsB) && labelsA.join('\n') === labelsB.join('\n');
}

export const UnfoldBand = memo(function UnfoldBand({ row, state, selected, archived, inReach, act, headRef, children }: UnfoldBandProps): React.ReactElement {
  const ink = useInk();
  const columns = useColumns();
  const note = useNoteStyle();
  const big = isBig(state.kind);
  const { open } = state;
  const unread = row.thread.isUnread;
  const name = rowSenderDisplay(row, state.filter);
  const headline = lineHeadline(row, state.kind);
  const time = formatRowTime(row.thread.lastDate, state.now, state.is24);
  const due = dueWords(row, state);
  const quick = quickFor(row, state, archived, inReach, act);
  const primary = rgbaToCss(ink.primary);
  const secondary = rgbaToCss(ink.secondary);
  const twoLines = big || open;

  const nameText = (
    <span
      className="unfold-cut"
      style={{ ...wordsStyle(ink, 15, twoLines ? 600 : 400), color: twoLines || unread ? primary : secondary }}
    >
      {name}
    </span>
  );
  const timeText = (
    <span className="unfold-cut woozy-tabular-nums" style={{ ...wordsStyle(ink, 15), color: secondary, flexShrink: 0 }}>
      {time}
    </span>
  );
  const who = columns.stacked ? (
    <span style={{ display: 'flex', alignItems: 'baseline', gap: 8, minWidth: 0 }}>
      {nameText}
      {twoLines && timeText}
    </span>
  ) : twoLines ? (
    <span style={{ display: 'grid', gap: 1 }}>
      {nameText}
      {timeText}
    </span>
  ) : (
    <span style={{ display: 'grid' }}>{nameText}</span>
  );

  const fact = (
    <span
      className="unfold-fact"
      data-gives={quick !== null}
      data-hidden={quick?.always === true}
      style={{ display: 'inline-flex', alignItems: 'center', gap: 5, whiteSpace: 'nowrap', minWidth: 0 }}
    >
      {row.thread.isStarred && <MailIcon icon="star.fill" size={11} color={rgbaToCss(ink.amber)} />}
      {due ? (
        <span style={{ ...wordsStyle(ink, 15, due.tone === 'plain' ? 400 : 600), color: rgbaToCss(deadlineToneColor(ink, due.tone)) }}>
          {due.words}
        </span>
      ) : (
        <span className="unfold-cut woozy-tabular-nums" style={{ ...wordsStyle(ink, 15), color: secondary }}>
          {lineFacts(row, state)[0] ?? ''}
        </span>
      )}
    </span>
  );

  const face = open ? (
    <UnfoldLine height={UNFOLD.header} who={who} end={fact}>
      <span
        className="woozy-role-display unfold-headline"
        style={{ ...headlineStyle(ink, columns.open, 600), color: primary, padding: columns.stacked ? 0 : '16px 0' }}
      >
        {headline}
      </span>
    </UnfoldLine>
  ) : big ? (
    <UnfoldLine height={UNFOLD.need} who={who} end={fact}>
      <span style={{ display: 'grid', gap: 1 }}>
        <span
          className={columns.stacked ? 'woozy-role-display unfold-two' : 'woozy-role-display unfold-cut'}
          style={{
            ...headlineStyle(ink, columns.line, 500),
            color: row.thread.isReplied && state.kind === 'need' ? secondary : primary,
          }}
        >
          {headline}
        </span>
        {state.kind === 'noReply' && state.followUp && (
          <span className="unfold-cut" style={note}>
            {followUpWords(state.followUp, state.now)}
          </span>
        )}
      </span>
    </UnfoldLine>
  ) : (
    <UnfoldLine height={UNFOLD.read} who={who} end={fact}>
      <span className="unfold-cut" style={{ ...wordsStyle(ink, 15), color: unread ? primary : secondary, display: 'block' }}>
        {headline}
      </span>
    </UnfoldLine>
  );

  const press = (): void => (open ? act.close() : act.open(row.id));
  const button = (
    <button
      type="button"
      data-testid={`inbox-row-${row.id}`}
      data-unfold-line={row.id}
      className="unfold-linebutton woozy-focusable"
      aria-expanded={open}
      aria-label={open ? `${headline}. From ${name}` : lineSpoken(row, state)}
      title={open ? 'Close, Esc' : lineTooltip(row, state)}
      onClick={press}
    >
      <span aria-hidden="true" style={{ display: 'block' }}>
        {face}
      </span>
    </button>
  );

  return (
    <div
      className="unfold-band"
      data-open={open}
      data-selected={selected}
      data-unfold-band={row.id}
      style={open ? openBandFill(ink) : undefined}
      onContextMenu={(event) => {
        if (open && !(event.target as Element).closest('[data-unfold-line]')) return;
        event.preventDefault();
        act.lineMenu(row, state.kind === 'noReply', {
          left: event.clientX,
          right: event.clientX,
          top: event.clientY,
          bottom: event.clientY,
        });
      }}
    >
      <div ref={headRef} className="unfold-head" style={open ? openBandFill(ink) : undefined}>
        {open ? <h2 style={{ margin: 0, font: 'inherit' }}>{button}</h2> : button}
        {unread && !open && (
          <span
            aria-hidden="true"
            data-testid={`unread-dot-${row.id}`}
            style={{
              position: 'absolute',
              left: UNFOLD.dot - 4,
              top: (big ? (columns.stacked ? 21 : 23) : columns.stacked ? 21 : UNFOLD.read / 2) - 4,
              width: 8,
              height: 8,
              borderRadius: ink.style.squareShapes ? 0 : 4,
              backgroundColor: rgbaToCss(ink.accent),
              pointerEvents: 'none',
            }}
          />
        )}
        {/* The keyboard and a screen reader have E, W and the line's menu for the same: the line itself is one button. */}
        {quick && (
          <span className="unfold-quick" data-always={quick.always === true} aria-hidden="true">
            <button
              type="button"
              tabIndex={-1}
              data-testid={`line-quick-${row.id}`}
              className="unfold-word"
              title={quick.help}
              onClick={quick.run}
              style={{
                ...wordsStyle(ink, 15, quick.accent ? 600 : 400),
                color: quick.accent ? rgbaToCss(ink.accentText) : undefined,
              }}
            >
              {quick.title}
            </button>
          </span>
        )}
      </div>
      {open && children}
    </div>
  );
}, sameBand);
