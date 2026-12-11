// Natural-language quick-add date, time, duration, and recurrence parser ported from DueDates.swift, Recurrence.swift, and QuickAdd.swift, plus AttachmentCheck.
import type { CalendarRepeatRule } from '../types/models';

// MARK: - Attachment Mention Check (WoozyMailCore/MailTools.swift)

const ATTACHMENT_WORDS_RE =
  /\b(attached|attachments?|enclosed|i['’]ve attached|see the file)\b/i;

/** True when user-authored lines (ignoring quoted `>` lines and forwarded blocks) mention an attachment. */
export function mentionsAttachment(body: string): boolean {
  const lines = body.split(/\r?\n/);
  for (const raw of lines) {
    const line = raw.trim();
    if (
      line.startsWith('---------- Forwarded message ---------') ||
      line.startsWith('-----Original Message-----')
    ) {
      return false;
    }
    if (line.startsWith('>')) continue;
    if (ATTACHMENT_WORDS_RE.test(line)) return true;
  }
  return false;
}

// MARK: - Civil Date Helpers

export interface CivilDateParts {
  year: number;
  month: number; // 1..12
  day: number; // 1..31
}

const WEEKDAY_MAP: Record<string, number> = {
  sunday: 1,
  sun: 1,
  monday: 2,
  mon: 2,
  tuesday: 3,
  tue: 3,
  tues: 3,
  wednesday: 4,
  wed: 4,
  weds: 4,
  thursday: 5,
  thu: 5,
  thur: 5,
  thurs: 5,
  friday: 6,
  fri: 6,
  saturday: 7,
  sat: 7,
};

const MONTH_MAP: Record<string, number> = {
  january: 1,
  jan: 1,
  february: 2,
  feb: 2,
  march: 3,
  mar: 3,
  april: 4,
  apr: 4,
  may: 5,
  june: 6,
  jun: 6,
  july: 7,
  jul: 7,
  august: 8,
  aug: 8,
  september: 9,
  sep: 9,
  sept: 9,
  october: 10,
  oct: 10,
  november: 11,
  nov: 11,
  december: 12,
  dec: 12,
};

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const WEEKDAY_FULL = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const;
const DAY_CODES = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'] as const;
const MONDAY_FIRST = [2, 3, 4, 5, 6, 7, 1] as const;
const MONTH_SHORT = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
] as const;

const TOMORROW_WORDS = new Set([
  'tomorrow',
  'tmrw',
  'tmr',
  'tmoz',
  'tomoz',
  '2moro',
  '2morrow',
]);
const TONIGHT_WORDS = new Set(['tonight', 'tonite']);
const LEAD_INS = new Set(['for', 'by', 'on', 'due', 'before']);
const TASK_BINDERS = new Set([
  'from',
  'since',
  'after',
  'until',
  'till',
  'last',
  'every',
  'each',
  'about',
  're',
  'of',
  'at',
  'to',
  'with',
  'the',
  'a',
  'an',
  'page',
  'step',
  'part',
  'chapter',
  'version',
  'room',
  'week',
  'black',
  'good',
  'cyber',
  'easter',
  'ash',
  'palm',
  'holy',
  'super',
]);
const EVERYDAY_SHORT_FORMS = new Set(['sun', 'sat', 'wed', 'mar', 'may']);
const EVERYDAY_LEAD_WORDS = new Set([
  'some',
  'more',
  'no',
  'my',
  'your',
  'our',
  'their',
  'his',
  'her',
  'its',
  'i',
  'he',
  'she',
  'they',
  'we',
  'was',
  'were',
  'had',
  'got',
]);

const NUMBER_WORDS: Record<string, number> = {
  two: 2,
  three: 3,
  four: 4,
  five: 5,
  six: 6,
  seven: 7,
  eight: 8,
  nine: 9,
  ten: 10,
  eleven: 11,
  twelve: 12,
  second: 2,
  third: 3,
  fourth: 4,
  fifth: 5,
  sixth: 6,
};

export function pad2(n: number): string {
  return n < 10 ? `0${n}` : String(n);
}

export function formatIsoDate(date: Date): string {
  return `${date.getFullYear()}-${pad2(date.getMonth() + 1)}-${pad2(date.getDate())}`;
}

export function parseIsoDate(iso: string): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(iso.trim());
  if (!m) return null;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  const d = new Date(year, month - 1, day, 0, 0, 0, 0);
  if (d.getFullYear() !== year || d.getMonth() !== month - 1 || d.getDate() !== day) {
    return null;
  }
  return d;
}

export function startOfLocalDay(date: Date): Date {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate(), 0, 0, 0, 0);
}

export function addLocalDays(date: Date, days: number): Date {
  return new Date(
    date.getFullYear(),
    date.getMonth(),
    date.getDate() + days,
    date.getHours(),
    date.getMinutes(),
    date.getSeconds(),
    date.getMilliseconds()
  );
}

/** Calendar weekday matching Swift Foundation (1 = Sunday .. 7 = Saturday). */
export function swiftWeekday(date: Date): number {
  return date.getDay() + 1;
}

export function daysInMonth(year: number, month: number): number {
  return new Date(year, month, 0).getDate();
}

export function diffCivilDays(fromIso: string, toIso: string): number | null {
  const a = parseIsoDate(fromIso);
  const b = parseIsoDate(toIso);
  if (!a || !b) return null;
  const utcA = Date.UTC(a.getFullYear(), a.getMonth(), a.getDate());
  const utcB = Date.UTC(b.getFullYear(), b.getMonth(), b.getDate());
  return Math.round((utcB - utcA) / 86_400_000);
}

function ordinal(n: number): string {
  const mod100 = n % 100;
  if (mod100 >= 11 && mod100 <= 13) return `${n}th`;
  switch (n % 10) {
    case 1:
      return `${n}st`;
    case 2:
      return `${n}nd`;
    case 3:
      return `${n}rd`;
    default:
      return `${n}th`;
  }
}

function joinedList(items: string[]): string {
  if (items.length <= 1) return items[0] ?? '';
  if (items.length === 2) return `${items[0]} and ${items[1]}`;
  return `${items.slice(0, -1).join(', ')} and ${items[items.length - 1]}`;
}

export function formatClock24ToLabel(hhmm: string, is24Hour = false): string {
  const m = /^(\d{2}):(\d{2})$/.exec(hhmm);
  if (!m) return hhmm;
  const h = Number(m[1]);
  const min = Number(m[2]);
  if (is24Hour) return `${pad2(h)}:${pad2(min)}`;
  const h12 = h % 12 === 0 ? 12 : h % 12;
  const mer = h < 12 ? 'am' : 'pm';
  return min === 0 ? `${h12} ${mer}` : `${h12}:${pad2(min)} ${mer}`;
}

// MARK: - Task Recurrence Rule (Recurrence.swift)

export type TaskRepeatSpec =
  | { kind: 'days'; count: number }
  | { kind: 'weekdays' }
  | { kind: 'weeks'; count: number; days: number[] }
  | { kind: 'months'; count: number; day: number | null }
  | { kind: 'yearly'; month: number; day: number };

export function repeatSpecToStored(spec: TaskRepeatSpec): string {
  switch (spec.kind) {
    case 'days':
      return spec.count === 1 ? 'daily' : `every_${spec.count}_days`;
    case 'weekdays':
      return 'weekdays';
    case 'weeks': {
      const set = new Set(spec.days);
      const codes = MONDAY_FIRST.filter((d) => set.has(d))
        .map((d) => DAY_CODES[d - 1])
        .join('_');
      return spec.count === 1 ? `weekly_${codes}` : `every_${spec.count}_weeks_${codes}`;
    }
    case 'months': {
      const text = spec.day === null ? 'last' : String(spec.day);
      return spec.count === 1 ? `monthly_${text}` : `every_${spec.count}_months_${text}`;
    }
    case 'yearly':
      return `yearly_${pad2(spec.month)}_${pad2(spec.day)}`;
  }
}

export function repeatSpecToWords(spec: TaskRepeatSpec): string {
  switch (spec.kind) {
    case 'days':
      if (spec.count === 1) return 'every day';
      if (spec.count === 2) return 'every other day';
      return `every ${spec.count} days`;
    case 'weekdays':
      return 'every weekday';
    case 'weeks': {
      const set = new Set(spec.days);
      const ordered = MONDAY_FIRST.filter((d) => set.has(d));
      if (spec.count === 1 && ordered.length === 7) return 'every day';
      if (
        spec.count === 1 &&
        ordered.length === 5 &&
        [2, 3, 4, 5, 6].every((d) => set.has(d))
      ) {
        return 'every weekday';
      }
      if (ordered.length === 1) {
        const idx = ordered[0] - 1;
        if (spec.count === 1) return `every ${WEEKDAY_FULL[idx]}`;
        if (spec.count === 2) return `every other ${WEEKDAY_FULL[idx]}`;
        return `every ${spec.count} weeks on ${WEEKDAY_SHORT[idx]}`;
      }
      const list = joinedList(ordered.map((d) => WEEKDAY_SHORT[d - 1]));
      return spec.count === 1 ? `every ${list}` : `every ${spec.count} weeks on ${list}`;
    }
    case 'months': {
      const when = spec.day === null ? 'the last day' : `the ${ordinal(spec.day)}`;
      return spec.count === 1
        ? `monthly on ${when}`
        : `every ${spec.count} months on ${when}`;
    }
    case 'yearly':
      return `every year on ${spec.day} ${MONTH_SHORT[spec.month - 1]}`;
  }
}

