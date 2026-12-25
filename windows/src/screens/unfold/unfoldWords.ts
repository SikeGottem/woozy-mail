// The words and order Unfold's mail list uses: which group a line belongs to, its one fact and due day, the answers offered, and when a day is free.
import type {
  CalendarEvent,
  FollowUp,
  InboxRow,
  MailFilter,
  ScheduledSend,
  TaskLink,
} from '../../types/models';
import { firstDayOfWeek } from '../../utils/calendarLayout';
import {
  addLocalDays,
  diffCivilDays,
  formatIsoDate,
  parseIsoDate,
  startOfLocalDay,
} from '../../utils/dateParser';
import {
  formatDayMonth,
  formatDeadlineInfo,
  formatRowTime,
  shortSnoozeTime,
  formatTimeOfDay,
  getFreshBrief,
  getLastIncomingMessage,
  getRowImportance,
  isPromoAutoFoldedRow,
  rowSenderDisplay,
} from '../mail/mailHelpers';

export type LineKind = 'owed' | 'noReply' | 'need' | 'unread' | 'fyi' | 'bulk';

export interface UnfoldGroups {
  /** "Anything left?" only: people waiting on him, then people who haven't answered him. */
  readonly owed: InboxRow[];
  readonly silent: InboxRow[];
  readonly noReply: InboxRow[];
  readonly need: InboxRow[];
  readonly unread: InboxRow[];
  readonly fyi: InboxRow[];
  readonly bulk: InboxRow[];
}

const LONG_WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'] as const;

/** The reminder that has come back for a thread, if one has. */
export function dueFollowUp(row: InboxRow, followUps: Readonly<Record<string, FollowUp>>, now: Date): FollowUp | null {
  const followUp = row.followUp ?? followUps[row.id] ?? null;
  return followUp && Date.parse(followUp.due) <= now.getTime() ? followUp : null;
}

/** "No reply in 6 days". */
export function followUpWords(followUp: FollowUp, now: Date): string {
  const days = Math.floor(Math.max(0, now.getTime() - Date.parse(followUp.since)) / 86_400_000);
  if (!(days >= 1)) return 'No reply yet';
  if (days === 1) return 'No reply in a day';
  return days <= 13 ? `No reply in ${days} days` : `No reply in ${Math.floor(days / 7)} weeks`;
}

/** The inbox in the order it is drawn: reminders come back, asks, what is not read yet, just for reading, then the fold. */
export function groupUnfoldRows(
  rows: readonly InboxRow[],
  options: {
    readonly followUps: Readonly<Record<string, FollowUp>>;
    readonly now: Date;
    readonly smartAutoSort: boolean;
    readonly promoAutoFold: boolean;
  }
): UnfoldGroups {
  const out: UnfoldGroups = { owed: [], silent: [], noReply: [], need: [], unread: [], fyi: [], bulk: [] };
  for (const row of rows) {
    if (dueFollowUp(row, options.followUps, options.now)) {
      out.noReply.push(row);
      continue;
    }
    const kept = row.thread.isStarred || row.senderRule === 'show';
    if ((row.thread.isBulk && !kept) || (options.smartAutoSort && isPromoAutoFoldedRow(row, options.promoAutoFold))) {
      out.bulk.push(row);
      continue;
    }
    const brief = getFreshBrief(row);
    if (!brief) out.unread.push(row);
    else if (brief.kind === 'needsYou' && !row.isHandled) out.need.push(row);
    else out.fyi.push(row);
  }
  if (!options.smartAutoSort || out.need.length < 2) return out;
  return {
    ...out,
    need: [
      ...out.need.filter((r) => getRowImportance(r) === 'high'),
      ...out.need.filter((r) => getRowImportance(r) !== 'high'),
    ],
  };
}

const GROUPS = ['noReply', 'owed', 'silent', 'need', 'unread', 'fyi', 'bulk'] as const;

/**
 * `now` with the row `key` where it was in `before`: in the same group, after the same line. A reply, or being read, must not take
 * an email from under the person reading it. It never stays among the folded ones it has left, as "Archive all" acts on those.
 */
