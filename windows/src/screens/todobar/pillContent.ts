// 8-tier Compact Pill Content Priority Engine (port of Sources/WoozyTodoCore/PanelContent.swift & PillContent.swift — T-8).
import type { CalendarEvent, TodoTask } from '../../types/models';
import { formatIsoDate } from '../../utils/dateParser';

export type PillContentTier =
  | 'confirmation'
  | 'overdue'
  | 'liveEvent'
  | 'upcomingEvent'
  | 'working'
  | 'nextReady'
  | 'lateNight'
  | 'allDone';

export interface PillContentState {
  readonly tier: PillContentTier;
  readonly headline: string;
  readonly meta: string | null;
  readonly tone: 'default' | 'accent' | 'green' | 'amber' | 'red' | 'quiet';
  /** When true, native cursor sidestep pauses so the user never misses urgent alerts (W-3). */
  readonly needsAttention: boolean;
  readonly hasInProgress: boolean;
  readonly showProgressRing: boolean;
}

export interface ResolvePillContentInput {
  readonly now: Date;
  readonly todayTasks: readonly TodoTask[];
  readonly doneTodayCount: number;
  readonly calendarEvents?: readonly CalendarEvent[];
  readonly confirmationText?: string | null;
  readonly workingStartedAtMs?: number | null;
}

export function formatElapsedDuration(ms: number): string {
  const totalSec = Math.max(0, Math.floor(ms / 1000));
  const mins = Math.floor(totalSec / 60);
  if (mins < 1) return '<1m';
  if (mins < 60) return `${mins}m`;
  const hrs = Math.floor(mins / 60);
  const rem = mins % 60;
  return rem === 0 ? `${hrs}h` : `${hrs}h ${rem}m`;
}

export function resolvePillContent(input: ResolvePillContentInput): PillContentState {
  const {
    now,
    todayTasks,
    doneTodayCount,
    calendarEvents = [],
    confirmationText = null,
    workingStartedAtMs = null,
  } = input;

  const nowMs = now.getTime();
  const todayIso = formatIsoDate(now);

  // Tier 1: Confirmation (recent Undo / Added feedback)
  if (confirmationText && confirmationText.trim().length > 0) {
    return {
      tier: 'confirmation',
      headline: confirmationText.trim(),
      meta: null,
      tone: 'green',
      needsAttention: false,
      hasInProgress: false,
      showProgressRing: false,
    };
  }

  // Tier 2: Overdue task
  const overdueTasks = todayTasks.filter(
    (t) =>
      t.status !== 'done' &&
      t.status !== 'skipped' &&
      ((t.minutesLate ?? 0) > 0 || (t.dueDate !== null && t.dueDate < todayIso))
  );
  if (overdueTasks.length > 0) {
    const first = overdueTasks[0];
    return {
      tier: 'overdue',
      headline: first.title,
      meta: overdueTasks.length === 1 ? 'Overdue' : `${overdueTasks.length} overdue`,
      tone: 'red',
      needsAttention: true,
      hasInProgress: todayTasks.some((t) => t.inProgress),
      showProgressRing: true,
    };
  }

  // Tier 3 & 4: Live or imminent (<= 15 min) non-declined timed calendar event
  const activeTimedEvents = calendarEvents.filter(
    (ev) => !ev.isAllDay && ev.myResponse !== 'declined'
  );

  const liveEvent = activeTimedEvents.find((ev) => {
    const s = Date.parse(ev.start);
    const e = Date.parse(ev.end);
    return Number.isFinite(s) && Number.isFinite(e) && s <= nowMs && nowMs < e;
  });
  if (liveEvent) {
    const remMins = Math.max(1, Math.ceil((Date.parse(liveEvent.end) - nowMs) / 60_000));
    return {
      tier: 'liveEvent',
      headline: `Now · ${liveEvent.title}`,
      meta: remMins >= 60 ? `${Math.floor(remMins / 60)}h left` : `${remMins}m left`,
      tone: 'accent',
      needsAttention: true,
      hasInProgress: true,
      showProgressRing: false,
    };
  }

  const upcomingEvents = activeTimedEvents
    .filter((ev) => {
      const s = Date.parse(ev.start);
      return Number.isFinite(s) && s > nowMs && s - nowMs <= 15 * 60_000;
    })
    .sort((a, b) => Date.parse(a.start) - Date.parse(b.start));

  if (upcomingEvents.length > 0) {
    const nextEv = upcomingEvents[0];
    const minsUntil = Math.max(1, Math.ceil((Date.parse(nextEv.start) - nowMs) / 60_000));
    return {
      tier: 'upcomingEvent',
      headline: nextEv.title,
      meta: `in ${minsUntil}m`,
      tone: 'amber',
      needsAttention: true,
      hasInProgress: todayTasks.some((t) => t.inProgress),
      showProgressRing: false,
    };
  }

  // Tier 5: Active Working task (`in_progress`) with elapsed timer
  const workingTask = todayTasks.find(
    (t) => t.status !== 'done' && t.status !== 'skipped' && t.inProgress
  );
  if (workingTask) {
    const elapsed =
      workingStartedAtMs !== null
        ? formatElapsedDuration(nowMs - workingStartedAtMs)
        : 'Working';
    return {
      tier: 'working',
      headline: workingTask.title,
      meta: elapsed,
      tone: 'accent',
      needsAttention: false,
      hasInProgress: true,
      showProgressRing: true,
    };
  }

  // Tier 6: Next Ready Today task
  const nextReady = todayTasks.find((t) => t.status !== 'done' && t.status !== 'skipped');
  if (nextReady) {
    return {
      tier: 'nextReady',
      headline: nextReady.title,
      meta: null,
      tone: 'default',
      needsAttention: false,
      hasInProgress: false,
      showProgressRing: true,
    };
  }

  // Tier 7: Late-Night quiet mode (21:00 – 03:59)
  const hour = now.getHours();
  if (hour >= 21 || hour < 4) {
    return {
      tier: 'lateNight',
      headline: 'Quiet evening',
      meta: null,
      tone: 'quiet',
      needsAttention: false,
      hasInProgress: false,
      showProgressRing: doneTodayCount > 0,
    };
  }

  // Tier 8: All done / All clear
  return {
    tier: 'allDone',
    headline: doneTodayCount > 0 ? 'All done' : 'All clear',
    meta: doneTodayCount > 0 ? `${doneTodayCount} done` : null,
    tone: doneTodayCount > 0 ? 'green' : 'quiet',
    needsAttention: false,
    hasInProgress: false,
    showProgressRing: true,
  };
}