function repeatMatchesDate(spec: TaskRepeatSpec, date: Date): boolean {
  const wd = swiftWeekday(date);
  switch (spec.kind) {
    case 'days':
      return true;
    case 'weekdays':
      return wd >= 2 && wd <= 6;
    case 'weeks':
      return spec.days.includes(wd);
    case 'months': {
      const maxD = daysInMonth(date.getFullYear(), date.getMonth() + 1);
      const target = Math.min(spec.day ?? 31, maxD);
      return date.getDate() === target;
    }
    case 'yearly': {
      const maxD = daysInMonth(date.getFullYear(), spec.month);
      return date.getMonth() + 1 === spec.month && date.getDate() === Math.min(spec.day, maxD);
    }
  }
}

export function firstOccurrenceOnOrAfter(spec: TaskRepeatSpec, startIso: string): string | null {
  const start = parseIsoDate(startIso);
  if (!start) return null;
  for (let step = 0; step <= 400; step += 1) {
    const candidate = addLocalDays(start, step);
    if (repeatMatchesDate(spec, candidate)) return formatIsoDate(candidate);
  }
  return null;
}

export function formatDueLabel(
  dueDate: string | null,
  dueTime: string | null,
  now: Date = new Date(),
  is24Hour = false
): string | null {
  if (!dueDate) return null;
  const day = parseIsoDate(dueDate);
  if (!day) return null;
  const todayIso = formatIsoDate(now);
  const days = diffCivilDays(todayIso, dueDate);
  if (days === null) return null;

  const clockPart = dueTime ? `, ${formatClock24ToLabel(dueTime, is24Hour)}` : '';
  const sameYear = day.getFullYear() === now.getFullYear();
  const named = `${WEEKDAY_SHORT[day.getDay()]} ${day.getDate()} ${MONTH_SHORT[day.getMonth()]}${
    sameYear ? '' : ` ${day.getFullYear()}`
  }`;

  if (days < 0) return `Was due ${named}${clockPart}`;
  if (days === 0) {
    if (dueTime) {
      const [hh, mm] = dueTime.split(':').map(Number);
      const moment = new Date(
        day.getFullYear(),
        day.getMonth(),
        day.getDate(),
        hh,
        mm,
        0,
        0
      );
      if (now.getTime() > moment.getTime()) {
        return `Was due ${formatClock24ToLabel(dueTime, is24Hour)}`;
      }
    }
    return `Due today${clockPart}`;
  }
  if (days === 1) return `Due tomorrow${clockPart}`;
  return `Due ${named}${clockPart}`;
}

// MARK: - Live Preview Chips

export interface QuickAddChip {
  kind: 'date' | 'time' | 'repeat' | 'duration' | 'allDay';
  label: string;
}

export function formatDurationMinutes(minutes: number): string {
  if (minutes < 60) return `${minutes}m`;
  const h = Math.floor(minutes / 60);
  const m = minutes % 60;
  return m === 0 ? `${h}h` : `${h}h ${m}m`;
}

// MARK: - Task Quick-Add Parser (DueDates.swift + duration extraction)

export interface ParsedTaskQuickAdd {
  title: string;
  dueDate: string | null;
  dueTime: string | null;
  recurring: string | null;
  repeatWords: string | null;
  dueLabel: string | null;
  estimatedMinutes: number | null;
  chips: QuickAddChip[];
}

function cleanTaskToken(token: string): string {
  return token
    .toLowerCase()
    .replace(/^[,.;:!()]+|[,.;:!()]+$/g, '');
}

function cleanTitleEdges(text: string): string {
  return text
    .trim()
    .replace(/^[\s,;:–—-]+|[\s,;:–—-]+$/g, '')
    .trim();
}

function parseMeridiemClock(word: string): string | null {
  if (!word.endsWith('am') && !word.endsWith('pm')) return null;
  const isPm = word.endsWith('pm');
  const core = word.slice(0, -2);
  const parts = core.split(/[:.]/);
  if (parts.length !== 1 && parts.length !== 2) return null;
  if (!parts.every((p) => /^\d+$/.test(p))) return null;
  const hour = Number(parts[0]);
  if (hour < 1 || hour > 12) return null;
  let minute = 0;
  if (parts.length === 2) {
    if (parts[1].length !== 2) return null;
    minute = Number(parts[1]);
    if (minute < 0 || minute > 59) return null;
  }
  const h24 = (hour % 12) + (isPm ? 12 : 0);
  return `${pad2(h24)}:${pad2(minute)}`;
}

function parse24hClock(word: string): string | null {
  const parts = word.split(':');
  if (parts.length !== 2) return null;
  if (!/^\d{1,2}$/.test(parts[0]) || !/^\d{2}$/.test(parts[1])) return null;
  const hour = Number(parts[0]);
  const minute = Number(parts[1]);
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  if (hour < 13 && !parts[0].startsWith('0')) return null;
  return `${pad2(hour)}:${pad2(minute)}`;
}

function parseTaskDurationToken(
  words: string[],
  index: number
): { minutes: number; end: number } | null {
  const first = words[index];
  if (!first) return null;
  // Compact duration like "2h", "1.5h", "1h30", "1h30m", "45m", "90min"
  const compact = /^(\d+(?:\.\d+)?)(h|hr|hrs|hour|hours|m|min|mins)(\d{1,2})?m?$/i.exec(first);
  if (compact) {
    const val = Number(compact[1]);
    const isHour = compact[2].toLowerCase().startsWith('h');
    const extra = compact[3] ? Number(compact[3]) : 0;
    if (compact[3] && !isHour) return null;
    const mins = Math.round(val * (isHour ? 60 : 1) + extra);
    if (mins >= 5 && mins <= 24 * 60) {
      return { minutes: mins, end: index + 1 };
    }
  }
  // Two-word duration after "for": "for 2 hours", "for 30 mins"
  if (first === 'for' && index + 2 < words.length) {
    const n = Number(words[index + 1]);
    const unit = words[index + 2];
    if (Number.isFinite(n) && n > 0) {
      if (['h', 'hr', 'hrs', 'hour', 'hours'].includes(unit)) {
        const mins = Math.round(n * 60);
        if (mins >= 5 && mins <= 24 * 60) return { minutes: mins, end: index + 3 };
      }
      if (['m', 'min', 'mins', 'minute', 'minutes'].includes(unit)) {
        const mins = Math.round(n);
        if (mins >= 5 && mins <= 24 * 60) return { minutes: mins, end: index + 3 };
      }
    }
  }
  return null;
}

class TaskDuePhraseParser {
  readonly tokens: string[];
  readonly words: string[];
  readonly now: Date;

  constructor(tokens: string[], now: Date) {
    this.tokens = tokens;
    this.words = tokens.map(cleanTaskToken);
    this.now = now;
  }

  private isoOffset(days: number): string {
    return formatIsoDate(addLocalDays(startOfLocalDay(this.now), days));
  }

  private daysUntil(weekday: number): number {
    return (weekday - swiftWeekday(this.now) + 7) % 7;
  }

  private daysUntilNextWeek(weekday: number): number {
    const intoThisWeek = (swiftWeekday(this.now) + 5) % 7;
    return 7 - intoThisWeek + ((weekday + 5) % 7);
  }

  private dayNumber(word: string): number | null {
    const digits = word.replace(/(st|nd|rd|th)$/, '');
    if (!/^\d{1,2}$/.test(digits)) return null;
    const d = Number(digits);
    return d >= 1 && d <= 31 ? d : null;
  }

  private yearNumber(index: number): number | null {
    const w = this.words[index];
    if (!w || !/^\d{4}$/.test(w)) return null;
    return Number(w);
  }

  private slashDate(word: string): { day: number; month: number; year: number | null } | null {
    const parts = word.split('/');
    if (parts.length !== 2 && parts.length !== 3) return null;
    if (!parts.every((p) => /^\d+$/.test(p))) return null;
    if (parts[0].length > 2 || parts[1].length > 2) return null;
    const day = Number(parts[0]);
    const month = Number(parts[1]);
    if (parts.length === 2) return { day, month, year: null };
    if (parts[2].length !== 2 && parts[2].length !== 4) return null;
    const year = parts[2].length === 2 ? 2000 + Number(parts[2]) : Number(parts[2]);
    return { day, month, year };
  }

