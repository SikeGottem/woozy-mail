// Pure Home dashboard view-model derivation matching Sources/WoozyMail/HomeContent.swift (caps, summary sentence, next event, and deadline pills).
import type {
  CalendarEvent,
  HomeSnapshot,
  InboxRow,
  Project,
  TodoTask,
} from '../types/models';
import { diffCivilDays, formatClock24ToLabel, formatIsoDate, pad2, startOfLocalDay } from './dateParser';

const MONTH_LONG = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
] as const;

const WEEKDAY_LONG = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const;

const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;

export const HOME_CAPS = {
  cards: 6,
  reading: 3,
  events: 5,
  projects: 5,
  todos: 3,
} as const;

export interface HomePill {
  words: string;
  filled: boolean;
  tone: 'late' | 'soon' | 'normal' | 'draft';
}

export interface HomeNextSummary {
  label: string;
  figure: string;
  title: string;
  eventId: string | null;
}

export function buildHomeSentence(people: number, eventsLeft: number, canStart: number): string {
  const clauses: string[] = [];
  if (people > 0) clauses.push(people === 1 ? '1 person needs you.' : `${people} people need you.`);
  if (eventsLeft > 0) {
    clauses.push(eventsLeft === 1 ? '1 event left today.' : `${eventsLeft} events left today.`);
  }
  if (canStart > 0) {
    clauses.push(canStart === 1 ? '1 step can start.' : `${canStart} steps can start.`);
  }
  return clauses.length === 0 ? 'Nothing needs you.' : clauses.join(' ');
}

export function shortEventClock(date: Date, is24Hour = false): string {
  const hhmm = `${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
  return formatClock24ToLabel(hhmm, is24Hour);
}

export function computeHomeNextEvent(
  events: CalendarEvent[],
  now: Date = new Date(),
  is24Hour = false
): HomeNextSummary {
  const nowMs = now.getTime();
  const todayStart = startOfLocalDay(now).getTime();
  const tomorrowStart = todayStart + 86_400_000;

  const coming = events
    .filter((e) => {
      if (e.isAllDay) return false;
      const s = Date.parse(e.start);
      const end = Date.parse(e.end);
      return Number.isFinite(s) && Number.isFinite(end) && end > nowMs && s < tomorrowStart;
    })
    .sort((a, b) => Date.parse(a.start) - Date.parse(b.start));

  const running = coming.find((e) => Date.parse(e.start) <= nowMs && Date.parse(e.end) > nowMs);
  if (running) {
    return {
      label: 'On now, ends',
      figure: shortEventClock(new Date(running.end), is24Hour),
      title: running.title,
      eventId: running.id,
    };
  }
  const upcoming = coming.find((e) => Date.parse(e.start) > nowMs);
  if (upcoming) {
    return {
      label: 'Next',
      figure: shortEventClock(new Date(upcoming.start), is24Hour),
      title: upcoming.title,
      eventId: upcoming.id,
    };
  }
  return {
    label: 'Today',
    figure: 'Clear',
    title: 'Nothing more on.',
    eventId: null,
  };
}

export function computeHomeCardPill(
  row: InboxRow,
  hasDraft: boolean,
  now: Date = new Date()
): HomePill | null {
  const deadline = row.brief?.deadline;
  if (deadline) {
    const days = diffCivilDays(formatIsoDate(now), deadline.date);
    if (days !== null) {
      if (days < 0) return { words: 'Late', filled: true, tone: 'late' };
      if (days === 0) return { words: 'Due today', filled: true, tone: 'soon' };
      if (days === 1) return { words: 'Due tomorrow', filled: false, tone: 'normal' };
      const parsed = new Date(`${deadline.date}T12:00:00`);
      const label = Number.isFinite(parsed.getTime())
        ? `Due ${WEEKDAY_SHORT[parsed.getDay()]}`
        : `Due ${deadline.date}`;
      return { words: label, filled: false, tone: 'normal' };
    }
  }
  if (hasDraft) {
    return { words: 'Reply drafted', filled: false, tone: 'draft' };
  }
  return null;
}

export function buildHomeSnapshot(args: {
  now?: Date;
  rows: InboxRow[];
  events: CalendarEvent[];
  hiddenCalendarIds: string[];
  projects: Project[];
  todayTasks: TodoTask[];
}): HomeSnapshot {
  const now = args.now ?? new Date();
  const todayStart = startOfLocalDay(now).getTime();
  const tomorrowStart = todayStart + 86_400_000;
  const hiddenSet = new Set(args.hiddenCalendarIds);

  const activeRows = args.rows.filter((r) => !r.thread.isBulk);
  const needRows = activeRows.filter(
    (r) => !r.thread.isReplied && !r.isHandled && r.brief?.kind === 'needsYou'
  );
  const needSet = new Set(needRows.map((r) => r.id));
  const readingRows = activeRows.filter((r) => !needSet.has(r.id));

  const todayEvents = args.events
    .filter((e) => {
      if (hiddenSet.has(e.calendarId)) return false;
      const s = Date.parse(e.start);
      const end = Date.parse(e.end);
      return Number.isFinite(s) && Number.isFinite(end) && s < tomorrowStart && end > todayStart;
    })
    .sort((a, b) => {
      if (a.isAllDay !== b.isAllDay) return a.isAllDay ? -1 : 1;
      return Date.parse(a.start) - Date.parse(b.start);
    });

  const comingTimedCount = todayEvents.filter(
    (e) => !e.isAllDay && Date.parse(e.end) > now.getTime()
  ).length;

  const activeProjects = args.projects.filter((p) => p.status === 'active');
  const canStartTotal = activeProjects.reduce((sum, p) => sum + p.canStartCount, 0);

  return {
    month: MONTH_LONG[now.getMonth()],
    day: String(now.getDate()),
    dateLine: `${WEEKDAY_LONG[now.getDay()]}, ${now.getFullYear()}`,
    sentence: buildHomeSentence(needRows.length, comingTimedCount, canStartTotal),
    needCount: needRows.length,
    cards: needRows.slice(0, HOME_CAPS.cards),
    more: Math.max(0, needRows.length - HOME_CAPS.cards),
    reading: needRows.length === 0 ? readingRows.slice(0, HOME_CAPS.reading) : [],
    events: todayEvents.slice(0, HOME_CAPS.events),
    projects: activeProjects.slice(0, HOME_CAPS.projects),
    todos: args.todayTasks.filter((t) => t.status !== 'done').slice(0, HOME_CAPS.todos),
  };
}
