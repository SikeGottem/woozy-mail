// Shared Calendar helpers: theme-aware event styling (Classic/Noir/Riso/Neubrutal), smart PopoverPlacement, clock/date formatting, and safe URL handling.
import type { CSSProperties } from 'react';
import {
  calendarMark,
  eventBlock,
  eventEdge,
  eventLookTint,
  eventRingWidth,
  eventStands,
  eventTint,
  loudFill,
  parseHex,
  printingBlockInk,
  rgba,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import type { MailInk, RGBA } from '../../theme/types';
import { STROKE } from '../../theme/types';
import type {
  CalendarEvent,
  CalendarItem,
  CalendarReminder,
  CalendarRepeatRule,
  CalendarSpan,
  FreeSlot,
  FreeTimesRange,
  FreeTimesResult,
  Preferences,
  SeriesScope,
} from '../../types/models';
import {
  firstDayOfWeek,
  getLocalTimeZone,
  getSpanDays,
  isValidTimeZone,
  secondTimeZoneAbbreviation,
  type WeekStartDay,
} from '../../utils/calendarLayout';
import {
  addLocalDays,
  formatClock24ToLabel,
  formatIsoDate,
  pad2,
  parseCalendarQuickAdd,
  parseIsoDate,
  resolveCalendarQuickAdd,
  startOfLocalDay,
  type ParsedCalendarQuickAdd,
  type ResolvedCalendarQuickAdd,
} from '../../utils/dateParser';

// MARK: - Constants & Shared Types

export const HOUR_HEIGHT = 40;
export const PRIMARY_GUTTER_WIDTH = 78;
export const SECOND_GUTTER_WIDTH = 46;
export const ALL_DAY_ROW_HEIGHT = 24;
/** The hour labels' distance from the first day's line. */
export const GUTTER_GAP = 12;
export const EVENT_CARD_WIDTH = 364;
export const EVENT_CARD_LABEL_WIDTH = 52;
export const CALENDAR_TASK_DND_MIME = 'application/x-woozy-task';

export const SHORT_WEEKDAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;
export const LONG_WEEKDAYS = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
] as const;
export const SHORT_MONTHS = [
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
export const LONG_MONTHS = [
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

export const REPEAT_OPTIONS: ReadonlyArray<{ value: CalendarRepeatRule; label: string }> = [
  { value: 'daily', label: 'Every day' },
  { value: 'weekdays', label: 'Every weekday' },
  { value: 'weekly', label: 'Every week' },
  { value: 'fortnightly', label: 'Every 2 weeks' },
  { value: 'monthly', label: 'Every month' },
  { value: 'yearly', label: 'Every year' },
];

export const REMINDER_OPTIONS: ReadonlyArray<{ value: CalendarReminder; label: string }> = [
  { value: 'tenMinutes', label: '10 min before' },
  { value: 'thirtyMinutes', label: '30 min before' },
  { value: 'hour', label: '1 hour before' },
  { value: 'day', label: '1 day before' },
];

export interface RectBox {
  readonly left: number;
  readonly top: number;
  readonly width: number;
  readonly height: number;
}

export type PlacementEdge = 'trailing' | 'leading' | 'below' | 'above';

export interface PlacementResult {
  readonly x: number;
  readonly y: number;
  readonly edge: PlacementEdge;
  readonly maxHeight: number;
}

export interface TaskDragPayload {
  readonly taskId: number;
  readonly title: string;
  readonly estimatedMinutes: number | null;
}

// MARK: - Smart Popover Placement (PopoverPlacement.swift:51-93)

/**
 * Places a floating card beside `target` (trailing -> leading -> below -> above),
 * clamped inside `container` (which starts below the day header row so headers are never covered).
 */
export function placeCardBeside(
  target: RectBox | null,
  container: RectBox,
  cardSize: { readonly width: number; readonly height: number },
  gap = 8,
  margin = 12
): PlacementResult {
  const minX = container.left + margin;
  const maxX = Math.max(minX, container.left + container.width - margin - cardSize.width);
  const minY = container.top + margin;
  const maxHeight = Math.max(200, container.height - margin * 2);
  const clampedHeight = Math.min(cardSize.height, maxHeight);
  const maxY = Math.max(minY, container.top + container.height - margin - clampedHeight);

  if (!target) {
    return {
      x: maxX,
      y: minY,
      edge: 'trailing',
      maxHeight,
    };
  }

  const targetRight = target.left + target.width;
  const targetBottom = target.top + target.height;
  const targetMidX = target.left + target.width / 2;

  const right = targetRight + gap;
  const left = target.left - gap - cardSize.width;

  if (right <= container.left + container.width - margin - cardSize.width) {
    const y = Math.max(minY, Math.min(target.top, maxY));
    return { x: Math.max(minX, right), y, edge: 'trailing', maxHeight };
  }
  if (left >= minX) {
    const y = Math.max(minY, Math.min(target.top, maxY));
    return { x: Math.min(maxX, left), y, edge: 'leading', maxHeight };
  }

  const centeredX = Math.max(minX, Math.min(targetMidX - cardSize.width / 2, maxX));
  const belowY = targetBottom + gap;
  if (belowY <= maxY) {
    return { x: centeredX, y: Math.max(minY, belowY), edge: 'below', maxHeight };
  }
  const aboveY = target.top - gap - clampedHeight;
  if (aboveY >= minY) {
    return { x: centeredX, y: Math.min(maxY, aboveY), edge: 'above', maxHeight };
  }

  const fallbackY = Math.max(minY, Math.min(target.top, maxY));
  return { x: maxX, y: fallbackY, edge: 'trailing', maxHeight };
}

// MARK: - Date, Weekday & Clock Formatting

export function getWeekdayOrder(weekStart: WeekStartDay): number[] {
  const first = weekStart === 'sunday' ? 0 : weekStart === 'saturday' ? 6 : 1;
  return Array.from({ length: 7 }, (_, i) => (first + i) % 7);
}

export function getWeekdayInitials(weekStart: WeekStartDay): string[] {
  const initials = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
  return getWeekdayOrder(weekStart).map((d) => initials[d]);
}

export function getWeekdayShortNames(weekStart: WeekStartDay): string[] {
  return getWeekdayOrder(weekStart).map((d) => SHORT_WEEKDAYS[d]);
}

export function isSameLocalDay(a: Date, b: Date): boolean {
  return (
    a.getFullYear() === b.getFullYear() &&
    a.getMonth() === b.getMonth() &&
    a.getDate() === b.getDate()
  );
}

export function formatClock(
  date: Date,
  clock: Preferences['clock'] = 'twelveHour',
  options: { compact?: boolean; uppercase?: boolean } = {}
): string {
  const h = date.getHours();
  const m = date.getMinutes();
  if (clock === 'twentyFourHour') {
    return `${pad2(h)}:${pad2(m)}`;
  }
  const h12 = h % 12 === 0 ? 12 : h % 12;
  const mer = h < 12 ? (options.uppercase ? 'AM' : 'am') : options.uppercase ? 'PM' : 'pm';
  if (options.compact && m === 0) {
    return `${h12} ${mer}`;
  }
  if (m === 0 && !options.uppercase) {
    return `${h12} ${mer}`;
  }
  return `${h12}:${pad2(m)} ${mer}`;
}

export function formatHourLabel(hour: number, clock: Preferences['clock'] = 'twelveHour'): string {
  if (hour === 0) return '';
  if (clock === 'twentyFourHour') return `${pad2(hour)}:00`;
  const h12 = hour % 12 === 0 ? 12 : hour % 12;
  const mer = hour < 12 ? 'am' : 'pm';
  return `${h12} ${mer}`;
}

export function formatShortTimeRange(
  start: Date,
  end: Date,
  clock: Preferences['clock'] = 'twelveHour'
): string {
  if (clock === 'twentyFourHour') {
    return `${pad2(start.getHours())}:${pad2(start.getMinutes())} – ${pad2(end.getHours())}:${pad2(end.getMinutes())}`;
  }
  const bits = (d: Date): { text: string; mer: 'am' | 'pm' } => {
    const h = d.getHours();
    const m = d.getMinutes();
    const h12 = h % 12 === 0 ? 12 : h % 12;
    return {
      text: m === 0 ? String(h12) : `${h12}:${pad2(m)}`,
      mer: h < 12 ? 'am' : 'pm',
    };
  };
  const a = bits(start);
  const b = bits(end);
  return a.mer === b.mer
    ? `${a.text} – ${b.text} ${b.mer}`
    : `${a.text} ${a.mer} – ${b.text} ${b.mer}`;
}

/** The same with "to" for the dash: "4 to 5:30 pm". */
export function formatSpokenTimeRange(start: Date, end: Date, clock: Preferences['clock'] = 'twelveHour'): string {
  return formatShortTimeRange(start, end, clock).replace(' – ', ' to ');
}

export function formatDayMonth(date: Date, now: Date = new Date()): string {
  const base = `${date.getDate()} ${SHORT_MONTHS[date.getMonth()]}`;
  return date.getFullYear() === now.getFullYear() ? base : `${base} ${date.getFullYear()}`;
}

export function formatDayWell(date: Date, now: Date = new Date()): string {
  if (date.getFullYear() !== now.getFullYear()) {
    return `${date.getDate()} ${SHORT_MONTHS[date.getMonth()]} ${date.getFullYear()}`;
  }
  return `${SHORT_WEEKDAYS[date.getDay()]} ${date.getDate()} ${SHORT_MONTHS[date.getMonth()]}`;
}

export function formatEventTimeWords(
  event: CalendarEvent,
  now: Date = new Date(),
  clock: Preferences['clock'] = 'twelveHour'
): string {
  const start = new Date(event.start);
  const end = new Date(event.end);
  if (!Number.isFinite(start.getTime())) return '';
  const dayWords = (d: Date): string => `${LONG_WEEKDAYS[d.getDay()]} ${formatDayMonth(d, now)}`;
  if (event.isAllDay) {
    const { firstDay, lastDay } = getAllDaySpanDays(event);
    if (lastDay.getTime() > firstDay.getTime()) {
      return `${dayWords(firstDay)} to ${dayWords(lastDay)}`;
    }
    return `${dayWords(firstDay)}, all day`;
  }
  if (
    isSameLocalDay(start, end) ||
    (end.getHours() === 0 && end.getMinutes() === 0 && addLocalDays(startOfLocalDay(start), 1).getTime() === startOfLocalDay(end).getTime())
  ) {
    return `${dayWords(start)}, ${formatClock(start, clock)} to ${formatClock(end, clock)}`;
  }
  return `${dayWords(start)}, ${formatClock(start, clock)} to ${dayWords(end)}, ${formatClock(end, clock)}`;
}

/** Returns the exact days shown for a calendar span, strictly honoring both `weekStart` and `showsWeekends`. */
export function getVisibleSpanDays(
  anchorDate: Date,
  span: CalendarSpan,
  options: { weekStart: WeekStartDay; showsWeekends: boolean }
): Date[] {
  if (span === 'week' && !options.showsWeekends) {
    const fullWeek = getSpanDays(anchorDate, 'week', {
      weekStart: options.weekStart,
      showsWeekends: true,
    });
    return fullWeek.filter((d) => d.getDay() !== 0 && d.getDay() !== 6);
  }
  return getSpanDays(anchorDate, span, options);
}

export function formatPeriodTitle(
  anchorDate: Date,
  span: CalendarSpan,
  options: { weekStart: WeekStartDay; showsWeekends: boolean; now?: Date }
): string {
  const now = options.now ?? new Date();
  const yearSuffix = (d: Date): string =>
    d.getFullYear() === now.getFullYear() ? '' : ` ${d.getFullYear()}`;

  if (span === 'month') {
    return `${LONG_MONTHS[anchorDate.getMonth()]}${yearSuffix(anchorDate)}`;
  }
  if (span === 'day') {
    return `${SHORT_WEEKDAYS[anchorDate.getDay()]} ${anchorDate.getDate()} ${SHORT_MONTHS[anchorDate.getMonth()]}${yearSuffix(anchorDate)}`;
  }
  const days = getVisibleSpanDays(anchorDate, span, {
    weekStart: options.weekStart,
    showsWeekends: options.showsWeekends,
  });
  const first = days[0] ?? anchorDate;
  const last = days[days.length - 1] ?? anchorDate;
  if (first.getMonth() === last.getMonth() && first.getFullYear() === last.getFullYear()) {
    return `${first.getDate()} – ${last.getDate()} ${SHORT_MONTHS[first.getMonth()]}${yearSuffix(first)}`;
  }
  return `${first.getDate()} ${SHORT_MONTHS[first.getMonth()]} – ${last.getDate()} ${SHORT_MONTHS[last.getMonth()]}${yearSuffix(last)}`;
}

export function formatMonthHeading(monthDate: Date, now: Date = new Date()): string {
  const name = LONG_MONTHS[monthDate.getMonth()];
  return monthDate.getFullYear() === now.getFullYear()
    ? name
    : `${name} ${monthDate.getFullYear()}`;
}

export function spanNoun(span: CalendarSpan): string {
  switch (span) {
    case 'day':
      return 'day';
    case 'threeDay':
      return '3 days';
    case 'week':
      return 'week';
    case 'month':
      return 'month';
  }
}

export function isAnchorShowingToday(
  anchorDate: Date,
  span: CalendarSpan,
  options: { weekStart: WeekStartDay; showsWeekends: boolean; now?: Date }
): boolean {
  const today = startOfLocalDay(options.now ?? new Date());
  if (span === 'month') {
    return (
      anchorDate.getFullYear() === today.getFullYear() &&
      anchorDate.getMonth() === today.getMonth()
    );
  }
  if (span === 'week') {
    const anchorWeekStart = firstDayOfWeek(anchorDate, options.weekStart);
    const todayWeekStart = firstDayOfWeek(today, options.weekStart);
    return isSameLocalDay(anchorWeekStart, todayWeekStart);
  }
  const days = getVisibleSpanDays(anchorDate, span, {
    weekStart: options.weekStart,
    showsWeekends: options.showsWeekends,
  });
  return days.some((d) => isSameLocalDay(d, today));
}

export function formatDurationWords(minutes: number): string {
  const clamped = Math.max(0, Math.round(minutes));
  if (clamped < 60) return `${clamped} min`;
  const h = Math.floor(clamped / 60);
  const m = clamped % 60;
  return m === 0 ? `${h} h` : `${h} h ${m} min`;
}

// MARK: - Typed Clock Input Parser (Words.parseClock in EventFormCard)

/**
 * Parses typed clock strings ("3pm", "3:30 pm", "15:30", "noon", "midnight", "9", "3").
 * Bare hours without am/pm resolve to the next occurrence after `nearHour` (default daytime 7am-6pm).
 */
export function parseTypedClockInput(
  raw: string,
  near?: { hour: number; minute: number }
): { hour: number; minute: number } | null {
  const text = raw.trim().toLowerCase().replace(/\s+/g, '');
  if (!text) return null;
  if (text === 'noon' || text === 'midday') return { hour: 12, minute: 0 };
  if (text === 'midnight') return { hour: 0, minute: 0 };

  const m = /^(\d{1,2})(?:[:.](\d{2}))?(am|pm|a|p)?$/.exec(text);
  if (!m) return null;
  const hRaw = Number(m[1]);
  const minute = m[2] ? Number(m[2]) : 0;
  const mer = m[3] ? (m[3].startsWith('p') ? 'pm' : 'am') : null;
  if (minute < 0 || minute > 59) return null;

  if (mer) {
    if (hRaw < 1 || hRaw > 12) return null;
    const h24 = (hRaw % 12) + (mer === 'pm' ? 12 : 0);
    return { hour: h24, minute };
  }

  if (hRaw < 0 || hRaw > 23) return null;
  // Explicit 24-hour clock (0, 13..23, or leading zero like 08:30)
  if (hRaw === 0 || hRaw > 12 || m[1].startsWith('0')) {
    return { hour: hRaw, minute };
  }

  // Bare 1..12 without am/pm: pick nearest >= near, else daytime heuristic (7..11 am, 12..6 pm)
  if (near) {
    const nearTotal = near.hour * 60 + near.minute;
    const amHour = hRaw % 12;
    const pmHour = amHour + 12;
    const amTotal = amHour * 60 + minute;
    const pmTotal = pmHour * 60 + minute;
    if (amTotal > nearTotal) return { hour: amHour, minute };
    if (pmTotal > nearTotal) return { hour: pmHour, minute };
    return { hour: amHour, minute };
  }

  const daytimeHour = hRaw >= 7 && hRaw <= 11 ? hRaw : (hRaw % 12) + 12;
  return { hour: daytimeHour, minute };
}

// MARK: - All-Day Event Span Helpers

export function getAllDaySpanDays(event: Pick<CalendarEvent, 'start' | 'end'>): {
  firstDay: Date;
  lastDay: Date;
  exclusiveEndDay: Date;
} {
  const startRaw = new Date(event.start);
  const endRaw = new Date(event.end);
  const firstDay = startOfLocalDay(Number.isFinite(startRaw.getTime()) ? startRaw : new Date());
  if (!Number.isFinite(endRaw.getTime()) || endRaw.getTime() <= firstDay.getTime()) {
    return {
      firstDay,
      lastDay: firstDay,
      exclusiveEndDay: addLocalDays(firstDay, 1),
    };
  }
  const endDayStart = startOfLocalDay(endRaw);
  const isExactMidnight =
    endRaw.getHours() === 0 &&
    endRaw.getMinutes() === 0 &&
    endRaw.getSeconds() === 0 &&
    endRaw.getMilliseconds() === 0;
  if (isExactMidnight && endDayStart.getTime() > firstDay.getTime()) {
    return {
      firstDay,
      lastDay: addLocalDays(endDayStart, -1),
      exclusiveEndDay: endDayStart,
    };
  }
  return {
    firstDay,
    lastDay: endDayStart,
    exclusiveEndDay: addLocalDays(endDayStart, 1),
  };
}

export function allDayEventCoversDay(event: CalendarEvent, day: Date): boolean {
  if (!event.isAllDay) return false;
  const d = startOfLocalDay(day).getTime();
  const { firstDay, exclusiveEndDay } = getAllDaySpanDays(event);
  return d >= firstDay.getTime() && d < exclusiveEndDay.getTime();
}

export function eventOccursOnDay(event: CalendarEvent, day: Date): boolean {
  if (event.isAllDay) return allDayEventCoversDay(event, day);
  const dayStart = startOfLocalDay(day).getTime();
  const dayEnd = addLocalDays(startOfLocalDay(day), 1).getTime();
  const s = Date.parse(event.start);
  const e = Date.parse(event.end);
  return Number.isFinite(s) && Number.isFinite(e) && s < dayEnd && e > dayStart;
}

export function getAllDayRunEnds(
  firstDay: Date,
  exclusiveEndDay: Date,
  day: Date,
  firstShownDay: Date | undefined
): { openLeading: boolean; openTrailing: boolean; showTitle: boolean } {
  const dayStart = startOfLocalDay(day).getTime();
  const nextDay = addLocalDays(startOfLocalDay(day), 1).getTime();
  const openLeading = firstDay.getTime() < dayStart;
  const openTrailing = exclusiveEndDay.getTime() > nextDay;
  const isFirstShown = firstShownDay !== undefined && isSameLocalDay(day, firstShownDay);
  return {
    openLeading,
    openTrailing,
    showTitle: !openLeading || isFirstShown,
  };
}

// MARK: - Calendar & Event Ownership / Styling (ThemeStyle.swift + CalendarView.swift)

export function getCalendarForEvent(
  event: Pick<CalendarEvent, 'calendarId'>,
  calendars: readonly CalendarItem[]
): CalendarItem | undefined {
  return calendars.find((c) => c.id === event.calendarId);
}

export function getCalendarColorRgba(
  calendarId: string,
  calendars: readonly CalendarItem[],
  fallbackHex = '#3B82F6'
): RGBA {
  const cal = calendars.find((c) => c.id === calendarId);
  return parseHex(cal?.colorHex) ?? parseHex(fallbackHex) ?? rgba(0.23, 0.51, 0.96, 1);
}

/** True only when the user's calendar is editable AND no external guests are attached. */
export function canEditEvent(
  event: CalendarEvent,
  calendars: readonly CalendarItem[]
): boolean {
  const cal = getCalendarForEvent(event, calendars);
  const calEditable = cal ? cal.canEdit : true;
  return event.canChange && calEditable && event.guestCount === 0;
}

export interface EventLookSpec {
  readonly fill: number;
  readonly dashed: boolean;
  readonly struck: boolean;
  readonly spoken: string | null;
}

export function computeEventLook(
  event: CalendarEvent,
  dark: boolean,
  past: boolean
): EventLookSpec {
  const base = eventLookTint(dark) * (past ? 0.5 : 1);
  switch (event.myResponse) {
    case 'needsAction':
      return { fill: base * 0.45, dashed: true, struck: false, spoken: 'not answered' };
    case 'tentative':
      return { fill: base * 0.45, dashed: true, struck: false, spoken: 'maybe' };
    case 'declined':
      return { fill: base * 0.35, dashed: false, struck: true, spoken: 'declined' };
    default:
      if (event.isFree) {
        return { fill: base * 0.5, dashed: false, struck: false, spoken: 'free' };
      }
      return { fill: base, dashed: false, struck: false, spoken: null };
  }
}

export interface ResolvedEventFaceStyle {
  readonly containerStyle: CSSProperties;
  readonly titleColor: string;
  readonly metaColor: string;
  readonly dotColor: string;
  readonly isRuledLeadingBar: boolean;
  readonly leadingBarColor: string;
  readonly look: EventLookSpec;
}

/**
 * Computes exact CSS presentation for a timed event block or all-day chip across all 20 themes:
 * - Classic/Glass/Minimal: calendar color tint over paper, dashed border for unanswered/maybe.
 * - Noir / Ruled (`cards === 'ruled'`): transparent over paper, hairline rule outline, 2px colored leading bar.
 * - Riso (`eventInks !== null`): exact 2-ink duotone solid/screen print fills & knocked-out/overprint text colors.
 * - Neubrutal (`loud !== null`): saturated loudFill block, black words, hard shadow when standing, dashed outline when unanswered!
 */
export function resolveEventFaceStyle(params: {
  ink: MailInk;
  event: CalendarEvent;
  color: RGBA;
  past: boolean;
  open: boolean;
  hovering: boolean;
  cascaded?: boolean;
  radiusCss?: string;
}): ResolvedEventFaceStyle {
  const { ink: pageInk, event, color, past, open, hovering, cascaded = false } = params;
  const baseLook = computeEventLook(event, pageInk.isDark, past);
  const fullTint = eventLookTint(pageInk.isDark);
  const printed = eventBlock(pageInk, color, baseLook.fill / fullTint);
  const activeInk = printingBlockInk(pageInk, printed);
  const look =
    activeInk.isDark === pageInk.isDark
      ? baseLook
      : computeEventLook(event, activeInk.isDark, past);

  const isLoud = activeInk.style.loud !== null;
  const isRuled = activeInk.style.cards === 'ruled';
  const outline = activeInk.style.outline;
  const hard = activeInk.style.hardShadow;

  const markColor =
    printed && printed.edge.a > 0.001
      ? printed.edge
      : printed
        ? printed.words
        : color;

  const share = look.fill * (hovering ? 1.3 : 1);

  // Background color
  let backgroundColor: string;
  if (printed) {
    backgroundColor = rgbaToCss(
      hovering ? withAlpha(printed.colour, Math.min(1, printed.colour.a)) : printed.colour
    );
  } else if (isLoud) {
    backgroundColor = rgbaToCss(loudFill(activeInk, color));
  } else if (isRuled) {
    backgroundColor = rgbaToCss(hovering ? pageInk.hover : pageInk.paper);
  } else {
    // Translucent calendar tint over opaque paper so cascaded blocks never bleed through!
    const tintCss = rgbaToCss(eventTint(activeInk, color, share));
    backgroundColor = `linear-gradient(${tintCss}, ${tintCss}), ${rgbaToCss(pageInk.paper)}`;
  }

  // Border / stroke styling
  let border = '1px solid transparent';
  if (open) {
    border = `${eventRingWidth(activeInk)}px solid ${rgbaToCss(eventEdge(activeInk, markColor))}`;
  } else if (look.dashed) {
    if (isLoud && outline) {
      border = `${outline.width}px dashed ${rgbaToCss(outline.colour)}`;
    } else if (isRuled) {
      border = `${STROKE.outline}px dashed ${rgbaToCss(pageInk.rule)}`;
    } else {
      border = `${STROKE.outline}px dashed ${rgbaToCss(markColor)}`;
    }
  } else if (isRuled) {
    border = `var(--ink-hairline) solid ${rgbaToCss(pageInk.rule)}`;
  } else if (printed && printed.edge.a > 0.001) {
    border = `${STROKE.outline}px solid ${rgbaToCss(printed.edge)}`;
  } else if (outline) {
    border = `${outline.width}px solid ${rgbaToCss(outline.colour)}`;
  } else if (pageInk.increaseContrast && !event.isFree && !isLoud) {
    border = `${STROKE.outline}px solid ${rgbaToCss(withAlpha(color, 0.9))}`;
  }

  // Shadows (hard shadow in Neubrutal when standing + 1px paper separator for cascaded overlap!)
  const shadows: string[] = [];
  if (cascaded) {
    const cascadeEdge = isLoud
      ? rgbaToCss(eventEdge(activeInk, pageInk.paper))
      : rgbaToCss(pageInk.paper);
    shadows.push(`0 0 0 1px ${cascadeEdge}`);
  }
  if (hard && eventStands(activeInk, look.fill)) {
    shadows.push(`${hard.offset}px ${hard.offset}px 0 0 ${rgbaToCss(hard.colour)}`);
  }

  const titleColor = isLoud
    ? rgbaToCss(activeInk.style.loud!.words)
    : rgbaToCss(activeInk.primary);
  const metaColor = isLoud
    ? rgbaToCss(withAlpha(activeInk.style.loud!.words, 0.82))
    : rgbaToCss(activeInk.secondary);

  const radiusCss = params.radiusCss ?? `${pageInk.radius.compact}px`;

  return {
    containerStyle: {
      background: backgroundColor,
      border,
      borderRadius: radiusCss,
      boxShadow: shadows.length > 0 ? shadows.join(', ') : undefined,
      color: titleColor,
    },
    titleColor,
    metaColor,
    dotColor: rgbaToCss(calendarMark(pageInk, color)),
    isRuledLeadingBar: isRuled,
    leadingBarColor: rgbaToCss(color),
    look,
  };
}

// MARK: - Safe External URL Handling (SECURITY.md)

export function getSafeExternalUrl(raw: string | null | undefined, requireHttps = false): string | null {
  if (!raw) return null;
  try {
    const parsed = new URL(raw);
    if (requireHttps) {
      return parsed.protocol === 'https:' ? parsed.toString() : null;
    }
    return parsed.protocol === 'https:' || parsed.protocol === 'http:' ? parsed.toString() : null;
  } catch {
    return null;
  }
}

export function openSafeExternalUrl(raw: string | null | undefined, requireHttps = false): boolean {
  const safe = getSafeExternalUrl(raw, requireHttps);
  if (!safe) return false;
  if (typeof window !== 'undefined') {
    if (
      typeof window.woozy?.platform === 'object' &&
      window.woozy.platform !== null &&
      typeof window.woozy.platform.openExternal === 'function'
    ) {
      void window.woozy.platform.openExternal(safe).catch(() => {});
      return true;
    }
    if (window.woozy?.openExternal) {
      void window.woozy.openExternal(safe).catch(() => {});
      return true;
    }
    window.open(safe, '_blank', 'noopener,noreferrer');
    return true;
  }
  return false;
}

export function formatIsoDayKey(date: Date): string {
  return formatIsoDate(date);
}

// Shared in-memory active task drag payload so HTML5 dragover previews show the real task title & duration
// (Chromium restricts dataTransfer.getData during dragover for security — UX-043).
let activeDraggedTask: TaskDragPayload | null = null;

export function setActiveTaskDrag(payload: TaskDragPayload | null): void {
  activeDraggedTask = payload;
}

export function getActiveTaskDrag(): TaskDragPayload | null {
  return activeDraggedTask;
}

// MARK: - Second Time Zone, Series Scopes & Default Duration Parity (C-2, C-4, C-11)

const LAST_EVENT_LENGTH_STORAGE_KEY = 'woozy.calendar.lastEventLengthMin';

/** Returns true only when `secondTimeZone` is enabled (not empty, not 'off'), valid IANA, and distinct from local zone. */
export function isSecondTimeZoneActive(
  secondTimeZone: string | null | undefined,
  localZone: string = getLocalTimeZone()
): boolean {
  const tz = typeof secondTimeZone === 'string' ? secondTimeZone.trim() : '';
  if (!tz || tz.toLowerCase() === 'off') return false;
  if (!isValidTimeZone(tz)) return false;
  return tz !== localZone;
}

/**
 * Returns the recurring edit/delete scopes explicitly supported by this event's backend.
 * Native Google OAuth defaults to ['single', 'all'] unless the wire payload explicitly declares 'future',
 * preventing silent single-instance downgrade when the user asks for "This and following events" (C-2).
 */
export function getEventSupportedScopes(event: CalendarEvent): readonly SeriesScope[] {
  const wire = (event as CalendarEvent & { supportedScopes?: readonly string[] }).supportedScopes;
  if (Array.isArray(wire) && wire.length > 0) {
    const valid = wire.filter(
      (s): s is SeriesScope => s === 'single' || s === 'future' || s === 'all'
    );
    if (valid.length > 0) return valid;
  }
  return ['single', 'all'];
}

/** Rounds `now` up to the next half-hour boundary (macOS CalendarModel.swift / QuickAdd.swift:85). */
export function nextHalfHour(now: Date): Date {
  const d = new Date(now.getTime());
  d.setSeconds(0, 0);
  const mins = d.getMinutes();
  if (mins === 0) {
    d.setMinutes(30);
  } else if (mins < 30) {
    d.setMinutes(30);
  } else {
    d.setMinutes(0);
    d.setHours(d.getHours() + 1);
  }
  return d;
}

export function getLastUsedEventDuration(fallback = 60): number {
  try {
    if (typeof window !== 'undefined' && window.localStorage) {
      const raw = window.localStorage.getItem(LAST_EVENT_LENGTH_STORAGE_KEY);
      const num = raw ? Number(raw) : NaN;
      if (Number.isFinite(num) && num >= 15 && num <= 720) {
        return Math.round(num);
      }
    }
  } catch {
    // Ignore storage errors
  }
  return fallback;
}

export function setLastUsedEventDuration(minutes: number): void {
  if (!Number.isFinite(minutes) || minutes < 15 || minutes > 720) return;
  try {
    if (typeof window !== 'undefined' && window.localStorage) {
      window.localStorage.setItem(LAST_EVENT_LENGTH_STORAGE_KEY, String(Math.round(minutes)));
    }
  } catch {
    // Ignore storage errors
  }
}

export function resolveEventDurationMinutes(eventLength: Preferences['eventLength']): number {
  if (eventLength === 'lastUsed') {
    return getLastUsedEventDuration(60);
  }
  const parsed = Number(eventLength);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 60;
}

/** Computes default start/end for a new event on `targetDay`, matching macOS: today -> nextHalfHour(now), other day -> newEventHour. */
export function computeDefaultNewEventTimes(
  targetDay: Date,
  now: Date,
  preferences: Pick<Preferences, 'newEventHour' | 'eventLength'>
): { start: Date; end: Date } {
  const start = isSameLocalDay(targetDay, now)
    ? nextHalfHour(now)
    : new Date(
        targetDay.getFullYear(),
        targetDay.getMonth(),
        targetDay.getDate(),
        typeof preferences.newEventHour === 'number' ? preferences.newEventHour : 9,
        0,
        0,
        0
      );
  const lenMin = resolveEventDurationMinutes(preferences.eventLength);
  return {
    start,
    end: new Date(start.getTime() + lenMin * 60_000),
  };
}

// MARK: - Accurate Free Times Parity (FreeTimes.swift:1-284, C-5 & C-6)

function getZoneYMDAndClock(
  date: Date,
  timeZone: string
): { year: number; month: number; day: number; weekday: number; hour: number; minute: number } {
  const fmt = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hour12: false,
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
    weekday: 'short',
    hour: '2-digit',
    minute: '2-digit',
  });
  const parts = fmt.formatToParts(date);
  const val = (t: string): string => parts.find((p) => p.type === t)?.value ?? '0';
  let hour = Number(val('hour'));
  if (hour === 24) hour = 0;
  const wdMap: Record<string, number> = {
    Sun: 0,
    Mon: 1,
    Tue: 2,
    Wed: 3,
    Thu: 4,
    Fri: 5,
    Sat: 6,
  };
  return {
    year: Number(val('year')),
    month: Number(val('month')),
    day: Number(val('day')),
    weekday: wdMap[val('weekday')] ?? 0,
    hour,
    minute: Number(val('minute')),
  };
}

