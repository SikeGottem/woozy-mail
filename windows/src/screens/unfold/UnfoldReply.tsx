// The answers under an open email: numbered lines, each opening in its own place into a draft that can be changed, the last one empty for your own words. Only Send sends.
import React, { useEffect, useRef } from 'react';
import { useInk } from '../../theme/ThemeProvider';
import type { InboxRow } from '../../types/models';
import { ReplyPane } from '../compose/ReplyPane';
import type { AnswerPick, MailActions } from './mailActions';
import { useNoteStyle } from './UnfoldKit';
import { UNFOLD, wordsStyle } from './unfoldStyle';

export interface UnfoldReplyProps {
  readonly row: InboxRow;
  readonly answers: readonly string[];
  /** False when a reply would reach nobody. */
  readonly takesReply: boolean;
  readonly drafting: boolean;
  /** The answer whose line is open as the draft. Null with a draft open means it is your own. */
  readonly direction: string | null;
  readonly hasKeptDraft: boolean;
  readonly pick: AnswerPick | null;
  readonly free: { readonly words: string; readonly open: () => void } | null;
  readonly act: MailActions;
  readonly onDidSend: () => void;
  /** What comes first: a reply already scheduled, or what follows one just sent. */
  readonly children?: React.ReactNode;
}

function AnswerLine({
  number,
  title,
  on,
  numbered,
  onPick,
}: {
  readonly number: number;
  readonly title: string;
  readonly on: boolean;
  readonly numbered: boolean;
  readonly onPick: () => void;
}): React.ReactElement {
  const ink = useInk();
  const note = useNoteStyle();
  return (
    <button
      type="button"
      onClick={onPick}
      aria-pressed={on}
      aria-label={numbered ? `${number}, ${title}` : title}
      aria-keyshortcuts={numbered ? String(number) : 'R'}
      title={on ? undefined : 'Opens a draft you can change. Nothing is sent.'}
      data-unfold-answer={number}
      className="unfold-answer woozy-focusable"
      style={{ minHeight: UNFOLD.answer }}
    >
      {numbered && (
        <span aria-hidden="true" className="woozy-tabular-nums" style={{ ...note, width: 26, flexShrink: 0 }}>
          {number}
        </span>
      )}
      <span style={wordsStyle(ink, 17, on ? 600 : 500)}>{title}</span>
    </button>
  );
}

export function UnfoldReply({
  row,
  answers,
  takesReply,
  drafting,
  direction,
  hasKeptDraft,
  pick,
  free,
  act,
  onDidSend,
  children,
}: UnfoldReplyProps): React.ReactElement {
  const note = useNoteStyle();
  const root = useRef<HTMLElement>(null);
  const picked = drafting && direction !== null && answers.includes(direction) ? direction : null;
  const own = hasKeptDraft && !drafting ? 'Go on with your draft' : row.thread.isReplied ? 'Write another reply' : 'Write your own';

  // A closed draft gives the keyboard back to the line that held it.
  const last = useRef<number | null>(null);
  useEffect(() => {
    if (drafting) {
      last.current = picked === null ? answers.length + 1 : answers.indexOf(picked) + 1;
    } else if (last.current !== null) {
      const line = root.current?.querySelector<HTMLElement>(`[data-unfold-answer="${last.current}"]`);
      last.current = null;
      if (!document.activeElement || document.activeElement === document.body) line?.focus({ preventScroll: true });
    }
  }, [drafting, picked, answers]);

  // One flat list with the draft as a child of its own, so moving to another answer keeps the same draft and what is in it.
  const lines: React.ReactElement[] = [];
  const draft = (
    <div key="draft" data-unfold-draft="">
      <ReplyPane row={row} pick={pick} onDidSend={onDidSend} />
    </div>
  );
  answers.forEach((answer, index) => {
    lines.push(
      <div key={`answer-${answer}`} className="unfold-answer-line">
        <AnswerLine number={index + 1} title={answer} on={picked === answer} numbered onPick={() => act.pickAnswer(answer)} />
      </div>
    );
    if (picked === answer) lines.push(draft);
  });
  lines.push(
    <div key="own" className="unfold-answer-line">
      <AnswerLine
        number={answers.length + 1}
        title={own}
        on={drafting && picked === null}
        numbered={answers.length > 0}
        onPick={act.ownReply}
      />
    </div>
  );
  if (drafting && picked === null) lines.push(draft);

  return (
    <section ref={root} aria-label="Reply" data-testid="unfold-reply">
      {children}
      {(drafting || takesReply) && (
        <>
          <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 16, height: 34 }}>
            <h3 style={{ ...note, margin: 0, fontWeight: 400 }}>{answers.length > 0 ? 'Start a reply' : 'Reply'}</h3>
            {free && (
              <button
                type="button"
                className="unfold-free woozy-focusable"
                title="Open that day in the calendar"
                onClick={free.open}
                style={{ ...note, color: undefined }}
              >
                {free.words}
              </button>
            )}
          </div>
          {lines}
        </>
      )}
    </section>
  );
}
