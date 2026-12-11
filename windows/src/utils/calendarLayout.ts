// Exact cascading overlap layout math (Lanes from CalendarView.swift & CalendarModel.place), Free Times slot finder (FreeTimes.swift), and Second Time Zone formatter (SecondTimeZone.swift).
import type {
  CalendarEvent,
  CalendarSpan,
  FreeSlot,
  FreeTimesRange,
  FreeTimesResult,
} from '../types/models';
import { addLocalDays, formatIsoDate, pad2, startOfLocalDay } from './dateParser';

// MARK: - Cascading Overlap Layout (CalendarModel.place + Lanes in CalendarView.swift)

export const LANE_MINIMUM_WIDTH = 56;
/** Per-lane width below which staggered (>=30 min apart) overlapping events cascade instead of splitting into cramped slivers. */
export const LANE_CASCADE_THRESHOLD = 96;
export const LANE_CASCADE_STEP = 16;
export const LANE_CASCADE_GAP_MS = 30 * 60 * 1000;
export const MIN_VISUAL_EVENT_MS = 20 * 60 * 1000;

export interface PlacedCalendarEvent {
  id: string;
  event: CalendarEvent;
  column: number;
  columns: number;
  /** Clipped start timestamp on this day (epoch ms). */
  startMs: number;
  /** Clipped end timestamp on this day (epoch ms, >= startMs + 20m). */
  endMs: number;
}

export interface LaneSlot {
  x: number;
  width: number;
  /** True when a later event lies over an earlier one in a cascade. */
  liesOver: boolean;
  /** Stack order (z-index): later starts sit higher in a cascade. */
  layer: number;
}

export interface PositionedDayEvent extends PlacedCalendarEvent, LaneSlot {
  top: number;
  height: number;
}

/**
 * Splits timed events on a single day into connected overlap runs and assigns greedy columns
 * (exact port of `CalendarModel.place(_:from:to:)`).
 */
export function placeDayEvents(
  events: CalendarEvent[],
  dayStart: Date,
  dayEnd: Date
): PlacedCalendarEvent[] {
  const dayStartMs = dayStart.getTime();
  const dayEndMs = dayEnd.getTime();

  const timed = events
    .filter((e) => !e.isAllDay)
    .map((event) => ({
      event,
      rawStart: Date.parse(event.start),
      rawEnd: Date.parse(event.end),
    }))
    .filter(
      (item) =>
        Number.isFinite(item.rawStart) &&
        Number.isFinite(item.rawEnd) &&
        item.rawStart < dayEndMs &&
        item.rawEnd > dayStartMs
    )
    .sort((a, b) => {
      if (a.rawStart !== b.rawStart) return a.rawStart - b.rawStart;
      if (a.rawEnd !== b.rawEnd) return b.rawEnd - a.rawEnd;
      return a.event.id.localeCompare(b.event.id);
    });

  const out: PlacedCalendarEvent[] = [];
  let run: PlacedCalendarEvent[] = [];
  let columnEnds: number[] = [];
  let runEnd = -Infinity;

  const closeRun = (): void => {
    if (run.length === 0) return;
    const count = Math.max(columnEnds.length, 1);
    for (const item of run) {
      out.push({ ...item, columns: count });
    }
    run = [];
    columnEnds = [];
  };

  for (const item of timed) {
    const startMs = Math.max(item.rawStart, dayStartMs);
    const endMs = Math.max(Math.min(item.rawEnd, dayEndMs), startMs + MIN_VISUAL_EVENT_MS);
    if (startMs >= runEnd) closeRun();
    let col = columnEnds.findIndex((colEnd) => colEnd <= startMs);
    if (col === -1) {
      col = columnEnds.length;
      columnEnds.push(endMs);
    } else {
      columnEnds[col] = endMs;
    }
    run.push({
      id: item.event.id,
      event: item.event,
      column: col,
      columns: 1,
      startMs,
      endMs,
    });
    if (endMs > runEnd) runEnd = endMs;
  }
  closeRun();
  return out;
}