function format12Piece(hour: number, minute: number, includeMeridiem: boolean): string {
  const h = hour % 12 === 0 ? 12 : hour % 12;
  const m = minute === 0 ? '' : `:${pad2(minute)}`;
  const suffix = includeMeridiem ? (hour < 12 ? 'am' : 'pm') : '';
  return `${h}${m}${suffix}`;
}

export function formatSlotRangeInTimeZone(
  start: Date,
  end: Date,
  timeZone: string,
  clock: Preferences['clock']
): string {
  const s = getZoneYMDAndClock(start, timeZone);
  const e = getZoneYMDAndClock(end, timeZone);
  if (clock === 'twentyFourHour') {
    return `${pad2(s.hour)}:${pad2(s.minute)}–${pad2(e.hour)}:${pad2(e.minute)}`;
  }
  const sMer = s.hour < 12 ? 'am' : 'pm';
  const eMer = e.hour < 12 ? 'am' : 'pm';
  return `${format12Piece(s.hour, s.minute, sMer !== eMer)}–${format12Piece(e.hour, e.minute, true)}`;
}

/**
 * Exact port of `FreeTimes.days(for:now:weekStart:includeWeekends:)`:
 * always iterates all 7 days of the week and excludes Saturday/Sunday when `includeWeekends` is false,
 * so Sunday-start weeks NEVER drop Friday!
 */
