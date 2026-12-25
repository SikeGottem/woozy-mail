// The open email's actions: words with their keys down the right, or one row along the bottom of a narrow window. Only what applies is listed.
import React from 'react';
import type { InboxRow } from '../../types/models';
import { getFreshBrief } from '../mail/mailHelpers';
import type { MailActions } from './mailActions';
import { ActionRow, BarWord } from './UnfoldKit';
import { pageFill, UNFOLD } from './unfoldStyle';
import { useInk } from '../../theme/ThemeProvider';

export interface EmailActionsProps {
  readonly row: InboxRow;
  readonly archived: boolean;
  /** A reply or a task is open: those come first, and the email itself waits. */
  readonly busy: boolean;
  readonly act: MailActions;
}

/** Handled can be said of mail that needs you, and taken back. */
export function canToggleHandled(row: InboxRow, archived: boolean): boolean {
  return !archived && (row.isHandled || getFreshBrief(row)?.kind === 'needsYou');
}

export function EmailActions({ row, archived, busy, act }: EmailActionsProps): React.ReactElement {
  const letGo = act.letGo(row);
  return (
    <div role="group" aria-label="Actions" data-unfold-actions="">
      <ActionRow
        title={row.thread.isReplied ? 'Reply again' : 'Reply'}
        shortcut="R"
        help="Write your own reply, R"
        onClick={act.ownReply}
      />
      {!act.inReach(row) ? null : archived ? (
        <ActionRow title="To inbox" aria-label="Move to inbox" help="Move to inbox, E" disabled={busy} onClick={() => act.archive(row)} />
      ) : (
        <>
          <ActionRow title="Archive" shortcut="E" help="Archive, E" disabled={busy} onClick={() => act.archive(row)} />
          <ActionRow
            title="Snooze"
            shortcut="B"
            help="Snooze, B"
            aria-haspopup="menu"
            data-unfold-anchor="snooze"
            disabled={busy}
            onClick={() => act.snooze(row.id)}
          />
        </>
      )}
      {!row.link && (
        <ActionRow title="Add task" shortcut="T" help="Add a task from it, T" disabled={busy} onClick={() => act.task(row.id)} />
      )}
      {letGo && !canToggleHandled(row, archived) && (
        <ActionRow title={letGo.kind === 'owed' ? 'Not needed' : letGo.title} aria-label={letGo.title} help={letGo.help} disabled={busy} onClick={letGo.run} />
      )}
      {canToggleHandled(row, archived) && (
        <ActionRow
          title={row.isHandled ? 'Not handled' : 'Handled'}
          aria-label={row.isHandled ? 'Mark not handled' : 'Mark handled'}
          shortcut="H"
          help={row.isHandled ? 'Mark not handled, H' : 'Mark handled, H'}
          disabled={busy}
          onClick={() => act.handled(row.id)}
        />
      )}
      <ActionRow
        title="More"
        aria-label="More actions"
        aria-haspopup="menu"
        data-unfold-anchor="more"
        data-testid="more-actions-btn"
        disabled={busy}
        onClick={act.more}
      />
      <div style={{ height: 14 }} />
      <ActionRow title="Next" aria-label="Next email" shortcut="J" help="Next email, J" onClick={act.next} />
      <ActionRow
        title="Close"
        aria-label={busy ? 'Close reply' : 'Close email'}
        shortcut="Esc"
        help={busy ? 'Close it, Esc. What you wrote is kept.' : 'Close, Esc'}
        onClick={act.back}
      />
    </div>
  );
}

export function StackedActions({ row, archived, busy, act }: EmailActionsProps): React.ReactElement {
  const ink = useInk();
  const letGo = act.letGo(row);
  return (
    <div
      role="group"
      aria-label="Actions"
      data-unfold-actions=""
      data-testid="stacked-actions"
      style={{
        flexShrink: 0,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'space-between',
        gap: 8,
        height: UNFOLD.bar,
        padding: '0 var(--unfold-trailing) 0 var(--unfold-leading)',
        borderTop: 'var(--unfold-rule)',
        ...pageFill(ink),
      }}
    >
      <BarWord title="Reply" help="Write your own reply, R" onClick={act.ownReply} />
      {act.inReach(row) ? (
        <BarWord
          title={archived ? 'To inbox' : 'Archive'}
          aria-label={archived ? 'Move to inbox' : 'Archive'}
          help={archived ? 'Move to inbox, E' : 'Archive, E'}
          disabled={busy}
          onClick={() => act.archive(row)}
        />
      ) : (
        letGo && <BarWord title={letGo.title} help={letGo.help} disabled={busy} onClick={letGo.run} />
      )}
      {!archived && act.inReach(row) && (
        <BarWord
          title="Snooze"
          help="Snooze, B"
          aria-haspopup="menu"
          data-unfold-anchor="snooze"
          disabled={busy}
          onClick={() => act.snooze(row.id)}
        />
      )}
      <BarWord
        title="More"
        aria-label="More actions"
        aria-haspopup="menu"
        data-unfold-anchor="more"
        data-testid="more-actions-btn"
        disabled={busy}
        onClick={act.more}
      />
      <BarWord
        title="Close"
        aria-label={busy ? 'Close reply' : 'Close email'}
        help={busy ? 'Close it, Esc. What you wrote is kept.' : 'Close, Esc'}
        onClick={act.back}
      />
    </div>
  );
}