  private resolveCalendarDate(
    day: number,
    month: number,
    year: number | null,
    end: number
  ): { iso: string; end: number; weekday: number } | null {
    const today = startOfLocalDay(this.now);
    const makeValid = (y: number): Date | null => {
      if (month < 1 || month > 12 || day < 1 || day > daysInMonth(y, month)) return null;
      return new Date(y, month - 1, day, 0, 0, 0, 0);
    };
    let found: Date | null = null;
    if (year !== null) {
      const d = makeValid(year);
      if (d && d.getTime() >= today.getTime()) found = d;
    } else {
      const thisYear = this.now.getFullYear();
      const d = makeValid(thisYear);
      if (d && d.getTime() >= today.getTime()) {
        found = d;
      } else {
        found = makeValid(thisYear + 1);
      }
    }
    if (!found) return null;
    return { iso: formatIsoDate(found), end, weekday: swiftWeekday(found) };
  }

  private calendarDate(index: number): { iso: string; end: number; weekday: number } | null {
    const word = this.words[index];
    if (!word) return null;
    if (word.includes('/')) {
      const parsed = this.slashDate(word);
      return parsed ? this.resolveCalendarDate(parsed.day, parsed.month, parsed.year, index + 1) : null;
    }
    const d1 = this.dayNumber(word);
    if (d1 !== null) {
      let next = index + 1;
      if (this.words[next] === 'of') next += 1;
      const month = MONTH_MAP[this.words[next] ?? ''];
      if (!month) return null;
      next += 1;
      const year = this.yearNumber(next);
      return this.resolveCalendarDate(d1, month, year, year === null ? next : next + 1);
    }
    const month = MONTH_MAP[word];
    if (month && index + 1 < this.words.length) {
      const d2 = this.dayNumber(this.words[index + 1]);
      if (d2 !== null) {
        const year = this.yearNumber(index + 2);
        return this.resolveCalendarDate(d2, month, year, year === null ? index + 2 : index + 3);
      }
    }
    return null;
  }

  private parseDate(index: number): { iso: string; end: number; night: boolean } | null {
    const word = this.words[index];
    if (!word) return null;
    if (word === 'today') return { iso: this.isoOffset(0), end: index + 1, night: false };
    if (TONIGHT_WORDS.has(word)) return { iso: this.isoOffset(0), end: index + 1, night: true };
    if (TOMORROW_WORDS.has(word)) return { iso: this.isoOffset(1), end: index + 1, night: false };

    if ((word === 'this' || word === 'next') && index + 1 < this.words.length) {
      const wd = WEEKDAY_MAP[this.words[index + 1]];
      if (wd) {
        const offset = word === 'this' ? this.daysUntil(wd) : this.daysUntilNextWeek(wd);
        return { iso: this.isoOffset(offset), end: index + 2, night: false };
      }
    }

    const wd = WEEKDAY_MAP[word];
    if (wd) {
      const exact = this.calendarDate(index + 1);
      if (exact) {
        return exact.weekday === wd ? { iso: exact.iso, end: exact.end, night: false } : null;
      }
      return { iso: this.isoOffset(this.daysUntil(wd)), end: index + 1, night: false };
    }

    if (
      word === 'in' &&
      index + 2 < this.words.length &&
      (this.words[index + 2] === 'day' || this.words[index + 2] === 'days') &&
      /^\d+$/.test(this.words[index + 1])
    ) {
      const count = Number(this.words[index + 1]);
      if (count >= 0 && count <= 365) {
        return { iso: this.isoOffset(count), end: index + 3, night: false };
      }
    }

    const exact = this.calendarDate(index);
    return exact ? { iso: exact.iso, end: exact.end, night: false } : null;
  }

  private parseClock(start: number): { time: string; end: number } | null {
    let index = start;
    if (this.words[index] === 'at' || this.words[index] === '@') index += 1;
    const word = this.words[index];
    if (!word) return null;
    const m1 = parseMeridiemClock(word);
    if (m1) return { time: m1, end: index + 1 };
    const next = this.words[index + 1];
    if (next === 'am' || next === 'pm') {
      const m2 = parseMeridiemClock(word + next);
      if (m2) return { time: m2, end: index + 2 };
    }
    const h24 = parse24hClock(word);
    if (h24) return { time: h24, end: index + 1 };
    return null;
  }

  private isDateWord(index: number): boolean {
    const w = this.words[index];
    if (!w) return false;
    return (
      WEEKDAY_MAP[w] !== undefined ||
      MONTH_MAP[w] !== undefined ||
      w === 'today' ||
      TONIGHT_WORDS.has(w) ||
      TOMORROW_WORDS.has(w) ||
      (w.includes('/') && this.slashDate(w) !== null)
    );
  }

  private bindsToTitle(start: number): boolean {
    const before = this.words[start - 1];
    if (TASK_BINDERS.has(before) || this.isDateWord(start - 1) || this.parseClock(start - 1) !== null) {
      return true;
    }
    return EVERYDAY_SHORT_FORMS.has(this.words[start]) && EVERYDAY_LEAD_WORDS.has(before);
  }

  private phrase(start: number): { start: number; end: number; date: string; time: string | null } | null {
    let index = start;
    while (index < this.words.length && index - start < 2 && LEAD_INS.has(this.words[index])) {
      index += 1;
    }
    const hasLeadIn = index > start;
    if (!hasLeadIn && start > 0 && this.bindsToTitle(start)) return null;

    const day = this.parseDate(index);
    if (day) {
      let end = day.end;
      let time: string | null = null;
      const foundClock = this.parseClock(end);
      if (foundClock) {
        time = foundClock.time;
        end = foundClock.end;
      }
      if (day.night && time && time < '12:00') return null;
      return { start, end, date: day.iso, time };
    }

    const foundClock = this.parseClock(index);
    if (foundClock) {
      let next = foundClock.end;
      if (next < this.words.length && LEAD_INS.has(this.words[next])) next += 1;
      const d = this.parseDate(next);
      if (d && !(d.night && foundClock.time < '12:00')) {
        return { start, end: d.end, date: d.iso, time: foundClock.time };
      }
    }
    return null;
  }

  find(): { start: number; end: number; date: string; time: string | null } | null {
    for (let start = 0; start < this.tokens.length; start += 1) {
      const m = this.phrase(start);
      if (m && m.end === this.tokens.length) return m;
    }
    for (let start = 0; start < this.tokens.length; start += 1) {
      if (this.words[start] === 'due' || this.words[start] === 'by') {
        const m = this.phrase(start);
        if (m && m.end < this.tokens.length) return m;
      }
    }
    return null;
  }

  // Repeat phrase parsing (DueDates.swift:326-587)
  private static readonly REPEAT_STARTERS = new Set([
    'starting',
    'start',
    'starts',
    'from',
    'beginning',
  ]);
  private static readonly REPEAT_BINDERS = new Set([
    'from',
    'since',
    'until',
    'till',
    'the',
    'of',
    'a',
    'my',
    'our',
    'your',
    'his',
    'her',
    'their',
  ]);

  findRepeat(): {
    start: number;
    end: number;
    spec: TaskRepeatSpec;
    first: string;
    time: string | null;
  } | null {
    for (let start = 0; start < this.tokens.length; start += 1) {
      const m = this.repeatPhrase(start);
      if (m && m.end === this.tokens.length) return m;
    }
    const leading = this.repeatPhrase(0);
    if (leading) {
      const idx = this.parseClock(0)?.end ?? 0;
      if (this.words[idx] === 'every' || this.words[idx] === 'each') return leading;
    }
    return null;
  }

  private repeatPhrase(start: number): {
    start: number;
    end: number;
    spec: TaskRepeatSpec;
    first: string;
    time: string | null;
  } | null {
    let index = start;
    let time: string | null = null;
    const leadClock = this.parseClock(index);
    if (leadClock) {
      time = leadClock.time;
      index = leadClock.end;
    }
    if (this.words[index] === 'on') index += 1;
    const core = this.repeatCore(index);
    if (!core) return null;
    if (start > 0 && TaskDuePhraseParser.REPEAT_BINDERS.has(this.words[start - 1])) {
      return null;
    }
    let end = core.end;
    if (time === null) {
      const trailClock = this.parseClock(end);
      if (trailClock) {
        time = trailClock.time;
        end = trailClock.end;
      }
    }
    let startDay: string | null = null;
    if (end < this.words.length && TaskDuePhraseParser.REPEAT_STARTERS.has(this.words[end])) {
      let next = end + 1;
      if (this.words[next] === 'on' || this.words[next] === 'from') next += 1;
      const day = this.parseDate(next);
      if (!day) return null;
      startDay = day.iso;
      end = day.end;
      if (time === null) {
        const afterStartClock = this.parseClock(end);
        if (afterStartClock) {
          time = afterStartClock.time;
          end = afterStartClock.end;
        }
      }
    }
    const anchorIso = startDay ?? this.isoOffset(0);
    const anchorDate = parseIsoDate(anchorIso);
    if (!anchorDate) return null;
    const spec = core.build(anchorDate);
    const first = firstOccurrenceOnOrAfter(spec, anchorIso);
    if (!first) return null;
    return { start, end, spec, first, time };
  }