function comparePlacedEarlier(a: PlacedCalendarEvent, b: PlacedCalendarEvent): number {
  if (a.startMs !== b.startMs) return a.startMs - b.startMs;
  if (a.endMs !== b.endMs) return b.endMs - a.endMs;
  return a.id.localeCompare(b.id);
}

function eventsOverlap(a: PlacedCalendarEvent, b: PlacedCalendarEvent): boolean {
  return a.startMs < b.endMs && b.startMs < a.endMs;
}

function isSqueezed(columns: number, columnWidth: number, inset: number): boolean {
  const room = Math.max(columnWidth - 2 * inset, 0);
  return columns > 1 && room / columns - 2 < LANE_MINIMUM_WIDTH;
}

function isCascadeSqueezed(columns: number, columnWidth: number, inset: number): boolean {
  const room = Math.max(columnWidth - 2 * inset, 0);
  return columns > 1 && room / columns < LANE_CASCADE_THRESHOLD;
}

/** Exact port of `Lanes.frame(column:of:in:inset:cascade:)`. */
export function laneFrame(
  column: number,
  columns: number,
  columnWidth: number,
  inset = 2,
  cascade = false
): { x: number; width: number } {
  const room = Math.max(columnWidth - 2 * inset, 0);
  const share = room / Math.max(columns, 1);
  if (cascade && isCascadeSqueezed(columns, columnWidth, inset)) {
    return {
      x: inset + column * LANE_CASCADE_STEP,
      width: Math.max(room - column * LANE_CASCADE_STEP - 2, 12),
    };
  }
  if (!isSqueezed(columns, columnWidth, inset)) {
    return {
      x: inset + column * share,
      width: Math.max(share - 2, 12),
    };
  }
  const each = Math.min(LANE_MINIMUM_WIDTH + 2, room);
  const spread = columns > 1 ? (room - each) / (columns - 1) : 0;
  return {
    x: inset + column * spread,
    width: Math.max(each - 2, 12),
  };
}

function sortedRunCascades(sortedRun: PlacedCalendarEvent[]): boolean {
  for (let i = 0; i < sortedRun.length; i += 1) {
    const one = sortedRun[i];
    for (let j = i + 1; j < sortedRun.length; j += 1) {
      const other = sortedRun[j];
      if (other.startMs >= one.endMs) break;
      if (other.startMs - one.startMs >= LANE_CASCADE_GAP_MS) break;
      if (eventsOverlap(one, other)) return false;
    }
  }
  return true;
}

/**
 * Exact O(K log K) port of `Lanes.slots(for:in:inset:)` from `CalendarView.swift:1000-1055`:
 * - Even share while each event gets >= 56px.
 * - When squeezed (< 56px): runs whose overlapping starts are all >= 30 min apart cascade by 16px
 *   with later starts layered on top; runs with any overlapping pair < 30 min apart stay side-by-side at >= 56px.
 */