export function holdOpenRow(now: UnfoldGroups, key: string, before: UnfoldGroups): UnfoldGroups {
  const home = (groups: UnfoldGroups): (typeof GROUPS)[number] | undefined => GROUPS.find((g) => groups[g].some((r) => r.id === key));
  const was = home(before);
  const is = home(now);
  if (!was || !is || (was === 'bulk' && is !== 'bulk')) return now;
  const row = now[is].find((r) => r.id === key)!;
  const out = { ...now, [is]: now[is].filter((r) => r.id !== key) };
  const old = before[was].map((r) => r.id);
  const at = old.indexOf(key);
  const places = new Map(out[was].map((r, index) => [r.id, index]));
  const above = old.slice(0, at).reverse().find((id) => places.has(id));
  const below = old.slice(at + 1).find((id) => places.has(id));
  const index = above !== undefined ? places.get(above)! + 1 : below !== undefined ? places.get(below)! : 0;
  return { ...out, [was]: [...out[was].slice(0, index), row, ...out[was].slice(index)] };
}

// MARK: The line

export interface LineState {
  readonly kind: LineKind;
  readonly open: boolean;
  readonly followUp: FollowUp | null;
  readonly scheduled: ScheduledSend | null;
  readonly hasDraft: boolean;
  readonly hasPredraft: boolean;
  readonly labels: readonly string[];
  readonly filter: MailFilter;
  readonly now: Date;
  readonly is24: boolean;
}

export function isBig(kind: LineKind): boolean {
  return kind === 'need' || kind === 'owed' || kind === 'noReply';
}

/** The headline: what is asked, or the subject. */
export function lineHeadline(row: InboxRow, kind: LineKind): string {
  const words = kind === 'noReply' ? row.thread.subject : getFreshBrief(row)?.ask || row.thread.subject;
  return words.trim() || 'No subject';
}

export interface DueWords {
  readonly words: string;
  readonly tone: 'plain' | 'soon' | 'late';
  readonly spoken: string;
}

/** The due day, only from a deadline the email states in its own words. */
export function dueWords(row: InboxRow, state: Pick<LineState, 'kind' | 'now' | 'is24'>): DueWords | null {
  if ((state.kind !== 'need' && state.kind !== 'owed') || row.thread.isReplied) return null;
  const deadline = getFreshBrief(row)?.deadline;
  if (!deadline) return null;
  const info = formatDeadlineInfo(deadline, state.now, state.is24);
  const day = parseIsoDate(deadline.date);
  if (!info || !day) return null;
  const days = diffCivilDays(formatIsoDate(state.now), deadline.date) ?? 0;
  if (days < 0) return { words: `Was due ${formatDayMonth(day, state.now)}`, tone: 'late', spoken: info.spoken };
  if (days === 0) return { words: 'Due today', tone: info.tone, spoken: info.spoken };
  return {
    words: `Due ${days < 7 ? LONG_WEEKDAYS[day.getDay()] : formatDayMonth(day, state.now)}`,
    tone: 'soon',
    spoken: info.spoken,
  };
}

function taskWord(link: TaskLink): string {
  return link.done ? 'Task done' : 'Task added';
}

/** A coming time in the room a line's end has: "5 pm", "Sat 9 am", then only the date from a week on. */
function lineTime(iso: string, now: Date, is24: boolean): string {
  const at = new Date(iso);
  if (!Number.isFinite(at.getTime())) return '';
  const days = diffCivilDays(formatIsoDate(now), formatIsoDate(at));
  return days !== null && days < 7 ? shortSnoozeTime(at, now, is24) : formatDayMonth(at, now);
}

/** What else could be said, most useful first. The line shows the first; the tooltip has the rest. */
export function lineFacts(row: InboxRow, state: LineState): string[] {
  const out: string[] = [];
  if (row.snooze) {
    const awake = Date.parse(row.snooze.until) <= state.now.getTime();
    out.push(awake ? 'Snooze over' : `Until ${lineTime(row.snooze.until, state.now, state.is24)}`);
  }
  if (state.scheduled) out.push(`Sends ${lineTime(state.scheduled.sendAt, state.now, state.is24)}`);
  if (state.hasDraft) out.push('Your draft');
  if (!isBig(state.kind) && !state.open) out.push(formatRowTime(row.thread.lastDate, state.now, state.is24));
  if (row.thread.isReplied && state.kind !== 'noReply') out.push('Replied');
  if (row.link) out.push(taskWord(row.link));
  const files = row.thread.messages.reduce((sum, m) => sum + m.attachments.length, 0);
  if (files > 0) out.push(files === 1 ? '1 file' : `${files} files`);
  if (row.thread.messages.length > 1) out.push(`${row.thread.messages.length} messages`);
  if (state.hasPredraft) out.push('Reply drafted');
  return out;
}