  private repeatCore(index: number): { end: number; build: (anchor: Date) => TaskRepeatSpec } | null {
    const w = this.words[index];
    if (!w) return null;
    switch (w) {
      case 'daily':
      case 'everyday':
      case 'nightly':
        return { end: index + 1, build: () => ({ kind: 'days', count: 1 }) };
      case 'weekdays':
        return { end: index + 1, build: () => ({ kind: 'weekdays' }) };
      case 'weekly':
        return this.weeksTail(1, index + 1);
      case 'fortnightly':
      case 'biweekly':
        return this.weeksTail(2, index + 1);
      case 'monthly':
        return this.monthsTail(1, index + 1);
      case 'yearly':
      case 'annually':
        return {
          end: index + 1,
          build: (a) => ({ kind: 'yearly', month: a.getMonth() + 1, day: a.getDate() }),
        };
      case 'every':
      case 'each':
        return this.afterEvery(index + 1);
      case 'the':
        return this.monthDayOfEvery(index + 1);
      default: {
        const list = this.weekdayList(index, true);
        if (list) return { end: list.end, build: () => ({ kind: 'weeks', count: 1, days: list.days }) };
        return this.monthDayOfEvery(index);
      }
    }
  }

  private afterEvery(start: number): { end: number; build: (anchor: Date) => TaskRepeatSpec } | null {
    let index = start;
    if (this.words[index] === 'single') index += 1;
    const w = this.words[index];
    if (!w) return null;
    switch (w) {
      case 'day':
      case 'morning':
      case 'night':
      case 'evening':
      case 'afternoon':
      case 'arvo':
        return { end: index + 1, build: () => ({ kind: 'days', count: 1 }) };
      case 'weekday':
      case 'workday':
        return { end: index + 1, build: () => ({ kind: 'weekdays' }) };
      case 'week':
        return this.weeksTail(1, index + 1);
      case 'fortnight':
        return this.weeksTail(2, index + 1);
      case 'month':
        return this.monthsTail(1, index + 1);
      case 'year':
        return {
          end: index + 1,
          build: (a) => ({ kind: 'yearly', month: a.getMonth() + 1, day: a.getDate() }),
        };
      case 'work':
        if (this.words[index + 1] === 'day') {
          return { end: index + 2, build: () => ({ kind: 'weekdays' }) };
        }
        return null;
      case 'other':
        return this.interval(2, index + 1);
      default: {
        const list = this.weekdayList(index, false);
        if (list) return { end: list.end, build: () => ({ kind: 'weeks', count: 1, days: list.days }) };
        const n = this.intervalNumber(w);
        if (n !== null) {
          const iv = this.interval(n, index + 1);
          if (iv) return iv;
        }
        if (w === 'last' && this.words[index + 1] === 'day') {
          return { end: this.ofTheMonth(index + 2), build: () => ({ kind: 'months', count: 1, day: null }) };
        }
        const ord = this.ordinalDay(w);
        if (ord !== null) {
          return { end: this.ofTheMonth(index + 1), build: () => ({ kind: 'months', count: 1, day: ord }) };
        }
        return null;
      }
    }
  }

  private interval(
    count: number,
    index: number
  ): { end: number; build: (anchor: Date) => TaskRepeatSpec } | null {
    const w = this.words[index];
    if (!w) return null;
    if (w === 'day' || w === 'days') return { end: index + 1, build: () => ({ kind: 'days', count }) };
    if (w === 'week' || w === 'weeks' || w === 'wk' || w === 'wks') return this.weeksTail(count, index + 1);
    if (w === 'month' || w === 'months') return this.monthsTail(count, index + 1);
    if (count === 2) {
      const list = this.weekdayList(index, false);
      if (list) return { end: list.end, build: () => ({ kind: 'weeks', count: 2, days: list.days }) };
    }
    return null;
  }

  private weeksTail(
    count: number,
    index: number
  ): { end: number; build: (anchor: Date) => TaskRepeatSpec } {
    if (this.words[index] === 'on') {
      const list = this.weekdayList(index + 1, false);
      if (list) return { end: list.end, build: () => ({ kind: 'weeks', count, days: list.days }) };
    }
    return { end: index, build: (a) => ({ kind: 'weeks', count, days: [swiftWeekday(a)] }) };
  }

  private monthsTail(
    count: number,
    index: number
  ): { end: number; build: (anchor: Date) => TaskRepeatSpec } | null {
    let next = index;
    if (this.words[next] === 'on') {
      next += 1;
      if (this.words[next] === 'the') next += 1;
      if (this.words[next] === 'last' && this.words[next + 1] === 'day') {
        return { end: next + 2, build: () => ({ kind: 'months', count, day: null }) };
      }
      const d = this.ordinalDay(this.words[next] ?? '') ?? this.plainDay(this.words[next] ?? '');
      if (d !== null) return { end: next + 1, build: () => ({ kind: 'months', count, day: d }) };
      return null;
    }
    return { end: index, build: (a) => ({ kind: 'months', count, day: a.getDate() }) };
  }

  private monthDayOfEvery(index: number): { end: number; build: (anchor: Date) => TaskRepeatSpec } | null {
    const w = this.words[index];
    if (!w) return null;
    let dayVal: number | null | undefined;
    let next = index;
    if (w === 'last' && this.words[index + 1] === 'day') {
      dayVal = null;
      next = index + 2;
    } else {
      const ord = this.ordinalDay(w);
      if (ord !== null) {
        dayVal = ord;
        next = index + 1;
      }
    }
    if (
      dayVal !== undefined &&
      this.words[next] === 'of' &&
      (this.words[next + 1] === 'every' || this.words[next + 1] === 'each') &&
      this.words[next + 2] === 'month'
    ) {
      const chosen = dayVal;
      return { end: next + 3, build: () => ({ kind: 'months', count: 1, day: chosen }) };
    }
    return null;
  }

  private ofTheMonth(index: number): number {
    if (
      this.words[index] === 'of' &&
      ['the', 'every', 'each'].includes(this.words[index + 1] ?? '') &&
      this.words[index + 2] === 'month'
    ) {
      return index + 3;
    }
    return index;
  }

  private weekdayList(start: number, pluralOnly: boolean): { days: number[]; end: number } | null {
    const days = new Set<number>();
    let index = start;
    let end = start;
    while (index < this.words.length) {
      const parts = this.words[index].split(/[\/,]/).filter(Boolean);
      const found: number[] = [];
      let ok = parts.length > 0;
      for (const p of parts) {
        const d = this.weekdayNumber(p, pluralOnly);
        if (d === null) {
          ok = false;
          break;
        }
        found.push(d);
      }
      if (!ok) break;
      for (const d of found) days.add(d);
      end = index + 1;
      const next = this.words[index + 1];
      if (next === 'and' || next === '&' || next === 'or') {
        index += 2;
      } else if (this.tokens[index].endsWith(',')) {
        index += 1;
      } else {
        break;
      }
    }
    return days.size > 0 ? { days: Array.from(days), end } : null;
  }

  private weekdayNumber(word: string, pluralOnly: boolean): number | null {
    if (word.endsWith('days')) {
      const base = WEEKDAY_MAP[word.slice(0, -1)];
      if (base !== undefined) return base;
    }
    if (pluralOnly) return null;
    return WEEKDAY_MAP[word] ?? null;
  }

  private intervalNumber(word: string): number | null {
    if (NUMBER_WORDS[word] !== undefined) return NUMBER_WORDS[word];
    const digits = word.replace(/(st|nd|rd|th)$/, '');
    if (!/^\d{1,2}$/.test(digits)) return null;
    const val = Number(digits);
    return val >= 2 && val <= 99 ? val : null;
  }

  private ordinalDay(word: string): number | null {
    const named: Record<string, number> = { first: 1, second: 2, third: 3 };
    if (named[word] !== undefined) return named[word];
    if (!/(st|nd|rd|th)$/.test(word)) return null;
    const digits = word.slice(0, -2);
    if (!/^\d{1,2}$/.test(digits)) return null;
    const d = Number(digits);
    return d >= 1 && d <= 31 ? d : null;
  }

  private plainDay(word: string): number | null {
    if (!/^\d{1,2}$/.test(word)) return null;
    const d = Number(word);
    return d >= 1 && d <= 31 ? d : null;
  }
}

/**
 * Parses natural-language task quick-add text (e.g. `"Submit report fri 5pm 2h"`,
 * `"Pay rent every tue"`, `"Buy gift 9 dec"`, `"Standup tomorrow 9am"`).
 */