export function layoutDaySlots(
  placed: PlacedCalendarEvent[],
  columnWidth: number,
  inset = 2
): Record<string, LaneSlot> {
  if (placed.length === 0) return {};
  const sorted = [...placed].sort(comparePlacedEarlier);
  const result: Record<string, LaneSlot> = {};
  const room = Math.max(columnWidth - 2 * inset, 0);
  const deepest = Math.max(
    Math.floor((room - LANE_MINIMUM_WIDTH - 2) / LANE_CASCADE_STEP),
    0
  );

  const finishRun = (run: PlacedCalendarEvent[]): void => {
    if (run.length === 0) return;
    if (!sortedRunCascades(run)) {
      for (const ev of run) {
        const lane = laneFrame(ev.column, ev.columns, columnWidth, inset, false);
        result[ev.id] = {
          x: lane.x,
          width: lane.width,
          liesOver: false,
          layer: ev.column,
        };
      }
      return;
    }

    const depths = new Array<number>(run.length).fill(0);
    let active: Array<{ startMs: number; endMs: number; depth: number }> = [];
    for (let i = 0; i < run.length; i += 1) {
      const ev = run[i];
      active = active.filter((a) => a.endMs > ev.startMs);
      let d = 0;
      for (const prev of active) {
        if (prev.startMs < ev.endMs && prev.depth + 1 > d) {
          d = prev.depth + 1;
        }
      }
      depths[i] = d;
      active.push({ startMs: ev.startMs, endMs: ev.endMs, depth: d });
    }

    for (let rank = 0; rank < run.length; rank += 1) {
      const ev = run[rank];
      if (isCascadeSqueezed(ev.columns, columnWidth, inset)) {
        const depth = Math.min(depths[rank], deepest);
        const lane = laneFrame(depth, ev.columns, columnWidth, inset, true);
        result[ev.id] = {
          x: lane.x,
          width: lane.width,
          liesOver: depths[rank] > 0,
          layer: rank,
        };
      } else {
        const lane = laneFrame(ev.column, ev.columns, columnWidth, inset, false);
        result[ev.id] = {
          x: lane.x,
          width: lane.width,
          liesOver: false,
          layer: ev.column,
        };
      }
    }
  };

  let currentRun: PlacedCalendarEvent[] = [];
  let runMaxEnd = -Infinity;
  for (const ev of sorted) {
    if (currentRun.length > 0 && ev.startMs >= runMaxEnd) {
      finishRun(currentRun);
      currentRun = [];
      runMaxEnd = -Infinity;
    }
    currentRun.push(ev);
    if (ev.endMs > runMaxEnd) runMaxEnd = ev.endMs;
  }
  finishRun(currentRun);

  return result;
}

/** Computes full x/y/width/height/layer geometry for all timed events on a day column. */
export function computeDayEventLayout(
  events: CalendarEvent[],
  dayDate: Date,
  columnWidth: number,
  options: { hourHeight?: number; inset?: number } = {}
): PositionedDayEvent[] {
  const hourHeight = options.hourHeight ?? 50;
  const inset = options.inset ?? 2;
  const dayStart = startOfLocalDay(dayDate);
  const dayEnd = addLocalDays(dayStart, 1);
  const placed = placeDayEvents(events, dayStart, dayEnd);
  const slots = layoutDaySlots(placed, columnWidth, inset);
  const dayStartMs = dayStart.getTime();

  return placed.map((item) => {
    const slot = slots[item.id] ?? { x: inset, width: Math.max(columnWidth - 2 * inset, 12), liesOver: false, layer: 0 };
    const startHours = (item.startMs - dayStartMs) / 3_600_000;
    const endHours = (item.endMs - dayStartMs) / 3_600_000;
    const top = startHours * hourHeight;
    const height = Math.max((endHours - startHours) * hourHeight - 2, 18);
    return {
      ...item,
      ...slot,
      top,
      height,
    };
  });
}

// MARK: - Second Time Zone Formatter (Sources/WoozyMail/SecondTimeZone.swift)

export interface TimeZonePreset {
  identifier: string;
  city: string;
  code: string;
}

export const SECOND_TIME_ZONE_PRESETS: readonly TimeZonePreset[] = [
  { identifier: 'America/Los_Angeles', city: 'San Francisco', code: 'SF' },
  { identifier: 'America/New_York', city: 'New York', code: 'NYC' },
  { identifier: 'Europe/London', city: 'London', code: 'LON' },
  { identifier: 'Europe/Berlin', city: 'Berlin / Paris', code: 'CET' },
  { identifier: 'Asia/Dubai', city: 'Dubai', code: 'DXB' },
  { identifier: 'Asia/Kolkata', city: 'India', code: 'IST' },
  { identifier: 'Asia/Singapore', city: 'Singapore', code: 'SGP' },
  { identifier: 'Asia/Tokyo', city: 'Tokyo', code: 'TYO' },
  { identifier: 'Australia/Sydney', city: 'Sydney', code: 'SYD' },
  { identifier: 'Pacific/Auckland', city: 'Auckland', code: 'AKL' },
  { identifier: 'UTC', city: 'UTC', code: 'UTC' },
] as const;