/** What a screen reader says for a closed line. */
export function lineSpoken(row: InboxRow, state: LineState): string {
  const headline = lineHeadline(row, state.kind);
  const due = dueWords(row, state);
  return [
    row.thread.isUnread ? 'Unread' : null,
    row.thread.isStarred ? 'Starred' : null,
    rowSenderDisplay(row, state.filter),
    headline,
    state.kind === 'noReply' && state.followUp ? followUpWords(state.followUp, state.now) : null,
    state.kind === 'owed' ? 'Waiting on you' : null,
    state.kind === 'unread' && !row.thread.isReplied ? 'Not sorted yet' : null,
    due?.spoken ?? null,
    headline !== row.thread.subject ? `Subject: ${row.thread.subject}` : null,
    ...lineFacts(row, state),
    state.labels.length > 0 ? `Labels: ${state.labels.join(', ')}` : null,
    row.account.label,
    isBig(state.kind) ? formatRowTime(row.thread.lastDate, state.now, state.is24) : null,
  ]
    .filter(Boolean)
    .join(', ');
}

export function lineTooltip(row: InboxRow, state: LineState): string {
  return [
    lineHeadline(row, state.kind),
    dueWords(row, state)?.words,
    ...lineFacts(row, state),
    state.labels.length > 0 ? `Labels: ${state.labels.join(', ')}` : null,
    row.account.label,
  ]
    .filter(Boolean)
    .join('. ');
}

// MARK: Answers

const JOINED_MARKERS = ['noreply', 'donotreply', 'mailerdaemon'];
const PIECE_MARKERS = new Set(['notification', 'notifications', 'bounce', 'bounces']);

/** Addresses nobody reads: no-reply@, do-not-reply@, notifications@, mailer-daemon@, bounce@. */
export function isNoReplyAddress(email: string): boolean {
  const pieces = (email.split('@')[0] ?? email).toLowerCase().split(/[.\-_+]/).filter(Boolean);
  const joined = pieces.join('');
  return JOINED_MARKERS.some((m) => joined.includes(m)) || pieces.some((p) => PIECE_MARKERS.has(p));
}

/** False when a reply would reach nobody: receipts and newsletters, mail a machine sent, or a no-reply sender. */
export function takesReply(row: InboxRow): boolean {
  const incoming = getLastIncomingMessage(row);
  if (!incoming) return true;
  if (row.thread.isBulk || incoming.isAutomated) return false;
  if (isNoReplyAddress(incoming.from.email)) return incoming.replyTo.some((a) => !isNoReplyAddress(a.email));
  return true;
}

/** The answers offered under an open email, at most three. */
export function offeredAnswers(row: InboxRow, scheduled: boolean): readonly string[] {
  if (scheduled || !takesReply(row) || row.thread.isReplied || row.isHandled) return [];
  return (getFreshBrief(row)?.directions ?? []).slice(0, 3);
}

// MARK: Free time

const OPENS = 8;
const CLOSES = 18;
const LEAST = 30 * 60_000;
const QUARTER = 15 * 60_000;

interface Gap {
  readonly from: Date;
  readonly to: Date;
}

function at(day: Date, hour: number): Date {
  const out = startOfLocalDay(day);
  out.setHours(hour, 0, 0, 0);
  return out;
}

