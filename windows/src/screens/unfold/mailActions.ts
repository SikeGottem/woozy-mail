// What can be done to an email from its line, its actions column, its menus and its keys, in one shape shared by all of them.
import { useMemo, useRef } from 'react';
import type { InboxRow } from '../../types/models';
import type { MenuAnchor } from './UnfoldMenu';

/** The answer whose line was picked. Null words are your own reply. A new tick is a new pick. */
export interface AnswerPick {
  readonly answer: string | null;
  readonly tick: number;
  /** The draft opened with this pick, so it is written even over a kept one. */
  readonly fresh?: boolean;
}

export interface LetGo {
  readonly kind: 'owed' | 'silent';
  readonly title: string;
  readonly help: string;
  readonly run: () => void;
}

export interface MailActions {
  readonly open: (key: string) => void;
  /** Closes the open email, keeping any reply on it. */
  readonly close: () => void;
  /** Close, or with a reply or task open only that. */
  readonly back: () => void;
  readonly next: () => void;
  readonly archive: (row: InboxRow) => void;
  /** False when there is nothing here to archive or snooze: mail found only in Sent, or past the inbox's newest. */
  readonly inReach: (row: InboxRow) => boolean;
  /** Under "Anything left?": takes the email off that list, by the words for its kind. Null anywhere else. */
  readonly letGo: (row: InboxRow) => LetGo | null;
  /** Opens the email and starts your own reply to it. */
  readonly reply: (key: string) => void;
  readonly ownReply: () => void;
  readonly pickAnswer: (answer: string) => void;
  readonly forward: (row: InboxRow) => void;
  readonly task: (key: string) => void;
  readonly handled: (key: string) => void;
  readonly wake: (key: string) => void;
  readonly doneWaiting: (key: string) => void;
  readonly snooze: (key: string) => void;
  readonly remind: (key: string) => void;
  readonly labels: (key: string) => void;
  readonly more: () => void;
  readonly lineMenu: (row: InboxRow, waiting: boolean, at: MenuAnchor) => void;
}

/** `act` as one object that never changes but always does the newest thing, so a line is drawn again only when it looks different. */
export function useSteadyActions(act: MailActions): MailActions {
  const latest = useRef(act);
  // Set while drawing, as a line asks what it may offer then.
  latest.current = act;
  return useMemo(() => {
    const steady = {} as Record<string, unknown>;
    for (const name of Object.keys(latest.current) as (keyof MailActions)[]) {
      steady[name] = (...given: never[]): unknown => (latest.current[name] as (...args: never[]) => unknown)(...given);
    }
    return steady as unknown as MailActions;
  }, []);
}