export function getFreeTimesDaysAccurate(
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
      const out: Date[] = [];
      for (let offset = 0; offset < 7; offset += 1) {
        const candidate = addLocalDays(weekStartDay, offset);
        if (candidate.getTime() >= today.getTime() && (includeWeekends || !isWeekend(candidate))) {
          out.push(candidate);
        }
      }
      if (out.length === 0) {
        return getFreeTimesDaysAccurate('nextWeek', now, options);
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

export interface AccurateFreeTimesOptions {
  readonly range?: FreeTimesRange;
  readonly now?: Date;
  readonly workStartHour?: number;
  readonly workEndHour?: number;
  readonly workEndMinute?: number;
  readonly bufferMinutes?: number;
  readonly minimumMinutes?: number;
  readonly weekStart?: WeekStartDay;
  readonly includeWeekends?: boolean;
  readonly localTimeZone?: string;
  readonly secondTimeZone?: string | null;
  readonly clock?: Preferences['clock'];
}

/**
 * Formats selected `FreeSlot[]` matching macOS `FreeTimes.swift:187-240`:
 * - `"I'm free (LOCAL / SECOND):"` or `"I'm free (LOCAL):"` header
 * - Cross-midnight second-zone day prefix (`otherDay`) whenever a slot falls on a different civil date in the second TZ.
 */
export function formatFreeTimesSlots(
  slots: readonly FreeSlot[],
  options: {
    now?: Date;
    localTimeZone?: string;
    secondTimeZone?: string | null;
    clock?: Preferences['clock'];
  } = {}
): string {
  if (slots.length === 0) return '';
  const now = options.now ?? new Date();
  const localZone = options.localTimeZone || getLocalTimeZone();
  const activeSecond = isSecondTimeZoneActive(options.secondTimeZone, localZone)
    ? options.secondTimeZone!.trim()
    : null;
  const clock = options.clock ?? 'twelveHour';

  // Group slots by local day ISO preserving order
  const groups = new Map<string, { day: Date; slots: FreeSlot[] }>();
  for (const slot of slots) {
    let g = groups.get(slot.day);
    if (!g) {
      const start = new Date(slot.start);
      g = { day: startOfLocalDay(start), slots: [] };
      groups.set(slot.day, g);
    }
    g.slots.push(slot);
  }

  const firstGroup = Array.from(groups.values())[0];
  const refDate = firstGroup?.day ?? now;
  const localAbbr = secondTimeZoneAbbreviation(localZone, refDate);
  const lines: string[] = [];
  if (activeSecond) {
    const secondAbbr = secondTimeZoneAbbreviation(activeSecond, refDate);
    lines.push(`I'm free (${localAbbr} / ${secondAbbr}):`);
  } else {
    lines.push(`I'm free (${localAbbr}):`);
  }

  for (const group of groups.values()) {
    const dayLabel = `${SHORT_WEEKDAYS[group.day.getDay()]} ${group.day.getDate()} ${SHORT_MONTHS[group.day.getMonth()]}`;
    const localYMD = getZoneYMDAndClock(group.day, localZone);
    const slotStrings = group.slots.map((slot) => {
      const start = new Date(slot.start);
      const end = new Date(slot.end);
      const localRange = formatSlotRangeInTimeZone(start, end, localZone, clock);
      if (activeSecond) {
        const slotLocalAbbr = secondTimeZoneAbbreviation(localZone, start);
        const otherRange = formatSlotRangeInTimeZone(start, end, activeSecond, clock);
        const otherAbbr = secondTimeZoneAbbreviation(activeSecond, start);
        const otherYMD = getZoneYMDAndClock(start, activeSecond);
        const crossesDay =
          otherYMD.year !== localYMD.year ||
          otherYMD.month !== localYMD.month ||
          otherYMD.day !== localYMD.day;
        if (crossesDay) {
          const otherDayLabel = `${SHORT_WEEKDAYS[otherYMD.weekday]} ${otherYMD.day} ${SHORT_MONTHS[otherYMD.month - 1] ?? ''}`.trim();
          return `${localRange} ${slotLocalAbbr} (${otherDayLabel} ${otherRange} ${otherAbbr})`;
        }
        return `${localRange} ${slotLocalAbbr} (${otherRange} ${otherAbbr})`;
      }
      return localRange;
    });
    lines.push(`- ${dayLabel}: ${slotStrings.join(', ')}`);
  }

  return lines.join('\n');
}

/** Accurate port of `FreeTimes.compute` + `FreeTimes.format` with Sunday-start 5-day fix, 17:30 / 30m defaults, and cross-midnight second TZ. */
export function computeFreeTimesAccurate(
  events: readonly CalendarEvent[],
  options: AccurateFreeTimesOptions = {}
): FreeTimesResult {
  const range = options.range ?? 'nextThreeWorkdays';
  const now = options.now ?? new Date();
  const workStartHour = options.workStartHour ?? 9;
  const workEndHour = options.workEndHour ?? 17;
  const workEndMinute = options.workEndMinute ?? 30;
  const bufferMs = Math.max(0, options.bufferMinutes ?? 15) * 60_000;
  const minDurationMs = Math.max(5, options.minimumMinutes ?? 30) * 60_000;
  const localZone = options.localTimeZone || getLocalTimeZone();
  const activeSecond = isSecondTimeZoneActive(options.secondTimeZone, localZone)
    ? options.secondTimeZone!.trim()
    : null;
  const clock = options.clock ?? 'twelveHour';

  const days = getFreeTimesDaysAccurate(range, now, {
    weekStart: options.weekStart ?? 'monday',
    includeWeekends: options.includeWeekends ?? false,
  });

  const todayMs = startOfLocalDay(now).getTime();
  const stepMs = 15 * 60_000;
  const earliestTodayMs = Math.ceil((now.getTime() + 15 * 60_000) / stepMs) * stepMs;

  const blocking = events
    .filter((e) => !e.isFree && e.myResponse !== 'declined')
    .map((e) => ({
      event: e,
      startMs: Date.parse(e.start),
      endMs: Date.parse(e.end),
    }))
    .filter((e) => Number.isFinite(e.startMs) && Number.isFinite(e.endMs));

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

    let cursor = windowStartMs;
    const dayIso = formatIsoDate(dayStart);
    for (const [bStart, bEnd] of merged) {
      if (bStart > cursor && bStart - cursor >= minDurationMs) {
        flatSlots.push({
          start: new Date(cursor).toISOString(),
          end: new Date(bStart).toISOString(),
          day: dayIso,
        });
      }
      cursor = Math.max(cursor, bEnd);
    }
    if (windowEndMs > cursor && windowEndMs - cursor >= minDurationMs) {
      flatSlots.push({
        start: new Date(cursor).toISOString(),
        end: new Date(windowEndMs).toISOString(),
        day: dayIso,
      });
    }
  }

  if (flatSlots.length === 0) {
    return {
      outcome: 'noneOpen',
      slots: [],
      formattedText: null,
      secondTimeZone: activeSecond,
    };
  }

  return {
    outcome: 'ready',
    slots: flatSlots,
    formattedText: formatFreeTimesSlots(flatSlots, {
      now,
      localTimeZone: localZone,
      secondTimeZone: activeSecond,
      clock,
    }),
    secondTimeZone: activeSecond,
  };
}

// MARK: - Quick Add Parser Parity Wrapper (QuickAdd.swift:85, 119, 570, C-13)

const STANDALONE_COMPACT_DURATION_RE = /\b(\d+(?:\.\d+)?)\s*(m|min|mins|h|hr|hrs)\b/i;
const LED_BY_FOR_OR_TIME_RE =
  /(?:\bfor\s+|\b\d{1,2}(?::\d{2})?\s*(?:am|pm)\s+|\b(?:noon|midday|midnight)\s+)(\d+(?:\.\d+)?)\s*(?:m|min|mins|h|hr|hrs)\b/i;

/**
 * Wraps `parseCalendarQuickAdd` to enforce macOS `QuickAdd.swift:570` parity:
 * - Never strips standalone compact duration tokens like "5m" in "Buy 5m USB cable" unless led by "for" or a time.
 * - Formats preview text respecting 24-hour preference and includes repeat wording on all-day events.
 */
export function parseCalendarQuickAddSafe(
  raw: string,
  now: Date = new Date(),
  is24Hour = false
): SafeParsedCalendarQuickAdd {
  let base = parseCalendarQuickAdd(raw, now);

  // Guard against standalone compact durations stripped without "for" or preceding time (e.g. "Buy 5m USB cable")
  if (
    base.durationMinutes !== null &&
    base.startClock === null &&
    STANDALONE_COMPACT_DURATION_RE.test(raw) &&
    !LED_BY_FOR_OR_TIME_RE.test(raw)
  ) {
    // Re-parse without letting the standalone measurement token get stripped from the title
    const sentinel = '__WOOZY_MEASUREMENT__';
    const match = STANDALONE_COMPACT_DURATION_RE.exec(raw);
    if (match) {
      const protectedRaw =
        raw.slice(0, match.index) + sentinel + raw.slice(match.index + match[0].length);
      const reparsed = parseCalendarQuickAdd(protectedRaw, now);
      base = {
        ...reparsed,
        title: reparsed.title.replace(sentinel, match[0]),
        durationMinutes: null,
      };
    }
  }

  // Build accurate previewText honoring 24h clock and all-day repeat wording
  const parts: string[] = [];
  if (base.day) {
    const d = parseIsoDate(base.day);
    if (d) {
      parts.push(`${SHORT_WEEKDAYS[d.getDay()]} ${d.getDate()} ${SHORT_MONTHS[d.getMonth()]}`);
    }
  }
  if (base.allDay) {
    parts.push('All day');
  } else if (base.startClock) {
    const startStr = formatClock24ToLabel(
      `${pad2(base.startClock.hour)}:${pad2(base.startClock.minute)}`,
      is24Hour
    );
    if (base.endClock) {
      const endStr = formatClock24ToLabel(
        `${pad2(base.endClock.hour)}:${pad2(base.endClock.minute)}`,
        is24Hour
      );
      parts.push(`${startStr} – ${endStr}`);
    } else if (base.durationMinutes) {
      parts.push(`${startStr} (${formatDurationWords(base.durationMinutes)})`);
    } else {
      parts.push(startStr);
    }
  } else if (base.durationMinutes) {
    parts.push(formatDurationWords(base.durationMinutes));
  }
  if (base.repeatRule) {
    const repLabel =
      REPEAT_OPTIONS.find((o) => o.value === base.repeatRule)?.label ?? base.repeatRule;
    parts.push(repLabel);
  }

  return {
    ...base,
    previewLine: parts.join(' · '),
  };
}

export interface SafeParsedCalendarQuickAdd extends ParsedCalendarQuickAdd {
  readonly previewLine: string;
}

export interface SafeResolvedCalendarQuickAdd extends ResolvedCalendarQuickAdd {
  readonly previewLine: string;
}

/**
 * Resolves a parsed Quick Add into concrete start/end dates:
 * - On today without an explicit start clock, uses `nextHalfHour(now)` (QuickAdd.swift:85).
 */
export function resolveCalendarQuickAddSafe(
  parsed: ParsedCalendarQuickAdd & { readonly previewLine?: string },
  options: {
    now?: Date;
    fallbackDay?: Date;
    defaultStartHour?: number;
    defaultLengthMinutes?: number;
    is24Hour?: boolean;
  } = {}
): SafeResolvedCalendarQuickAdd {
  const now = options.now ?? new Date();
  const fallbackDay = options.fallbackDay ?? now;
  const resolved = resolveCalendarQuickAdd(parsed, options);
  const clock: Preferences['clock'] = options.is24Hour ? 'twentyFourHour' : 'twelveHour';
  let start = resolved.start;
  let end = resolved.end;

  if (!parsed.allDay && !parsed.startClock) {
    const parsedDayDate = parsed.day ? parseIsoDate(parsed.day) : null;
    const effectiveDay = parsedDayDate ?? fallbackDay;
    if (isSameLocalDay(effectiveDay, now)) {
      start = nextHalfHour(now);
      const lenMin = parsed.durationMinutes ?? options.defaultLengthMinutes ?? 60;
      end = new Date(start.getTime() + lenMin * 60_000);
    }
  }

  const fallbackPreview = resolved.isAllDay
    ? `${SHORT_WEEKDAYS[start.getDay()]} ${start.getDate()} ${SHORT_MONTHS[start.getMonth()]} · All day`
    : `${SHORT_WEEKDAYS[start.getDay()]} ${start.getDate()} ${SHORT_MONTHS[start.getMonth()]} · ${formatClock(start, clock)} – ${formatClock(end, clock)}`;

  return {
    ...resolved,
    start,
    end,
    previewLine: parsed.previewLine && parsed.previewLine.length > 0 ? parsed.previewLine : fallbackPreview,
  };
}