export function parseTaskQuickAdd(
  raw: string,
  now: Date = new Date(),
  is24Hour = false
): ParsedTaskQuickAdd {
  const plain: ParsedTaskQuickAdd = {
    title: raw.trim(),
    dueDate: null,
    dueTime: null,
    recurring: null,
    repeatWords: null,
    dueLabel: null,
    estimatedMinutes: null,
    chips: [],
  };

  let tokens = raw.trim().split(/\s+/).filter(Boolean);
  if (tokens.length < 2) return plain;

  // Optionally peel off an explicit trailing or inline duration token ("2h", "45m", "for 30 mins")
  let estimatedMinutes: number | null = null;
  const normalizedForDur = tokens.map(cleanTaskToken);
  for (let i = tokens.length - 1; i >= 1; i -= 1) {
    const dur = parseTaskDurationToken(normalizedForDur, i);
    if (dur) {
      const remaining = [...tokens.slice(0, i), ...tokens.slice(dur.end)];
      if (remaining.length >= 1 && remaining.join(' ').trim().length >= 2) {
        estimatedMinutes = dur.minutes;
        tokens = remaining;
        break;
      }
    }
  }

  let title = raw.trim();
  let dueDate: string | null = null;
  let dueTime: string | null = null;
  let recurring: string | null = null;
  let repeatWords: string | null = null;

  if (tokens.length >= 2) {
    const parser = new TaskDuePhraseParser(tokens, now);
    const repeating = parser.findRepeat();
    if (repeating) {
      const left = [...tokens.slice(0, repeating.start), ...tokens.slice(repeating.end)];
      const candidateTitle = cleanTitleEdges(left.join(' '));
      const hasSecondDate =
        left.length >= 2 && new TaskDuePhraseParser(left, now).find() !== null;
      if (candidateTitle.length >= 2 && /[a-z0-9]/i.test(candidateTitle) && !hasSecondDate) {
        title = candidateTitle;
        dueDate = repeating.first;
        dueTime = repeating.time;
        recurring = repeatSpecToStored(repeating.spec);
        repeatWords = `Repeats ${repeatSpecToWords(repeating.spec)}`;
      }
    } else {
      const match = parser.find();
      if (match) {
        const left = [...tokens.slice(0, match.start), ...tokens.slice(match.end)];
        const candidateTitle = cleanTitleEdges(left.join(' '));
        const hasSecondDate =
          left.length >= 2 && new TaskDuePhraseParser(left, now).find() !== null;
        if (candidateTitle.length >= 2 && /[a-z0-9]/i.test(candidateTitle) && !hasSecondDate) {
          title = candidateTitle;
          dueDate = match.date;
          dueTime = match.time;
        }
      }
    }
  }

  // If only duration was extracted without a date, still strip the duration from title.
  if (dueDate === null && estimatedMinutes !== null) {
    const candidate = cleanTitleEdges(tokens.join(' '));
    if (candidate.length >= 2 && /[a-z0-9]/i.test(candidate)) {
      title = candidate;
    } else {
      estimatedMinutes = null;
    }
  }

  const dueLabel = formatDueLabel(dueDate, dueTime, now, is24Hour);
  const chips: QuickAddChip[] = [];
  if (dueDate) {
    chips.push({ kind: 'date', label: dueLabel ?? dueDate });
  }
  if (dueTime && !dueDate) {
    chips.push({ kind: 'time', label: formatClock24ToLabel(dueTime, is24Hour) });
  }
  if (repeatWords) {
    chips.push({ kind: 'repeat', label: repeatWords });
  }
  if (estimatedMinutes !== null) {
    chips.push({ kind: 'duration', label: formatDurationMinutes(estimatedMinutes) });
  }

  return {
    title,
    dueDate,
    dueTime,
    recurring,
    repeatWords,
    dueLabel,
    estimatedMinutes,
    chips,
  };
}

// MARK: - Calendar Event Quick-Add Parser (Sources/WoozyMail/QuickAdd.swift)

export interface QuickAddClock {
  hour: number;
  minute: number;
}

export interface ParsedCalendarQuickAdd {
  title: string;
  day: string | null; // YYYY-MM-DD
  lastDay: string | null; // YYYY-MM-DD for multi-day runs ("12-15 jan")
  startClock: QuickAddClock | null;
  endClock: QuickAddClock | null;
  durationMinutes: number | null;
  allDay: boolean;
  repeatRule: CalendarRepeatRule | null;
  repeatWeekday: number | null; // 1 = Sun .. 7 = Sat
  saysWhen: boolean;
  chips: QuickAddChip[];
}

export interface ResolvedCalendarQuickAdd {
  title: string;
  start: Date;
  end: Date;
  isAllDay: boolean;
  repeatRule: CalendarRepeatRule | null;
  previewText: string;
}

const CAL_RANGE_JOINS = new Set(['-', 'to', 'until', 'till', 'through', 'thru']);
const CAL_BINDERS = new Set([
  'from',
  'since',
  'after',
  'until',
  'till',
  'last',
  'every',
  'each',
  'about',
  're',
  'of',
  'to',
  'with',
  'the',
  'a',
  'an',
  'page',
  'step',
  'part',
  'chapter',
  'version',
  'room',
  'week',
  'black',
  'good',
  'cyber',
  'easter',
  'ash',
  'palm',
  'holy',
  'super',
]);
const CAL_EVERYDAY_SHORT = new Set(['sun', 'sat', 'wed']);