export function isValidTimeZone(identifier: string): boolean {
  if (!identifier || identifier === 'off') return false;
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: identifier });
    return true;
  } catch {
    return false;
  }
}

export function getLocalTimeZone(): string {
  try {
    return Intl.DateTimeFormat().resolvedOptions().timeZone || 'UTC';
  } catch {
    return 'UTC';
  }
}

export function secondTimeZoneTitle(pref: string): string {
  if (!pref || pref === 'off') return 'Off';
  const preset = SECOND_TIME_ZONE_PRESETS.find((p) => p.identifier === pref);
  if (preset) return preset.city;
  const parts = pref.split('/');
  return (parts[parts.length - 1] ?? pref).replace(/_/g, ' ');
}

export function secondTimeZoneAbbreviation(timeZone: string, atDate: Date = new Date()): string {
  try {
    const parts = new Intl.DateTimeFormat('en-US', {
      timeZone,
      timeZoneName: 'short',
    }).formatToParts(atDate);
    const tzPart = parts.find((p) => p.type === 'timeZoneName')?.value;
    if (tzPart) return tzPart;
  } catch {
    // Fallback below
  }
  const preset = SECOND_TIME_ZONE_PRESETS.find((p) => p.identifier === timeZone);
  if (preset) return preset.code;
  return secondTimeZoneTitle(timeZone).slice(0, 3).toUpperCase();
}

export function secondTimeZoneShortLabel(timeZone: string, atDate: Date = new Date()): string {
  const preset = SECOND_TIME_ZONE_PRESETS.find((p) => p.identifier === timeZone);
  if (preset) return preset.code;
  const abbr = secondTimeZoneAbbreviation(timeZone, atDate);
  if (abbr && abbr.length <= 5) return abbr;
  return secondTimeZoneTitle(timeZone).slice(0, 3).toUpperCase();
}

function getWallPartsInTimeZone(
  date: Date,
  timeZone: string
): { hour: number; minute: number; weekday: number; day: number; month: number } {
  const fmt = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hour12: false,
    weekday: 'short',
    month: 'numeric',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  });
  const parts = fmt.formatToParts(date);
  const val = (type: string): string => parts.find((p) => p.type === type)?.value ?? '0';
  let hour = Number(val('hour'));
  if (hour === 24) hour = 0;
  const minute = Number(val('minute'));
  const day = Number(val('day'));
  const month = Number(val('month'));
  const wdMap: Record<string, number> = {
    Sun: 0,
    Mon: 1,
    Tue: 2,
    Wed: 3,
    Thu: 4,
    Fri: 5,
    Sat: 6,
  };
  const weekday = wdMap[val('weekday')] ?? 0;
  return { hour, minute, weekday, day, month };
}

/**
 * Formats the wall-clock label in `secondTimeZone` corresponding to `localHour:00` on `day`.
 * Preserves half-hour/45-min offsets (e.g. Asia/Kolkata `+05:30` -> `"9:30am"` / `"09:30"`).
 */
export function formatSecondTimeZoneHour(
  localHour: number,
  day: Date,
  secondTimeZone: string,
  clock: 'twelveHour' | 'twentyFourHour' = 'twelveHour'
): string {
  if (!isValidTimeZone(secondTimeZone)) return '';
  const instant = new Date(
    day.getFullYear(),
    day.getMonth(),
    day.getDate(),
    localHour,
    0,
    0,
    0
  );
  const { hour, minute } = getWallPartsInTimeZone(instant, secondTimeZone);
  if (clock === 'twentyFourHour') {
    return `${pad2(hour)}:${pad2(minute)}`;
  }
  const mer = hour < 12 ? 'am' : 'pm';
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  return minute === 0 ? `${h12} ${mer}` : `${h12}:${pad2(minute)} ${mer}`;
}

// MARK: - Free Times Slot Finder (Sources/WoozyMail/FreeTimes.swift)

export type WeekStartDay = 'monday' | 'sunday' | 'saturday';

