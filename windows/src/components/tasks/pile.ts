// The words and order behind "Clear the pile": the quiet line, how long a task has sat untouched, and the note after each choice. Which tasks are in the pile is the bridge's rule (TaskPile.swift).
import type { TodoTask } from '../../types/models';
import { formatIsoDate, parseIsoDate } from '../../utils/dateParser';

export const PILE_HELP = 'No date and untouched for a week or more. Go through them one at a time.';

/** "12 in the pile" */
export function pileLineWords(count: number): string {
  return `${count} in the pile`;
}

/** "Idle 9 days", then whole weeks from a fortnight on. */
export function untouchedWords(days: number | null | undefined): string {
  if (days === null || days === undefined || days <= 0) return 'No date';
  if (days < 14) return `Idle ${days} day${days === 1 ? '' : 's'}`;
  return `Idle ${Math.floor(days / 7)} weeks`;
}

/** A title cut to fit the toast. */
export function shortTitle(title: string): string {
  return title.length > 40 ? `${title.slice(0, 39)}…` : title;
}

/** "Today: Renew the card", or "Thu 24 Dec: Renew the card" for another day. */
export function pileMovedWords(day: string, title: string, now: Date): string {
  const date = parseIsoDate(day);
  const when =
    date === null || day === formatIsoDate(now)
      ? 'Today'
      : date.toLocaleDateString('en-AU', { weekday: 'short', day: 'numeric', month: 'short' }).replace(',', '');
  return `${when}: ${shortTitle(title)}`;
}

/** The note once Woozy Todo has kept a drop for a yes of its own. It has to say the task is still there. */
export function pileWaitsWords(title: string): string {
  return `Not dropped yet. Confirm it in Woozy Todo: ${shortTitle(title)}`;
}

/**
 * The tasks still to go through: the bridge's pile, then any put back by Undo while the pass is open (undoing one counts as touching
 * it, so the bridge no longer lists it), without the ones just dealt with here.
 */
export function pileLeft(
  pile: readonly TodoTask[],
  putBack: readonly TodoTask[],
  cleared: ReadonlySet<number>
): TodoTask[] {
  const listed = new Set(pile.map((t) => t.id));
  return [...pile, ...putBack.filter((t) => !listed.has(t.id))].filter((t) => !cleared.has(t.id));
}