/** The day's gaps between 8 am and 6 pm, half an hour or longer. Today's start from now, at the next quarter hour. */
export function freeGaps(day: Date, events: readonly CalendarEvent[], now: Date): Gap[] {
  let from = at(day, OPENS).getTime();
  const to = at(day, CLOSES).getTime();
  if (formatIsoDate(day) === formatIsoDate(now)) from = Math.max(from, Math.ceil(now.getTime() / QUARTER) * QUARTER);
  if (from >= to) return [];
  const busy = events
    .filter((e) => !e.isAllDay && !e.isFree && e.myResponse !== 'declined')
    .map((e) => ({ start: Date.parse(e.start), end: Date.parse(e.end) }))
    .filter((e) => e.end > from && e.start < to)
    .sort((a, b) => a.start - b.start);
  const gaps: Gap[] = [];
  let cursor = from;
  for (const event of busy) {
    if (event.start - cursor >= LEAST) gaps.push({ from: new Date(cursor), to: new Date(event.start) });
    cursor = Math.max(cursor, event.end);
  }
  if (to - cursor >= LEAST) gaps.push({ from: new Date(cursor), to: new Date(to) });
  return gaps;
}

/** "Friday is clear", "Friday is clear from 8 am to 4 pm", "Friday is full": the longest gap, when there are several. */
export function freeDayWords(day: Date, events: readonly CalendarEvent[], now: Date, is24 = false): string | null {
  const away = diffCivilDays(formatIsoDate(now), formatIsoDate(day)) ?? 0;
  const name =
    away === 0 ? 'Today' : away < 7 ? LONG_WEEKDAYS[day.getDay()] : `${LONG_WEEKDAYS[day.getDay()].slice(0, 3)} ${formatDayMonth(day, now)}`;
  const gaps = freeGaps(day, events, now);
  if (gaps.length === 0) return away === 0 ? null : `${name} is full`;
  const longest = gaps.reduce((a, b) => (b.to.getTime() - b.from.getTime() > a.to.getTime() - a.from.getTime() ? b : a));
  if (gaps.length === 1 && longest.to.getHours() === CLOSES) {
    return longest.from.getHours() === OPENS && longest.from.getMinutes() === 0
      ? `${name} is clear`
      : `${name} is clear after ${formatTimeOfDay(longest.from, is24)}`;
  }
  return `${name} is clear from ${formatTimeOfDay(longest.from, is24)} to ${formatTimeOfDay(longest.to, is24)}`;
}

/** The calendar's headline for today: "Free from 3 to 4, then after 5:30", "Free until 4", "Free all day". */
export function freeTodayWords(events: readonly CalendarEvent[], now: Date, is24 = false): string {
  // The headline is about the working day, so the hour needs no am or pm.
  const bare = (date: Date): string => formatTimeOfDay(date, is24).replace(/ [ap]m$/, '');
  if (now.getHours() >= CLOSES) return 'The day is done';
  const gaps = freeGaps(now, events, now);
  const first = gaps[0];
  if (!first) return `Busy until ${bare(at(now, CLOSES))}`;
  const toEnd = (gap: Gap): boolean => gap.to.getHours() === CLOSES && gap.to.getMinutes() === 0;
  const freeNow = first.from.getTime() - now.getTime() <= QUARTER;
  if (toEnd(first)) {
    if (!freeNow) return `Free after ${bare(first.from)}`;
    return now.getHours() < OPENS + 1 ? 'Free all day' : 'Free from now on';
  }
  const lead = freeNow ? `Free until ${bare(first.to)}` : `Free from ${bare(first.from)} to ${bare(first.to)}`;
  const next = gaps[1];
  if (!next) return lead;
  return toEnd(next) ? `${lead}, then after ${bare(next.from)}` : `${lead}, then ${bare(next.from)} to ${bare(next.to)}`;
}

/** The day an open email asks about and when it is free, or null when it names none, it has passed or it is not loaded. */
export function freeLineFor(
  row: InboxRow,
  events: readonly CalendarEvent[],
  now: Date,
  is24: boolean
): { readonly words: string; readonly day: Date } | null {
  const brief = getFreshBrief(row);
  const text = brief?.event?.date ?? brief?.deadline?.date;
  const day = text ? parseIsoDate(text) : null;
  if (!day || day < startOfLocalDay(now)) return null;
  // Events are fetched to the end of next week: an empty day further out may only be one not fetched yet.
  if (day >= addLocalDays(firstDayOfWeek(now, 'monday'), 14)) return null;
  const words = freeDayWords(day, events, now, is24);
  return words ? { words, day } : null;
}