export function firstDayOfWeek(date: Date, weekStart: WeekStartDay = 'monday'): Date {
  const day = startOfLocalDay(date);
  const jsDow = day.getDay(); // 0=Sun..6=Sat
  const startDow = weekStart === 'sunday' ? 0 : weekStart === 'saturday' ? 6 : 1;
  const diff = (jsDow - startDow + 7) % 7;
  return addLocalDays(day, -diff);
}

/** Exact port of `FreeTimes.days(for:now:weekStart:includeWeekends:)`. */
export function getFreeTimesDays(
  choice: FreeTimesRange,
  now: Date = new Date(),
  options: { weekStart?: WeekStartDay; includeWeekends?: boolean } = {}
): Date[] {
  const weekStart = options.weekStart ?? 'monday';
  const includeWeekends = options.includeWeekends ?? false;
  const today = startOfLocalDay(now);
  const isWeekend = (d: Date): boolean => d.getDay() === 0 || d.getDay() === 6;

  switch (choice) {
    case 'todayAndTomorrow':
      return [today, addLocalDays(today, 1)];

    case 'nextThreeWorkdays': {
      const out: Date[] = [];
      let offset = 0;
      while (out.length < 3 && offset < 14) {
        const candidate = addLocalDays(today, offset);
        if (!isWeekend(candidate)) out.push(candidate);
        offset += 1;
      }
      return out;
    }

    case 'thisWeek': {
      const weekStartDay = firstDayOfWeek(today, weekStart);
      const spanDays = includeWeekends ? 7 : 5;
      const out: Date[] = [];
      for (let offset = 0; offset < spanDays; offset += 1) {
        const candidate = addLocalDays(weekStartDay, offset);
        if (candidate.getTime() >= today.getTime() && (includeWeekends || !isWeekend(candidate))) {
          out.push(candidate);
        }
      }
      if (out.length === 0) {
        return getFreeTimesDays('nextWeek', now, options);
      }
      return out;
    }

    case 'nextWeek': {
      const weekStartDay = firstDayOfWeek(today, weekStart);
      const nextWeekStart = addLocalDays(weekStartDay, 7);
      const out: Date[] = [];
      for (let offset = 0; offset < 7; offset += 1) {
        const candidate = addLocalDays(nextWeekStart, offset);
        if (includeWeekends || !isWeekend(candidate)) {
          out.push(candidate);
        }
      }
      return out;
    }
  }
}

function roundUpQuarterHour(date: Date): Date {
  const stepMs = 15 * 60 * 1000;
  return new Date(Math.ceil(date.getTime() / stepMs) * stepMs);
}

