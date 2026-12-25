// "Anything left?" words and narrowing (Core LookingForLooseEnds + AnythingLeft.swift): how much is open, what was checked and what wasn't.
import type { InboxRow, LooseEndsResponse, MailAccount, UnsentDraft } from '../../types/models';

/** One thing started and never sent: here in the app, or in the mailbox itself. */
export type LeftDraft =
  | { readonly kind: 'newEmail'; readonly id: string; readonly name: string; readonly subject: string }
  | { readonly kind: 'reply'; readonly id: string; readonly name: string; readonly subject: string; readonly row: InboxRow }
  | {
      readonly kind: 'mailbox';
      readonly id: string;
      readonly name: string;
      readonly subject: string;
      readonly draft: UnsentDraft;
      readonly account: MailAccount | null;
    };

export interface LeftHead {
  readonly title: string;
  readonly detail?: string;
  /** The first look is still out. A later one shows its dot beside the tab instead. */
  readonly busy: boolean;
  readonly tryAgain: boolean;
}

/** "Personal, Uni and Careers". */
export function listNames(names: readonly string[]): string {
  if (names.length < 2) return names[0] ?? '';
  return `${names.slice(0, -1).join(', ')} and ${names[names.length - 1]}`;
}

/** "2 waiting on you, 1 hasn't replied, 1 unsent draft." "Nothing left." only when every mailbox was read whole. */
export function leftSummary(owed: number, silent: number, drafts: number, whole: boolean): string {
  const parts: string[] = [];
  if (owed > 0) parts.push(`${owed} waiting on you`);
  if (silent > 0) parts.push(silent === 1 ? "1 hasn't replied" : `${silent} haven't replied`);
  if (drafts > 0) parts.push(drafts === 1 ? '1 unsent draft' : `${drafts} unsent drafts`);
  if (parts.length === 0) return whole ? 'Nothing left.' : 'Nothing left in what could be checked.';
  return `${parts.join(', ')}.`;
}

/** What a look could not see, one line each. Empty when it saw everything it set out to. */
export function leftGaps(check: LooseEndsResponse, accounts: readonly MailAccount[]): string[] {
  const names = (ids: readonly string[]): string => {
    const known = accounts.filter((a) => ids.includes(a.id)).map((a) => a.label);
    return listNames(known.length > 0 ? known : [...ids].sort());
  };
  const lines: string[] = [];
  const problems = Object.keys(check.problems);
  if (problems.length > 0) {
    lines.push(`Couldn't check all of ${names(problems)}, so this may be missing some.`);
  }
  if (check.cutShort.length > 0) {
    lines.push(`Only the newest ${check.limit} emails were checked in ${names(check.cutShort)}.`);
  }
  if (check.draftsUnread.length > 0) {
    lines.push(`Drafts saved in ${names(check.draftsUnread)} aren't checked.`);
  }
  return lines;
}

/** The lines over the list. They never say "Nothing left." before every mailbox has answered. */
export function buildLeftHead(params: {
  readonly check: LooseEndsResponse | null;
  /** Why the last look never came back, when it didn't. */
  readonly failure: string | null;
  readonly looking: boolean;
  readonly accounts: readonly MailAccount[];
  readonly accountFilter: string | null;
  readonly owed: number;
  readonly silent: number;
  readonly drafts: number;
}): LeftHead {
  const { check, failure, looking, accounts, accountFilter } = params;
  const shown = accounts.filter((a) => !accountFilter || a.id === accountFilter);
  if (!check?.lookedAt) {
    if (failure !== null) {
      return { title: "Couldn't check your mail.", detail: failure, busy: false, tryAgain: !looking };
    }
    return {
      title: shown.length === 0 ? 'Checking your mail' : `Checking ${listNames(shown.map((a) => a.label))}`,
      busy: true,
      tryAgain: false,
    };
  }
  const mine = (id: string): boolean => !accountFilter || id === accountFilter;
  const narrowed: LooseEndsResponse = {
    ...check,
    checked: check.checked.filter(mine),
    problems: Object.fromEntries(Object.entries(check.problems).filter(([id]) => mine(id))),
    cutShort: check.cutShort.filter(mine),
    draftsUnread: check.draftsUnread.filter(mine),
  };
  const whys = Object.values(narrowed.problems).sort();
  if (narrowed.checked.length === 0) {
    return {
      title: "Couldn't check your mail.",
      detail: whys[0] ?? failure ?? undefined,
      busy: false,
      tryAgain: !looking,
    };
  }
  const gaps = leftGaps(narrowed, accounts);
  if (failure !== null) gaps.push(`The last check didn't finish: ${failure}`);
  const checkedNames = accounts.filter((a) => narrowed.checked.includes(a.id)).map((a) => a.label);
  return {
    title: leftSummary(params.owed, params.silent, params.drafts, gaps.length === 0),
    detail: [`Checked ${listNames(checkedNames)}, the last ${check.days} days.`, ...gaps].join(' '),
    busy: false,
    tryAgain: (whys.length > 0 || failure !== null) && !looking,
  };
}