function cleanCalToken(tok: string): string {
  return tok
    .toLowerCase()
    .replace(/^[,!?;()"'\s]+|[,!?;()"'\s]+$/g, '')
    .replace(/^\.+|\.+$/g, '');
}

function isNumberish(word: string): boolean {
  return /^\d{1,2}([:.]\d{2})?(am|pm|a|p|st|nd|rd|th)?$/i.test(word);
}

interface TypedClock {
  hour: number;
  minute: number;
  half: 'a' | 'p' | null;
  colon: boolean;
  named: boolean;
  literal: boolean;
  end: number;
}

/**
 * Exact port of `QuickAdd.parse(_:now:)` from `Sources/WoozyMail/QuickAdd.swift`.
 * Handles date runs ("12-15 jan", "fri-sun"), time ranges ("3:30-4:15", "11-1pm"),
 * bare times ("at 7", "fri 5pm"), durations ("for 30 min", "2h"), and repeats ("every tue", "weekdays").
 */
export function parseCalendarQuickAdd(
  text: string,
  now: Date = new Date()
): ParsedCalendarQuickAdd {
  const typedWords = text.trim().split(/\s+/).filter(Boolean);
  const tokens: string[] = [];
  const from: number[] = [];

  for (let i = 0; i < typedWords.length; i += 1) {
    const plain = typedWords[i].replace(/[\u2013\u2014]/g, '-');
    const parts = plain.split('-');
    if (parts.length === 2 && parts[0].length > 0 && parts[1].length > 0) {
      const a = cleanCalToken(parts[0]);
      const b = cleanCalToken(parts[1]);
      if (
        (isNumberish(a) && isNumberish(b)) ||
        (WEEKDAY_MAP[a] !== undefined && WEEKDAY_MAP[b] !== undefined)
      ) {
        tokens.push(parts[0], '-', parts[1]);
        from.push(i, i, i);
        continue;
      }
    }
    tokens.push(plain);
    from.push(i);
  }

  const words = tokens.map(cleanCalToken);
  const used = new Array<boolean>(tokens.length).fill(false);

  const result: ParsedCalendarQuickAdd = {
    title: '',
    day: null,
    lastDay: null,
    startClock: null,
    endClock: null,
    durationMinutes: null,
    allDay: false,
    repeatRule: null,
    repeatWeekday: null,
    saysWhen: false,
    chips: [],
  };

  let night = false;
  const today = startOfLocalDay(now);

  const word = (idx: number): string | undefined =>
    idx >= 0 && idx < words.length ? words[idx] : undefined;

  const pluralWeekday = (w: string | undefined): number | null => {
    if (!w || !w.endsWith('days') || w.length <= 6) return null;
    return WEEKDAY_MAP[w.slice(0, -1)] ?? null;
  };

  const weekdayOrPlural = (w: string | undefined): number | null => {
    if (!w) return null;
    return WEEKDAY_MAP[w] ?? pluralWeekday(w);
  };

  const continuesList = (idx: number): boolean => {
    if (tokens[idx]?.endsWith(',') && weekdayOrPlural(word(idx + 1)) !== null) return true;
    const join = word(idx + 1);
    if (join && ['and', '&', 'or', '/'].includes(join) && weekdayOrPlural(word(idx + 2)) !== null) {
      return true;
    }
    return false;
  };

  const isBound = (idx: number): boolean => {
    if (idx <= 0 || used[idx - 1]) return false;
    const before = words[idx - 1];
    if (CAL_BINDERS.has(before)) return true;
    if (
      ['and', '&', 'or', '/'].includes(before) &&
      idx > 1 &&
      !used[idx - 2] &&
      weekdayOrPlural(words[idx - 2]) !== null
    ) {
      return true;
    }
    return CAL_EVERYDAY_SHORT.has(words[idx]) && EVERYDAY_LEAD_WORDS.has(before);
  };

  const dayNum = (w: string | undefined): number | null => {
    if (!w) return null;
    const digits = w.replace(/(st|nd|rd|th)$/, '');
    if (!/^\d{1,2}$/.test(digits)) return null;
    const n = Number(digits);
    return n >= 1 && n <= 31 ? n : null;
  };

  const yearStr = (w: string | undefined): number | null => {
    if (!w || !/^\d{4}$/.test(w)) return null;
    return Number(w);
  };

  const resolveDay = (d: number, m: number, y: number | null): Date | null => {
    const valid = (yr: number): Date | null => {
      if (m < 1 || m > 12 || d < 1 || d > daysInMonth(yr, m)) return null;
      return new Date(yr, m - 1, d, 0, 0, 0, 0);
    };
    if (y !== null) return valid(y);
    const cur = valid(now.getFullYear());
    if (cur && cur.getTime() >= today.getTime()) return cur;
    return valid(now.getFullYear() + 1);
  };

  const parseWeekdayDate = (name: string, nextWeek: boolean): Date | null => {
    const wd = WEEKDAY_MAP[name];
    if (!wd) return null;
    const base = (wd - swiftWeekday(now) + 7) % 7;
    const offset = nextWeek ? base + 7 : base;
    return addLocalDays(today, offset);
  };

  const parseDateAt = (idx: number): { date: Date; end: number } | null => {
    const first = word(idx);
    if (!first) return null;
    if (first.includes('/')) {
      const p = first.split('/');
      if ((p.length === 2 || p.length === 3) && p.every((s) => /^\d+$/.test(s))) {
        const d = Number(p[0]);
        const m = Number(p[1]);
        const y = p.length === 3 ? (p[2].length === 2 ? 2000 + Number(p[2]) : Number(p[2])) : null;
        const resolved = resolveDay(d, m, y);
        return resolved ? { date: resolved, end: idx + 1 } : null;
      }
      return null;
    }
    const d1 = dayNum(first);
    if (d1 !== null) {
      let next = idx + 1;
      if (word(next) === 'of') next += 1;
      const mName = word(next);
      const m = mName ? MONTH_MAP[mName] : undefined;
      if (!m) return null;
      const y = yearStr(word(next + 1));
      const resolved = resolveDay(d1, m, y);
      return resolved ? { date: resolved, end: y === null ? next + 1 : next + 2 } : null;
    }
    const m = MONTH_MAP[first];
    const d2 = dayNum(word(idx + 1));
    if (m && d2 !== null) {
      const y = yearStr(word(idx + 2));
      const resolved = resolveDay(d2, m, y);
      return resolved ? { date: resolved, end: y === null ? idx + 2 : idx + 3 } : null;
    }
    return null;
  };

  const parseAllDay = (idx: number): number | null => {
    if (word(idx) === 'all-day' || word(idx) === 'allday') return idx + 1;
    if (word(idx) === 'all' && word(idx + 1) === 'day') return idx + 2;
    return null;
  };

  const parseAfterEvery = (
    idx: number
  ): { rule: CalendarRepeatRule; weekday: number | null; end: number } | null => {
    const next = word(idx);
    if (!next) return null;
    switch (next) {
      case 'day':
      case 'morning':
      case 'night':
      case 'evening':
      case 'afternoon':
      case 'arvo':
        return { rule: 'daily', weekday: null, end: idx + 1 };
      case 'weekday':
      case 'weekdays':
      case 'workday':
      case 'workdays':
        return { rule: 'weekdays', weekday: null, end: idx + 1 };
      case 'week':
        return { rule: 'weekly', weekday: null, end: idx + 1 };
      case 'fortnight':
        return { rule: 'fortnightly', weekday: null, end: idx + 1 };
      case 'month':
        return { rule: 'monthly', weekday: null, end: idx + 1 };
      case 'year':
        return { rule: 'yearly', weekday: null, end: idx + 1 };
      case 'other':
      case 'second':
      case '2nd': {
        if (word(idx + 1) === 'week') return { rule: 'fortnightly', weekday: null, end: idx + 2 };
        const wd = weekdayOrPlural(word(idx + 1));
        if (wd !== null && !continuesList(idx + 1)) {
          return { rule: 'fortnightly', weekday: wd, end: idx + 2 };
        }
        return null;
      }
      case '2':
      case 'two':
        if (word(idx + 1) === 'weeks') return { rule: 'fortnightly', weekday: null, end: idx + 2 };
        return null;
      default: {
        const wd = weekdayOrPlural(next);
        if (wd !== null && !continuesList(idx)) {
          return { rule: 'weekly', weekday: wd, end: idx + 1 };
        }
        return null;
      }
    }
  };

  const parseRepeat = (
    start: number
  ): { rule: CalendarRepeatRule; weekday: number | null; end: number } | null => {
    let idx = start;
    if (word(idx) === 'on') idx += 1;
    const first = word(idx);
    if (!first) return null;
    switch (first) {
      case 'daily':
      case 'everyday':
      case 'nightly':
        return { rule: 'daily', weekday: null, end: idx + 1 };
      case 'weekdays':
        return { rule: 'weekdays', weekday: null, end: idx + 1 };
      case 'weekly':
        return { rule: 'weekly', weekday: null, end: idx + 1 };
      case 'fortnightly':
      case 'biweekly':
        return { rule: 'fortnightly', weekday: null, end: idx + 1 };
      case 'monthly':
        return { rule: 'monthly', weekday: null, end: idx + 1 };
      case 'yearly':
      case 'annually':
        return { rule: 'yearly', weekday: null, end: idx + 1 };
      case 'every':
      case 'each':
        return parseAfterEvery(idx + 1);
      default: {
        const wd = pluralWeekday(first);
        if (wd !== null && !isBound(start) && !continuesList(idx)) {
          return { rule: 'weekly', weekday: wd, end: idx + 1 };
        }
        return null;
      }
    }
  };

  const parseDayRun = (start: number): { first: Date; last: Date; end: number } | null => {
    let idx = start;
    const led = word(idx) === 'from' || word(idx) === 'between';
    if (led) idx += 1;
    if (!led && isBound(start)) return null;
    const joins = (i: number): boolean => {
      const w = word(i);
      return w !== undefined && (CAL_RANGE_JOINS.has(w) || (led && w === 'and'));
    };
    const ordered = (
      first: Date | null,
      last: Date | null,
      end: number
    ): { first: Date; last: Date; end: number } | null => {
      if (!first || !last) return null;
      let finish = last;
      if (finish.getTime() < first.getTime()) {
        finish = new Date(finish.getFullYear() + 1, finish.getMonth(), finish.getDate());
      }
      const span = Math.round((finish.getTime() - first.getTime()) / 86_400_000);
      if (span < 0 || span > 366) return null;
      return { first, last: finish, end };
    };

    // "12-15 jan [2027]"
    const a1 = dayNum(word(idx));
    const b1 = dayNum(word(idx + 2));
    const m1 = MONTH_MAP[word(idx + 3) ?? ''];
    if (a1 !== null && joins(idx + 1) && b1 !== null && m1) {
      const y = yearStr(word(idx + 4));
      return ordered(resolveDay(a1, m1, y), resolveDay(b1, m1, y), idx + (y === null ? 4 : 5));
    }

    // "30 dec - 2 jan [2027]"
    const mStart = MONTH_MAP[word(idx + 1) ?? ''];
    const b2 = dayNum(word(idx + 3));
    const mEnd = MONTH_MAP[word(idx + 4) ?? ''];
    if (a1 !== null && mStart && joins(idx + 2) && b2 !== null && mEnd) {
      const y = yearStr(word(idx + 5));
      const last = resolveDay(b2, mEnd, y);
      let first = resolveDay(a1, mStart, y);
      if (y !== null && last && first && first.getTime() > last.getTime()) {
        first = new Date(first.getFullYear() - 1, first.getMonth(), first.getDate());
      }
      return ordered(first, last, idx + (y === null ? 5 : 6));
    }

    // "jan 12-15 [2027]"
    const mLead = MONTH_MAP[word(idx) ?? ''];
    const a3 = dayNum(word(idx + 1));
    const b3 = dayNum(word(idx + 3));
    if (mLead && a3 !== null && joins(idx + 2) && b3 !== null) {
      const y = yearStr(word(idx + 4));
      return ordered(resolveDay(a3, mLead, y), resolveDay(b3, mLead, y), idx + (y === null ? 4 : 5));
    }

    // "fri-sun"
    const wa = WEEKDAY_MAP[word(idx) ?? ''];
    const wb = WEEKDAY_MAP[word(idx + 2) ?? ''];
    if (wa && joins(idx + 1) && wb) {
      const first = parseWeekdayDate(word(idx)!, false);
      if (first) {
        const last = addLocalDays(first, (wb - wa + 7) % 7);
        return ordered(first, last, idx + 3);
      }
    }
    return null;
  };

  const parseDay = (start: number): { date: Date; end: number; night: boolean } | null => {
    let idx = start;
    const led = word(idx) === 'on';
    if (led) idx += 1;
    const first = word(idx);
    if (!first) return null;
    if (first === 'today') return { date: today, end: idx + 1, night: false };
    if (TONIGHT_WORDS.has(first)) return { date: today, end: idx + 1, night: true };
    if (TOMORROW_WORDS.has(first)) return { date: addLocalDays(today, 1), end: idx + 1, night: false };

    if (first === 'in') {
      const cnt = Number(word(idx + 1));
      const unit = word(idx + 2);
      if (Number.isInteger(cnt) && cnt >= 1 && cnt <= 365 && unit) {
        const days =
          unit === 'day' || unit === 'days'
            ? cnt
            : unit === 'week' || unit === 'weeks'
              ? cnt * 7
              : null;
        if (days !== null) {
          return { date: addLocalDays(today, days), end: idx + 3, night: false };
        }
      }
    }

    if ((first === 'this' || first === 'next') && WEEKDAY_MAP[word(idx + 1) ?? '']) {
      const d = parseWeekdayDate(word(idx + 1)!, first === 'next');
      if (d) return { date: d, end: idx + 2, night: false };
    }

    if (!led && isBound(start)) return null;

    const wd = WEEKDAY_MAP[first];
    if (wd) {
      const dated = parseDateAt(idx + 1);
      if (dated) {
        if (swiftWeekday(dated.date) !== wd) return null;
        return { date: dated.date, end: dated.end, night: false };
      }
      const d = parseWeekdayDate(first, false);
      if (d) return { date: d, end: idx + 1, night: false };
    }

    const dated = parseDateAt(idx);
    return dated ? { date: dated.date, end: dated.end, night: false } : null;
  };

  const parseTypedClock = (idx: number): TypedClock | null => {
    const t = word(idx);
    if (!t) return null;
    if (t === 'noon' || t === 'midday') {
      return { hour: 12, minute: 0, half: 'p', colon: false, named: true, literal: true, end: idx + 1 };
    }
    if (t === 'midnight') {
      return { hour: 0, minute: 0, half: 'a', colon: false, named: true, literal: true, end: idx + 1 };
    }
    const m = /^(\d{1,2})(?:([:.])(\d{2}))?(am|pm|a|p)?$/i.exec(t);
    if (!m) return null;
    const hour = Number(m[1]);
    const minute = m[3] ? Number(m[3]) : 0;
    if (minute < 0 || minute > 59) return null;
    let half: 'a' | 'p' | null = m[4] ? (m[4].toLowerCase().startsWith('p') ? 'p' : 'a') : null;
    let end = idx + 1;
    if (half === null) {
      const nxt = word(idx + 1);
      if (nxt === 'am' || nxt === 'pm') {
        half = nxt === 'pm' ? 'p' : 'a';
        end += 1;
      }
    }
    if (m[2] === '.' && half === null) return null;
    if (half !== null) {
      if (hour < 1 || hour > 12) return null;
      return { hour, minute, half, colon: m[2] !== undefined, named: false, literal: false, end };
    }
    if (hour < 0 || hour > 23) return null;
    const literal = hour === 0 || hour > 12 || m[1].startsWith('0');
    return { hour, minute, half: null, colon: m[2] !== undefined, named: false, literal, end };
  };

  const isCertain = (c: TypedClock): boolean => c.half !== null || c.colon || c.named;

  const toClock = (c: TypedClock, half: 'a' | 'p'): QuickAddClock => ({
    hour: (c.hour % 12) + (half === 'p' ? 12 : 0),
    minute: c.minute,
  });

  const daytime = (c: TypedClock): QuickAddClock => {
    if (c.half !== null) return toClock(c, c.half);
    if (c.literal) return { hour: c.hour, minute: c.minute };
    if (night) return toClock(c, c.hour === 12 ? 'a' : 'p');
    return {
      hour: c.hour >= 7 && c.hour <= 11 ? c.hour : (c.hour % 12) + 12,
      minute: c.minute,
    };
  };

  const clockMinutes = (c: QuickAddClock): number => c.hour * 60 + c.minute;

  const parseTimeRange = (
    start: number
  ): { start: QuickAddClock; end: QuickAddClock; endIdx: number } | null => {
    let idx = start;
    const lead = word(idx);
    const led = lead !== undefined && ['from', 'at', '@', 'between'].includes(lead);
    if (led) idx += 1;
    const a = parseTypedClock(idx);
    if (!a) return null;
    const join = word(a.end);
    if (!join || !(CAL_RANGE_JOINS.has(join) || (lead === 'between' && join === 'and'))) return null;
    const b = parseTypedClock(a.end + 1);
    if (!b) return null;
    if (!led && !isCertain(a) && !isCertain(b)) return null;

    let first: QuickAddClock;
    let last: QuickAddClock;
    if (a.half === null && b.half !== null && !a.literal) {
      last = toClock(b, b.half);
      first = toClock(a, b.half);
      if (clockMinutes(first) >= clockMinutes(last)) {
        first = toClock(a, b.half === 'p' ? 'a' : 'p');
      }
    } else if (a.half !== null && b.half === null && !b.literal) {
      first = toClock(a, a.half);
      last = toClock(b, a.half);
      if (clockMinutes(last) <= clockMinutes(first)) {
        last = toClock(b, a.half === 'p' ? 'a' : 'p');
      }
    } else {
      first = daytime(a);
      if (b.half !== null || b.literal) {
        last = daytime(b);
      } else {
        const morning = { hour: b.hour % 12, minute: b.minute };
        const evening = { hour: (b.hour % 12) + 12, minute: b.minute };
        last =
          clockMinutes(morning) > clockMinutes(first)
            ? morning
            : clockMinutes(evening) > clockMinutes(first)
              ? evening
              : morning;
      }
    }
    return { start: first, end: last, endIdx: b.end };
  };

  const parseTime = (start: number): { clock: QuickAddClock; end: number } | null => {
    let idx = start;
    const led = word(idx) === 'at' || word(idx) === '@';
    if (led) idx += 1;
    const found = parseTypedClock(idx);
    if (!found || (!led && !isCertain(found))) return null;
    return { clock: daytime(found), end: found.end };
  };

  const MINUTE_UNITS = new Set(['m', 'min', 'mins', 'minute', 'minutes']);
  const HOUR_UNITS = new Set(['h', 'hr', 'hrs', 'hour', 'hours']);

  const parseAmount = (idx: number): { minutes: number; end: number } | null => {
    const first = word(idx);
    if (!first) return null;
    if (
      first === 'half' &&
      (word(idx + 1) === 'an' || word(idx + 1) === 'a') &&
      HOUR_UNITS.has(word(idx + 2) ?? '')
    ) {
      return { minutes: 30, end: idx + 3 };
    }
    if ((first === 'an' || first === 'a') && HOUR_UNITS.has(word(idx + 1) ?? '')) {
      return { minutes: 60, end: idx + 2 };
    }
    const compact = /^(\d+(?:\.\d+)?)(m|min|mins|h|hr|hrs)(\d{1,2})?m?$/i.exec(first);
    if (compact) {
      const val = Number(compact[1]);
      const isHour = compact[2].toLowerCase().startsWith('h');
      const extra = compact[3] ? Number(compact[3]) : 0;
      if (compact[3] && !isHour) return null;
      return { minutes: Math.round(val * (isHour ? 60 : 1) + extra), end: idx + 1 };
    }
    const val = Number(first);
    const unit = word(idx + 1);
    if (Number.isFinite(val) && val > 0 && unit) {
      if (MINUTE_UNITS.has(unit)) return { minutes: Math.round(val), end: idx + 2 };
      if (HOUR_UNITS.has(unit)) return { minutes: Math.round(val * 60), end: idx + 2 };
    }
    return null;
  };

  const parseLength = (start: number): { minutes: number; end: number } | null => {
    let idx = start;
    const led = word(idx) === 'for';
    if (led) idx += 1;
    // Allow standalone compact duration ("2h", "45m") as well as "for 30 min" or right after a time.
    const isStandaloneCompact =
      !led && /^(\d+(?:\.\d+)?)(h|hr|hrs|m|min|mins)(\d{1,2})?m?$/i.test(word(start) ?? '');
    if (!led && !isStandaloneCompact && !(start > 0 && used[start - 1] && result.startClock !== null)) {
      return null;
    }
    let found = parseAmount(idx);
    if (!found) return null;
    const more = parseAmount(found.end);
    if (more && more.minutes < 60 && found.minutes % 60 === 0) {
      found = { minutes: found.minutes + more.minutes, end: more.end };
    }
    if (found.minutes < 5 || found.minutes > 24 * 60) return null;
    return found;
  };

  let idx = 0;
  while (idx < words.length) {
    if (used[idx]) {
      idx += 1;
      continue;
    }
    let takenEnd: number | null = null;
    if (!result.allDay) {
      const ad = parseAllDay(idx);
      if (ad !== null) {
        result.allDay = true;
        takenEnd = ad;
      }
    }
    if (takenEnd === null && result.repeatRule === null) {
      const rep = parseRepeat(idx);
      if (rep) {
        result.repeatRule = rep.rule;
        result.repeatWeekday = rep.weekday;
        takenEnd = rep.end;
      }
    }
    if (takenEnd === null && result.day === null) {
      const run = parseDayRun(idx);
      if (run) {
        result.day = formatIsoDate(run.first);
        result.lastDay = formatIsoDate(run.last);
        takenEnd = run.end;
      }
    }
    if (takenEnd === null && result.day === null) {
      const d = parseDay(idx);
      if (d) {
        result.day = formatIsoDate(d.date);
        if (d.night) night = true;
        takenEnd = d.end;
      }
    }
    if (takenEnd === null && result.startClock === null) {
      const tr = parseTimeRange(idx);
      if (tr) {
        result.startClock = tr.start;
        result.endClock = tr.end;
        takenEnd = tr.endIdx;
      }
    }
    if (takenEnd === null && result.startClock === null) {
      const tm = parseTime(idx);
      if (tm) {
        result.startClock = tm.clock;
        takenEnd = tm.end;
      }
    }
    if (takenEnd === null && result.durationMinutes === null) {
      const len = parseLength(idx);
      if (len) {
        result.durationMinutes = len.minutes;
        takenEnd = len.end;
      }
    }

    if (takenEnd !== null) {
      for (let i = idx; i < takenEnd; i += 1) used[i] = true;
      idx = takenEnd;
    } else {
      idx += 1;
    }
  }

  const left: string[] = [];
  for (let wIdx = 0; wIdx < typedWords.length; wIdx += 1) {
    const pieceIndices: number[] = [];
    for (let tIdx = 0; tIdx < tokens.length; tIdx += 1) {
      if (from[tIdx] === wIdx) pieceIndices.push(tIdx);
    }
    if (pieceIndices.every((p) => !used[p])) {
      left.push(typedWords[wIdx]);
    } else {
      for (const p of pieceIndices) {
        if (!used[p]) left.push(tokens[p]);
      }
    }
  }

  result.title = cleanTitleEdges(left.join(' '));
  result.saysWhen =
    result.day !== null ||
    result.startClock !== null ||
    result.durationMinutes !== null ||
    result.allDay ||
    result.repeatRule !== null;

  // Build live preview chips
  if (result.allDay) {
    result.chips.push({ kind: 'allDay', label: 'All day' });
  }
  if (result.day) {
    const d = parseIsoDate(result.day);
    const l = result.lastDay ? parseIsoDate(result.lastDay) : null;
    if (d && l && result.lastDay !== result.day) {
      result.chips.push({
        kind: 'date',
        label: `${d.getDate()} ${MONTH_SHORT[d.getMonth()]} – ${l.getDate()} ${MONTH_SHORT[l.getMonth()]}`,
      });
    } else if (d) {
      result.chips.push({
        kind: 'date',
        label: `${WEEKDAY_SHORT[d.getDay()]} ${d.getDate()} ${MONTH_SHORT[d.getMonth()]}`,
      });
    }
  }
  if (result.startClock) {
    const startStr = formatClock24ToLabel(
      `${pad2(result.startClock.hour)}:${pad2(result.startClock.minute)}`
    );
    if (result.endClock) {
      const endStr = formatClock24ToLabel(
        `${pad2(result.endClock.hour)}:${pad2(result.endClock.minute)}`
      );
      result.chips.push({ kind: 'time', label: `${startStr} – ${endStr}` });
    } else {
      result.chips.push({ kind: 'time', label: startStr });
    }
  }
  if (result.durationMinutes !== null) {
    result.chips.push({
      kind: 'duration',
      label: formatDurationMinutes(result.durationMinutes),
    });
  }
  if (result.repeatRule) {
    const labels: Record<CalendarRepeatRule, string> = {
      daily: 'Every day',
      weekdays: 'Weekdays',
      weekly: result.repeatWeekday
        ? `Every ${WEEKDAY_SHORT[result.repeatWeekday - 1]}`
        : 'Weekly',
      fortnightly: 'Every 2 weeks',
      monthly: 'Monthly',
      yearly: 'Yearly',
    };
    result.chips.push({ kind: 'repeat', label: labels[result.repeatRule] });
  }

  return result;
}

/** Resolves a parsed calendar quick-add into concrete start/end Dates (QuickAdd.resolve). */
export function resolveCalendarQuickAdd(
  parsed: ParsedCalendarQuickAdd,
  options: {
    now?: Date;
    fallbackDay?: Date;
    defaultStartHour?: number;
    defaultLengthMinutes?: number;
  } = {}
): ResolvedCalendarQuickAdd {
  const now = options.now ?? new Date();
  const today = startOfLocalDay(now);
  const fallbackDay = startOfLocalDay(options.fallbackDay ?? today);
  const defaultStartHour = options.defaultStartHour ?? 9;
  const defaultLengthMinutes = options.defaultLengthMinutes ?? 60;

  const atClock = (clock: QuickAddClock, day: Date): Date =>
    new Date(day.getFullYear(), day.getMonth(), day.getDate(), clock.hour, clock.minute, 0, 0);

  let first: Date;
  if (parsed.day) {
    first = parseIsoDate(parsed.day) ?? today;
  } else if (parsed.startClock !== null || parsed.repeatRule !== null) {
    first = today;
    if (parsed.startClock && atClock(parsed.startClock, today).getTime() <= now.getTime()) {
      first = addLocalDays(today, 1);
    }
  } else {
    first = fallbackDay;
  }

  if (parsed.repeatWeekday !== null) {
    while (swiftWeekday(first) !== parsed.repeatWeekday) {
      first = addLocalDays(first, 1);
    }
  }
  if (parsed.repeatRule === 'weekdays') {
    while (swiftWeekday(first) === 1 || swiftWeekday(first) === 7) {
      first = addLocalDays(first, 1);
    }
  }

  const lastDay = parsed.lastDay ? parseIsoDate(parsed.lastDay) : null;
  const timed = parsed.startClock !== null || (parsed.durationMinutes !== null && !parsed.allDay);

  if (parsed.allDay || (!timed && parsed.saysWhen)) {
    const endDay = lastDay && lastDay.getTime() > first.getTime() ? lastDay : first;
    const preview =
      formatIsoDate(first) === formatIsoDate(endDay)
        ? `${WEEKDAY_SHORT[first.getDay()]} ${first.getDate()} ${MONTH_SHORT[first.getMonth()]}`
        : `${first.getDate()} ${MONTH_SHORT[first.getMonth()]} to ${endDay.getDate()} ${MONTH_SHORT[endDay.getMonth()]}`;
    return {
      title: parsed.title,
      start: first,
      end: endDay,
      isAllDay: true,
      repeatRule: parsed.repeatRule,
      previewText: preview,
    };
  }

  const start = parsed.startClock
    ? atClock(parsed.startClock, first)
    : new Date(
        first.getFullYear(),
        first.getMonth(),
        first.getDate(),
        defaultStartHour,
        0,
        0,
        0
      );

  let end: Date;
  if (parsed.endClock) {
    end = atClock(parsed.endClock, lastDay ?? first);
    if (end.getTime() <= start.getTime()) {
      end = addLocalDays(end, 1);
    }
  } else {
    const spanMs = (parsed.durationMinutes ?? defaultLengthMinutes) * 60_000;
    if (lastDay && lastDay.getTime() > first.getTime()) {
      const base = new Date(
        lastDay.getFullYear(),
        lastDay.getMonth(),
        lastDay.getDate(),
        start.getHours(),
        start.getMinutes(),
        0,
        0
      );
      end = new Date(base.getTime() + spanMs);
    } else {
      end = new Date(start.getTime() + spanMs);
    }
  }

  const dayStr = `${WEEKDAY_SHORT[start.getDay()]} ${start.getDate()} ${MONTH_SHORT[start.getMonth()]}`;
  const startLabel = formatClock24ToLabel(`${pad2(start.getHours())}:${pad2(start.getMinutes())}`);
  const endLabel = formatClock24ToLabel(`${pad2(end.getHours())}:${pad2(end.getMinutes())}`);
  return {
    title: parsed.title,
    start,
    end,
    isAllDay: false,
    repeatRule: parsed.repeatRule,
    previewText: `${dayStr}, ${startLabel} – ${endLabel}`,
  };
}