const SHORT_WD = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
const SHORT_MO = [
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

function format12hPiece(hour: number, minute: number, includeMeridiem: boolean): string {
  const h = hour % 12 === 0 ? 12 : hour % 12;
  const m = minute === 0 ? '' : `:${pad2(minute)}`;
  const suffix = includeMeridiem ? (hour < 12 ? 'am' : 'pm') : '';
  return `${h}${m}${suffix}`;
}

function formatSlotRangeInZone(
  start: Date,
  end: Date,
  timeZone: string,
  clock: 'twelveHour' | 'twentyFourHour'
): string {
  const s = getWallPartsInTimeZone(start, timeZone);
  const e = getWallPartsInTimeZone(end, timeZone);
  if (clock === 'twentyFourHour') {
    return `${pad2(s.hour)}:${pad2(s.minute)}–${pad2(e.hour)}:${pad2(e.minute)}`;
  }
  const sMer = s.hour < 12 ? 'am' : 'pm';
  const eMer = e.hour < 12 ? 'am' : 'pm';
  const startText = format12hPiece(s.hour, s.minute, sMer !== eMer);
  const endText = format12hPiece(e.hour, e.minute, true);
  return `${startText}–${endText}`;
}

export interface ComputeFreeTimesOptions {
  range?: FreeTimesRange;
  now?: Date;
  workStartHour?: number;
  workEndHour?: number;
  workEndMinute?: number;
  bufferMinutes?: number;
  minimumMinutes?: number;
  weekStart?: WeekStartDay;
  includeWeekends?: boolean;
  localTimeZone?: string;
  secondTimeZone?: string | null;
  clock?: 'twelveHour' | 'twentyFourHour';
}

/**
 * Exact port of `FreeTimes.compute` + `FreeTimes.format` (`Sources/WoozyMail/FreeTimes.swift`).
 * Ignores free (`isFree`) and declined events, respects all-day busy blocks, adds buffer around busy meetings,
 * and returns structured `FreeSlot[]` plus clean formatted availability copy.
 */
export function computeFreeTimes(
  events: CalendarEvent[],
  options: ComputeFreeTimesOptions = {}
): FreeTimesResult {
  const range = options.range ?? 'nextThreeWorkdays';
  const now = options.now ?? new Date();
  const workStartHour = options.workStartHour ?? 9;
  const workEndHour = options.workEndHour ?? 17;
  const workEndMinute = options.workEndMinute ?? 30;
  const bufferMs = Math.max(0, options.bufferMinutes ?? 15) * 60_000;
  const minDurationMs = Math.max(5, options.minimumMinutes ?? 30) * 60_000;
  const localZone = options.localTimeZone || getLocalTimeZone();
  const rawSecond =
    options.secondTimeZone && options.secondTimeZone !== 'off' && isValidTimeZone(options.secondTimeZone)
      ? options.secondTimeZone
      : null;
  const activeSecond = rawSecond && rawSecond !== localZone ? rawSecond : null;
  const clock = options.clock ?? 'twelveHour';

  const days = getFreeTimesDays(range, now, {
    weekStart: options.weekStart ?? 'monday',
    includeWeekends: options.includeWeekends ?? false,
  });

  const todayMs = startOfLocalDay(now).getTime();
  const earliestTodayMs = roundUpQuarterHour(new Date(now.getTime() + 15 * 60_000)).getTime();

  const blocking = events
    .filter((e) => !e.isFree && e.myResponse !== 'declined')
    .map((e) => ({
      event: e,
      startMs: Date.parse(e.start),
      endMs: Date.parse(e.end),
    }))
    .filter((e) => Number.isFinite(e.startMs) && Number.isFinite(e.endMs));

  const dayGroups: Array<{ day: Date; dayIso: string; slots: Array<{ start: Date; end: Date }> }> = [];
  const flatSlots: FreeSlot[] = [];

  for (const day of days) {
    const dayStart = startOfLocalDay(day);
    const dayStartMs = dayStart.getTime();
    const nextDayMs = addLocalDays(dayStart, 1).getTime();

    const blockedAllDay = blocking.some(
      (b) => b.event.isAllDay && b.startMs < nextDayMs && b.endMs > dayStartMs
    );
    if (blockedAllDay) continue;

    let windowStartMs = new Date(
      dayStart.getFullYear(),
      dayStart.getMonth(),
      dayStart.getDate(),
      workStartHour,
      0,
      0,
      0
    ).getTime();
    const windowEndMs = new Date(
      dayStart.getFullYear(),
      dayStart.getMonth(),
      dayStart.getDate(),
      workEndHour,
      workEndMinute,
      0,
      0
    ).getTime();

    if (windowEndMs <= windowStartMs) continue;
    if (dayStartMs === todayMs) {
      windowStartMs = Math.max(windowStartMs, earliestTodayMs);
      if (windowStartMs >= windowEndMs) continue;
    }

    const busy: Array<[number, number]> = [];
    for (const b of blocking) {
      if (b.event.isAllDay) continue;
      const s = Math.max(windowStartMs, b.startMs - bufferMs);
      const e = Math.min(windowEndMs, b.endMs + bufferMs);
      if (e > s) busy.push([s, e]);
    }
    busy.sort((a, b) => a[0] - b[0]);

    const merged: Array<[number, number]> = [];
    for (const iv of busy) {
      const last = merged[merged.length - 1];
      if (last && iv[0] <= last[1]) {
        last[1] = Math.max(last[1], iv[1]);
      } else {
        merged.push([iv[0], iv[1]]);
      }
    }

    const daySlots: Array<{ start: Date; end: Date }> = [];
    let cursor = windowStartMs;
    for (const [bStart, bEnd] of merged) {
      if (bStart > cursor && bStart - cursor >= minDurationMs) {
        daySlots.push({ start: new Date(cursor), end: new Date(bStart) });
      }
      cursor = Math.max(cursor, bEnd);
    }
    if (windowEndMs > cursor && windowEndMs - cursor >= minDurationMs) {
      daySlots.push({ start: new Date(cursor), end: new Date(windowEndMs) });
    }

    if (daySlots.length > 0) {
      const dayIso = formatIsoDate(dayStart);
      dayGroups.push({ day: dayStart, dayIso, slots: daySlots });
      for (const s of daySlots) {
        flatSlots.push({
          start: s.start.toISOString(),
          end: s.end.toISOString(),
          day: dayIso,
        });
      }
    }
  }

  if (dayGroups.length === 0) {
    return {
      outcome: 'noneOpen',
      slots: [],
      formattedText: null,
      secondTimeZone: activeSecond,
    };
  }

  const refDate = dayGroups[0].day;
  const localAbbr = secondTimeZoneAbbreviation(localZone, refDate);
  const lines: string[] = [];
  if (activeSecond) {
    const secondAbbr = secondTimeZoneAbbreviation(activeSecond, refDate);
    lines.push(`I'm free (${localAbbr} / ${secondAbbr}):`);
  } else {
    lines.push(`I'm free (${localAbbr}):`);
  }

  for (const group of dayGroups) {
    const dayLabel = `${SHORT_WD[group.day.getDay()]} ${group.day.getDate()} ${SHORT_MO[group.day.getMonth()]}`;
    const slotStrings = group.slots.map((slot) => {
      const localRange = formatSlotRangeInZone(slot.start, slot.end, localZone, clock);
      if (activeSecond) {
        const otherRange = formatSlotRangeInZone(slot.start, slot.end, activeSecond, clock);
        const otherAbbr = secondTimeZoneAbbreviation(activeSecond, slot.start);
        return `${localRange} ${localAbbr} (${otherRange} ${otherAbbr})`;
      }
      return localRange;
    });
    lines.push(`- ${dayLabel}: ${slotStrings.join(', ')}`);
  }

  return {
    outcome: 'ready',
    slots: flatSlots,
    formattedText: lines.join('\n'),
    secondTimeZone: activeSecond,
  };
}

// MARK: - Span Navigation Helpers

export function getSpanDays(
  anchor: Date,
  span: CalendarSpan,
  options: { weekStart?: WeekStartDay; showsWeekends?: boolean } = {}
): Date[] {
  const day = startOfLocalDay(anchor);
  const weekStart = options.weekStart ?? 'monday';
  const showsWeekends = options.showsWeekends ?? true;

  switch (span) {
    case 'day':
      return [day];
    case 'threeDay':
      return [day, addLocalDays(day, 1), addLocalDays(day, 2)];
    case 'week': {
      const start = firstDayOfWeek(day, weekStart);
      const count = showsWeekends ? 7 : 5;
      return Array.from({ length: count }, (_, i) => addLocalDays(start, i));
    }
    case 'month': {
      const firstOfMonth = new Date(day.getFullYear(), day.getMonth(), 1);
      const gridStart = firstDayOfWeek(firstOfMonth, weekStart);
      return Array.from({ length: 42 }, (_, i) => addLocalDays(gridStart, i));
    }
  }
}

export function stepCalendarAnchor(
  anchor: Date,
  span: CalendarSpan,
  direction: 1 | -1
): Date {
  const day = startOfLocalDay(anchor);
  switch (span) {
    case 'day':
      return addLocalDays(day, direction);
    case 'threeDay':
      return addLocalDays(day, direction * 3);
    case 'week':
      return addLocalDays(day, direction * 7);
    case 'month':
      return new Date(day.getFullYear(), day.getMonth() + direction, 1);
  }
}
