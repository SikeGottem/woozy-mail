// Scrollable 24-hour TimeGridView (Day / 3 days / Week) with All-day row, Second Time Zone ruler, live Now line, exact cascading overlap layout, theme faces, and direct manipulation.
import React, { memo, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { EmptyState, MailIcon } from '../../components/ui';
import type { EventFormState } from '../../state/AppContext';
import {
  calendarMark,
  eventBlock,
  eventEdge,
  eventFill,
  eventLookTint,
  isSquareMark,
  liftedFill,
  loudFill,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type {
  CalendarEvent,
  CalendarItem,
  CalendarSpan,
  Preferences,
} from '../../types/models';
import {
  computeDayEventLayout,
  formatSecondTimeZoneHour,
  getLocalTimeZone,
  secondTimeZoneShortLabel,
  type PositionedDayEvent,
} from '../../utils/calendarLayout';
import { addLocalDays, formatIsoDate, startOfLocalDay } from '../../utils/dateParser';
import { sameValues } from '../../utils/keepUnchanged';
import { useStableCallback } from '../../utils/useStableCallback';
import {
  ALL_DAY_ROW_HEIGHT,
  CALENDAR_TASK_DND_MIME,
  canEditEvent,
  eventOccursOnDay,
  formatClock,
  formatEventTimeWords,
  formatHourLabel,
  formatShortTimeRange,
  getAllDayRunEnds,
  getAllDaySpanDays,
  getActiveTaskDrag,
  getCalendarColorRgba,
  getVisibleSpanDays,
  HOUR_HEIGHT,
  isSameLocalDay,
  isSecondTimeZoneActive,
  LONG_WEEKDAYS,
  PRIMARY_GUTTER_WIDTH,
  resolveEventDurationMinutes,
  resolveEventFaceStyle,
  SECOND_GUTTER_WIDTH,
  setActiveTaskDrag,
  SHORT_MONTHS,
  SHORT_WEEKDAYS,
  type RectBox,
  type TaskDragPayload,
} from './calendarHelpers';

export interface TimeGridViewProps {
  readonly span: Exclude<CalendarSpan, 'month'>;
  readonly anchorDate: Date;
  readonly now: Date;
  readonly calendars: readonly CalendarItem[];
  readonly events: readonly CalendarEvent[];
  readonly preferences: Preferences;
  readonly selectedEventId: string | null;
  readonly eventForm: EventFormState | null;
  readonly sheetRef: React.RefObject<HTMLDivElement | null>;
  readonly hasHiddenEventsInSpan?: boolean;
  readonly onShowAllCalendars?: () => void;
  readonly onStepDays?: (delta: 1 | -1) => void;
  readonly onHeaderBottomChange: (bottomPx: number) => void;
  readonly onDayHeaderClick: (day: Date) => void;
  readonly onEmptySlotClick: (day: Date, start: Date, end: Date, anchor: RectBox) => void;
  readonly onAllDayClick: (day: Date, anchor: RectBox) => void;
  readonly onEventClick: (event: CalendarEvent, anchor: RectBox) => void;
  readonly onEventContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
  readonly onMoveEvent?: (event: CalendarEvent, nextStart: Date, nextEnd: Date) => void;
  readonly onResizeEventEnd: (event: CalendarEvent, nextEnd: Date) => void;
  readonly onTaskDrop: (payload: TaskDragPayload, day: Date, start: Date, anchor: RectBox) => void;
  readonly onOpenNewDefault: () => void;
  readonly onBackgroundClick: () => void;
}

const HOURS = Array.from({ length: 24 }, (_, i) => i);

export function TimeGridView({
  span,
  anchorDate,
  now,
  calendars,
  events,
  preferences,
  selectedEventId,
  eventForm,
  sheetRef,
  hasHiddenEventsInSpan = false,
  onShowAllCalendars,
  onStepDays,
  onHeaderBottomChange,
  onDayHeaderClick,
  onEmptySlotClick,
  onAllDayClick,
  onEventClick,
  onEventContextMenu,
  onMoveEvent,
  onResizeEventEnd,
  onTaskDrop,
  onOpenNewDefault,
  onBackgroundClick,
}: TimeGridViewProps): React.ReactElement {
  const ink = useInk();
  const headerRef = useRef<HTMLDivElement | null>(null);
  const scrollRef = useRef<HTMLDivElement | null>(null);
  const stripRef = useRef<HTMLDivElement | null>(null);
  const wheelAccumRef = useRef(0);
  const wheelCooldownRef = useRef(0);

  const [stripWidth, setStripWidth] = useState<number>(680);
  const [allDayExpanded, setAllDayExpanded] = useState<boolean>(false);
  const [sketch, setSketch] = useState<{
    dayIso: string;
    day: Date;
    startMin: number;
    endMin: number;
  } | null>(null);
  const [resizing, setResizing] = useState<{
    event: CalendarEvent;
    dayStartMs: number;
    endMin: number;
  } | null>(null);
  const [moving, setMoving] = useState<{
    event: CalendarEvent;
    targetDayIso: string;
    targetDay: Date;
    startMin: number;
    durationMin: number;
  } | null>(null);
  const [taskDropPreview, setTaskDropPreview] = useState<{
    dayIso: string;
    minutes: number;
    title: string;
    durationMinutes: number;
  } | null>(null);

  // C-8: Escape cancels any active drag-to-move, resize, or empty-slot sketch immediately
  const gestureActive = sketch !== null || resizing !== null || moving !== null;
  const cancelledGestureRef = useRef(false);
  useEffect(() => {
    if (!gestureActive) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        cancelledGestureRef.current = true;
        setSketch(null);
        setResizing(null);
        setMoving(null);
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [gestureActive]);

  // Keyed by the time and not the Date, which is a new object at every clock tick: the same days keep their columns undrawn.
  const todayMs = startOfLocalDay(now).getTime();
  const today = useMemo(() => new Date(todayMs), [todayMs]);
  const anchorMs = anchorDate.getTime();
  const days = useMemo(
    () =>
      getVisibleSpanDays(new Date(anchorMs), span, {
        weekStart: preferences.weekStart,
        showsWeekends: preferences.showsWeekends,
      }),
    [anchorMs, span, preferences.weekStart, preferences.showsWeekends]
  );

  // Determine optional second time zone gutter
  const localZone = useMemo(() => getLocalTimeZone(), []);
  const activeSecondZone = useMemo(() => {
    const tz = preferences.secondTimeZone;
    return isSecondTimeZoneActive(tz, localZone) ? tz.trim() : null;
  }, [preferences.secondTimeZone, localZone]);

  const showsTodayInSpan = useMemo(
    () => days.some((d) => isSameLocalDay(d, today)),
    [days, today]
  );
  const nowIndicatorY = showsTodayInSpan
    ? (now.getHours() + now.getMinutes() / 60) * HOUR_HEIGHT
    : null;

  const totalGutter =
    activeSecondZone !== null
      ? PRIMARY_GUTTER_WIDTH + SECOND_GUTTER_WIDTH
      : PRIMARY_GUTTER_WIDTH;

  const dayColumnWidth = Math.max(80, stripWidth / Math.max(days.length, 1));

  // Measure day header bottom relative to the sheet so EventFormCard never overlaps headers
  useLayoutEffect(() => {
    const updateMetrics = (): void => {
      const headerEl = headerRef.current;
      const sheetEl = sheetRef.current;
      if (headerEl && sheetEl) {
        const hRect = headerEl.getBoundingClientRect();
        const sRect = sheetEl.getBoundingClientRect();
        onHeaderBottomChange(Math.max(0, hRect.bottom - sRect.top));
      }
      if (stripRef.current) {
        const w = stripRef.current.getBoundingClientRect().width;
        if (w > 0) setStripWidth(w);
      }
    };
    updateMetrics();

    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(updateMetrics);
    if (headerRef.current) ro.observe(headerRef.current);
    if (stripRef.current) ro.observe(stripRef.current);
    return () => ro.disconnect();
  }, [sheetRef, onHeaderBottomChange, days.length, events.length, eventForm?.draft.isAllDay]);

  // Auto-scroll strictly to an exact integer hour boundary on mount & span change so top events are never bisected
  const hasAutoScrolledRef = useRef(false);
  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    const defaultStart =
      typeof preferences.dayStartsHour === 'number' && preferences.dayStartsHour > 0
        ? Math.min(Math.floor(preferences.dayStartsHour), 8)
        : 7;
    const nowHour = Math.floor(now.getHours());
    const targetHour =
      !hasAutoScrolledRef.current && nowHour < defaultStart && nowHour > 1
        ? Math.max(0, nowHour - 1)
        : defaultStart;
    el.scrollTop = Math.round(targetHour * HOUR_HEIGHT);
    hasAutoScrolledRef.current = true;
  }, [span, preferences.dayStartsHour]); // eslint-disable-line react-hooks/exhaustive-deps

  // Helper to convert a DOMRect into sheet-relative RectBox
  const toSheetRect = (rect: DOMRect): RectBox => {
    const sheetEl = sheetRef.current;
    if (!sheetEl) {
      return { left: rect.left, top: rect.top, width: rect.width, height: rect.height };
    }
    const s = sheetEl.getBoundingClientRect();
    return {
      left: rect.left - s.left,
      top: rect.top - s.top,
      width: rect.width,
      height: rect.height,
    };
  };

  // All-day events ordered consistently across days so multi-day bars align on one horizontal row
  const allDayEventsInSpan = useMemo(() => {
    if (days.length === 0) return [];
    const spanStart = startOfLocalDay(days[0]).getTime();
    const spanEnd = addLocalDays(startOfLocalDay(days[days.length - 1]), 1).getTime();
    return events
      .filter((ev) => {
        if (!ev.isAllDay) return false;
        const { firstDay, exclusiveEndDay } = getAllDaySpanDays(ev);
        return firstDay.getTime() < spanEnd && exclusiveEndDay.getTime() > spanStart;
      })
      .sort((a, b) => {
        const aSpan = getAllDaySpanDays(a);
        const bSpan = getAllDaySpanDays(b);
        if (aSpan.firstDay.getTime() !== bSpan.firstDay.getTime()) {
          return aSpan.firstDay.getTime() - bSpan.firstDay.getTime();
        }
        const aLen = aSpan.exclusiveEndDay.getTime() - aSpan.firstDay.getTime();
        const bLen = bSpan.exclusiveEndDay.getTime() - bSpan.firstDay.getTime();
        if (aLen !== bLen) return bLen - aLen;
        return a.id.localeCompare(b.id);
      });
  }, [days, events]);

  // Whether the visible period has zero events at all
  const hasAnyEventInSpan = useMemo(
    () => days.some((d) => events.some((ev) => eventOccursOnDay(ev, d))),
    [days, events]
  );

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const smallSemiTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const refDay = days[0] ?? now;
  const squareMarks = isSquareMark(ink);

  // Active form all-day span for rendering ghost all-day bar
  const formAllDayRange = useMemo(() => {
    if (!eventForm || !eventForm.open || !eventForm.draft.isAllDay) return null;
    return getAllDaySpanDays({ start: eventForm.draft.start, end: eventForm.draft.end });
  }, [eventForm]);

  const defaultLenMinutes = resolveEventDurationMinutes(preferences.eventLength);

  // C-16: Horizontal wheel / trackpad swipe steps calendar days cleanly
  const handleGridWheel = (e: React.WheelEvent<HTMLDivElement>): void => {
    if (!onStepDays) return;
    if (Math.abs(e.deltaX) <= Math.abs(e.deltaY) * 1.4 || Math.abs(e.deltaX) < 8) return;
    const nowTs = Date.now();
    if (nowTs - wheelCooldownRef.current < 280) return;
    wheelAccumRef.current += e.deltaX;
    if (Math.abs(wheelAccumRef.current) >= 64) {
      const dir: 1 | -1 = wheelAccumRef.current > 0 ? 1 : -1;
      wheelAccumRef.current = 0;
      wheelCooldownRef.current = nowTs;
      onStepDays(dir);
    }
  };

  // Resolve target day column + snapped 15m start from pointer coordinates during timed-event drag-to-move (C-8)
  const resolvePointerTarget = (
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ): { day: Date; dayIso: string; startMin: number } | null => {
    const stripEl = stripRef.current;
    if (!stripEl || days.length === 0) return null;
    const rect = stripEl.getBoundingClientRect();
    const relX = Math.max(0, Math.min(rect.width - 1, clientX - rect.left));
    const colIdx = Math.max(0, Math.min(days.length - 1, Math.floor((relX / Math.max(1, rect.width)) * days.length)));
    const targetDay = days[colIdx];
    const relY = clientY - rect.top;
    const rawMin = Math.round((((relY / HOUR_HEIGHT) * 60) - grabOffsetMin) / 15) * 15;
    const maxStart = Math.max(0, 24 * 60 - Math.max(15, durationMin));
    const startMin = Math.max(0, Math.min(maxStart, rawMin));
    return { day: targetDay, dayIso: formatIsoDate(targetDay), startMin };
  };

  // The day columns are memoised, so these keep one identity: a drag, a hover or typing in the form draws the columns it
  // touches and leaves the rest of the week alone.
  const dayAt = (day: Date, minutes: number): Date =>
    new Date(day.getFullYear(), day.getMonth(), day.getDate(), Math.floor(minutes / 60), minutes % 60);

  /** True once when Escape already ended this gesture, so letting go afterwards does nothing. */
  const takeCancelled = (): boolean => {
    const cancelled = cancelledGestureRef.current;
    cancelledGestureRef.current = false;
    return cancelled;
  };

  const startSketch = useStableCallback((day: Date, startMin: number, endMin: number): void => {
    cancelledGestureRef.current = false;
    setSketch({ dayIso: formatIsoDate(day), day, startMin, endMin });
  });
  const updateSketch = useStableCallback((endMin: number): void =>
    setSketch((prev) => (prev && prev.endMin !== endMin ? { ...prev, endMin } : prev))
  );
  const cancelSketch = useStableCallback((): void => setSketch(null));
  const finishSketch = useStableCallback(
    (day: Date, startMin: number, endMin: number, rect: DOMRect): void => {
      setSketch(null);
      if (takeCancelled()) return;
      const minA = Math.min(startMin, endMin);
      const minB = Math.max(startMin, endMin);
      const start = dayAt(day, minA);
      const dur = minB - minA >= 15 ? minB - minA : defaultLenMinutes;
      onEmptySlotClick(day, start, new Date(start.getTime() + dur * 60_000), toSheetRect(rect));
    }
  );
  const clickSlot = useStableCallback((day: Date, snappedMin: number, rect: DOMRect): void => {
    const start = dayAt(day, snappedMin);
    onEmptySlotClick(day, start, new Date(start.getTime() + defaultLenMinutes * 60_000), toSheetRect(rect));
  });
  const clickEvent = useStableCallback((ev: CalendarEvent, rect: DOMRect): void =>
    onEventClick(ev, toSheetRect(rect))
  );
  const openEventMenu = useStableCallback(onEventContextMenu);

  const startMove = useStableCallback(
    (ev: CalendarEvent, clientX: number, clientY: number, grabOffsetMin: number, durationMin: number): void => {
      cancelledGestureRef.current = false;
      const target = resolvePointerTarget(clientX, clientY, grabOffsetMin, durationMin);
      if (!target) return;
      setMoving({
        event: ev,
        targetDayIso: target.dayIso,
        targetDay: target.day,
        startMin: target.startMin,
        durationMin,
      });
    }
  );
  const updateMove = useStableCallback(
    (clientX: number, clientY: number, grabOffsetMin: number, durationMin: number): void => {
      const target = resolvePointerTarget(clientX, clientY, grabOffsetMin, durationMin);
      if (!target) return;
      // Nothing is drawn until the pointer reaches another quarter hour or another day.
      setMoving((prev) =>
        prev && (prev.targetDayIso !== target.dayIso || prev.startMin !== target.startMin)
          ? { ...prev, targetDayIso: target.dayIso, targetDay: target.day, startMin: target.startMin }
          : prev
      );
    }
  );
  const cancelMove = useStableCallback((): void => setMoving(null));
  const finishMove = useStableCallback(
    (ev: CalendarEvent, clientX: number, clientY: number, grabOffsetMin: number, durationMin: number): void => {
      setMoving(null);
      if (takeCancelled()) return;
      const target = resolvePointerTarget(clientX, clientY, grabOffsetMin, durationMin);
      if (!target || !onMoveEvent) return;
      const nextStart = dayAt(target.day, target.startMin);
      const nextEnd = new Date(nextStart.getTime() + durationMin * 60_000);
      if (nextStart.getTime() !== Date.parse(ev.start) || nextEnd.getTime() !== Date.parse(ev.end)) {
        onMoveEvent(ev, nextStart, nextEnd);
      }
    }
  );

  const startResize = useStableCallback(
    (ev: CalendarEvent, dayStartMs: number, initialEndMin: number): void => {
      cancelledGestureRef.current = false;
      setResizing({ event: ev, dayStartMs, endMin: initialEndMin });
    }
  );
  const updateResize = useStableCallback((nextEndMin: number): void =>
    setResizing((prev) => (prev && prev.endMin !== nextEndMin ? { ...prev, endMin: nextEndMin } : prev))
  );
  const cancelResize = useStableCallback((): void => setResizing(null));
  const finishResize = useStableCallback((ev: CalendarEvent, nextEnd: Date): void => {
    setResizing(null);
    if (takeCancelled()) return;
    onResizeEventEnd(ev, nextEnd);
  });

  const taskDragOver = useStableCallback((day: Date, minutes: number, payload: TaskDragPayload): void => {
    const next = {
      dayIso: formatIsoDate(day),
      minutes,
      title: payload.title,
      durationMinutes: payload.estimatedMinutes ?? defaultLenMinutes,
    };
    // `dragover` fires many times a second with the pointer still.
    setTaskDropPreview((cur) =>
      cur &&
      cur.dayIso === next.dayIso &&
      cur.minutes === next.minutes &&
      cur.title === next.title &&
      cur.durationMinutes === next.durationMinutes
        ? cur
        : next
    );
  });
  const taskDragLeave = useStableCallback((day: Date): void => {
    const iso = formatIsoDate(day);
    setTaskDropPreview((cur) => (cur?.dayIso === iso ? null : cur));
  });
  const dropTask = useStableCallback(
    (day: Date, payload: TaskDragPayload, minutes: number, rect: DOMRect): void => {
      setTaskDropPreview(null);
      onTaskDrop(payload, day, dayAt(day, minutes), toSheetRect(rect));
    }
  );

  // The one day a timed event being made or changed falls on: only its column needs the form.
  const formDayIso = useMemo(() => {
    if (!eventForm || !eventForm.open || eventForm.draft.isAllDay) return null;
    const start = new Date(eventForm.draft.start);
    return Number.isFinite(start.getTime()) ? formatIsoDate(start) : null;
  }, [eventForm]);

  return (
    <div
      style={{
        display: 'flex',
        flexDirection: 'column',
        flex: 1,
        minHeight: 0,
        overflow: 'hidden',
      }}
    >
      {/* Sticky Day Headers + All-Day Row */}
      <div
        ref={headerRef}
        onClick={(e) => {
          if (e.target === e.currentTarget) onBackgroundClick();
        }}
        style={{
          flexShrink: 0,
          borderBottom: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
          paddingBottom: SPACE.s,
          paddingRight: 6,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'flex-start' }}>
          {/* Hour Gutter Header (shows TZ labels when Second Time Zone is enabled, and 'all-day' at bottom) */}
          <div
            style={{
              width: totalGutter,
              flexShrink: 0,
              display: 'flex',
              flexDirection: 'column',
              justifyContent: 'space-between',
              alignSelf: 'stretch',
            }}
          >
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                height: HEIGHT.compact,
              }}
            >
              {activeSecondZone !== null ? (
                <>
                  <span
                    data-testid="second-tz-header"
                    title={`Second time zone: ${activeSecondZone}`}
                    style={{
                      width: SECOND_GUTTER_WIDTH - 6,
                      textAlign: 'right',
                      fontFamily: smallSemiTypo.fontFamily,
                      fontSize: smallSemiTypo.fontSizePx,
                      fontWeight: smallSemiTypo.fontWeight,
                      lineHeight: smallSemiTypo.lineHeightCss,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {secondTimeZoneShortLabel(activeSecondZone, refDay)}
                  </span>
                  <span style={{ width: 6 }} />
                  <span
                    data-testid="local-tz-header"
                    title={`Local time zone: ${localZone}`}
                    style={{
                      width: PRIMARY_GUTTER_WIDTH - 8,
                      textAlign: 'right',
                      fontFamily: smallSemiTypo.fontFamily,
                      fontSize: smallSemiTypo.fontSizePx,
                      fontWeight: smallSemiTypo.fontWeight,
                      lineHeight: smallSemiTypo.lineHeightCss,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {secondTimeZoneShortLabel(localZone, refDay)}
                  </span>
                </>
              ) : null}
            </div>

            <div
              aria-hidden="true"
              style={{
                width: totalGutter - 8,
                height: ALL_DAY_ROW_HEIGHT,
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'flex-end',
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                lineHeight: smallTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
                marginTop: 'auto',
              }}
            >
              all-day
            </div>
          </div>

          {/* Day Header Columns */}
          <div
            style={{
              flex: 1,
              minWidth: 0,
              display: 'grid',
              gridTemplateColumns: `repeat(${days.length}, minmax(0, 1fr))`,
            }}
          >
            {days.map((day) => {
              const iso = formatIsoDate(day);
              const isToday = isSameLocalDay(day, today);
              const isFocused = isSameLocalDay(day, anchorDate);
              const dayAllDayEvents = allDayEventsInSpan.filter((ev) => {
                const { firstDay, exclusiveEndDay } = getAllDaySpanDays(ev);
                const t = startOfLocalDay(day).getTime();
                return t >= firstDay.getTime() && t < exclusiveEndDay.getTime();
              });
              const showFormAllDayGhost =
                formAllDayRange !== null &&
                startOfLocalDay(day).getTime() >= formAllDayRange.firstDay.getTime() &&
                startOfLocalDay(day).getTime() < formAllDayRange.exclusiveEndDay.getTime();

              return (
                <div
                  key={iso}
                  style={{
                    display: 'flex',
                    flexDirection: 'column',
                    gap: SPACE.xs,
                    minWidth: 0,
                  }}
                >
                  <DayColumnHeaderButton
                    day={day}
                    isToday={isToday}
                    isFocused={isFocused}
                    squareMarks={squareMarks}
                    onClick={() => onDayHeaderClick(day)}
                  />

                  {/* All-day Event Chips sitting neatly above the All-day Add row (C-19: fold >3 behind +N more) */}
                  {(dayAllDayEvents.length > 0 || showFormAllDayGhost) && (
                    <div
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: SPACE.hair,
                        paddingLeft: 2,
                        paddingRight: 2,
                      }}
                    >
                      {(allDayExpanded ? dayAllDayEvents : dayAllDayEvents.slice(0, 3)).map((ev) => {
                        const { firstDay, exclusiveEndDay } = getAllDaySpanDays(ev);
                        const ends = getAllDayRunEnds(firstDay, exclusiveEndDay, day, days[0]);
                        const editing = eventForm?.eventId === ev.id;
                        return (
                          <AllDayEventChip
                            key={ev.id}
                            event={ev}
                            calendars={calendars}
                            now={now}
                            clock={preferences.clock}
                            open={selectedEventId === ev.id}
                            editing={editing}
                            openLeading={ends.openLeading}
                            openTrailing={ends.openTrailing}
                            showTitle={ends.showTitle}
                            onClick={(rect) => onEventClick(ev, toSheetRect(rect))}
                            onContextMenu={(cx, cy) => onEventContextMenu(ev, cx, cy)}
                          />
                        );
                      })}
                      {dayAllDayEvents.length > 3 && (
                        <button
                          type="button"
                          data-testid={`all-day-overflow-${iso}`}
                          onClick={(e) => {
                            e.stopPropagation();
                            setAllDayExpanded((v) => !v);
                          }}
                          className="woozy-focusable"
                          style={{
                            alignSelf: 'flex-start',
                            border: 'none',
                            background: 'transparent',
                            padding: '1px 6px',
                            borderRadius: ink.radius.compact,
                            fontFamily: smallTypo.fontFamily,
                            fontSize: smallTypo.fontSizePx,
                            fontWeight: 500,
                            color: rgbaToCss(ink.secondary),
                            cursor: 'pointer',
                          }}
                        >
                          {allDayExpanded
                            ? 'Show fewer'
                            : `+${dayAllDayEvents.length - 3} more`}
                        </button>
                      )}
                      {showFormAllDayGhost && eventForm && formAllDayRange && (
                        <FormAllDayGhostChip
                          eventForm={eventForm}
                          calendars={calendars}
                          day={day}
                          firstDay={formAllDayRange.firstDay}
                          exclusiveEndDay={formAllDayRange.exclusiveEndDay}
                          firstShownDay={days[0]}
                        />
                      )}
                    </div>
                  )}

                  {/* 22px All-day Add Row under every day header (pinned to bottom so every day aligns with the 'all-day' gutter label) */}
                  <div style={{ paddingLeft: 2, paddingRight: 2, marginTop: 'auto' }}>
                    <AllDayAddCell
                      day={day}
                      onClick={(rect) => onAllDayClick(day, toSheetRect(rect))}
                    />
                  </div>
                </div>
              );
            })}
          </div>
        </div>
      </div>

      {/* Quiet Empty Note when period has zero visible events (C-17: distinguish hidden calendars with events) */}
      {!hasAnyEventInSpan && (
        <div
          data-testid={hasHiddenEventsInSpan ? 'calendar-hidden-events-empty' : 'calendar-empty-state'}
          style={{
            paddingLeft: totalGutter + SPACE.s,
            paddingTop: SPACE.s,
            paddingBottom: SPACE.s,
            flexShrink: 0,
          }}
        >
          {hasHiddenEventsInSpan && onShowAllCalendars ? (
            <EmptyState
              title="Events are hidden."
              detail="Some calendars with events here are turned off."
              actionTitle="Show all calendars"
              onAction={onShowAllCalendars}
            />
          ) : (
            <EmptyState
              title={span === 'day' ? 'Nothing on today.' : 'Nothing scheduled here.'}
              actionTitle="New event"
              onAction={onOpenNewDefault}
            />
          )}
        </div>
      )}

      {/* 24-Hour Scrollable Time Grid */}
      <div
        ref={scrollRef}
        data-testid="time-grid-scroll"
        onWheel={handleGridWheel}
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          overflowX: 'hidden',
          position: 'relative',
        }}
      >
        <div
          style={{
            position: 'relative',
            display: 'flex',
            alignItems: 'flex-start',
            paddingTop: 8,
            paddingRight: 6,
            height: 24 * HOUR_HEIGHT + 16,
          }}
        >
          {/* Horizontal Hour Hairlines across all day columns */}
          <div
            aria-hidden="true"
            style={{
              position: 'absolute',
              top: 8,
              left: totalGutter,
              right: 6,
              height: 24 * HOUR_HEIGHT,
              pointerEvents: 'none',
            }}
          >
            {HOURS.map((h) => (
              <div
                key={h}
                style={{
                  position: 'absolute',
                  top: h * HOUR_HEIGHT,
                  left: 0,
                  right: 0,
                  height: 'var(--ink-hairline)',
                  backgroundColor: rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.7)),
                }}
              />
            ))}
          </div>

          {/* Optional Second Time Zone Ruler Gutter */}
          {activeSecondZone !== null && (
            <div
              aria-hidden="true"
              data-testid="second-tz-ruler"
              onClick={onBackgroundClick}
              style={{
                width: SECOND_GUTTER_WIDTH,
                flexShrink: 0,
                position: 'relative',
                height: 24 * HOUR_HEIGHT,
              }}
            >
              {HOURS.map((hour) => (
                <div
                  key={hour}
                  className="woozy-tabular-nums"
                  style={{
                    position: 'absolute',
                    top: hour * HOUR_HEIGHT - 7,
                    width: SECOND_GUTTER_WIDTH - 6,
                    textAlign: 'right',
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    lineHeight: smallTypo.lineHeightCss,
                    color: rgbaToCss(withAlpha(ink.secondary, ink.secondary.a * 0.8)),
                    whiteSpace: 'nowrap',
                  }}
                >
                  {hour === 0
                    ? ''
                    : formatSecondTimeZoneHour(hour, refDay, activeSecondZone, preferences.clock)}
                </div>
              ))}
              {/* C-20: Current-time red indicator tick in Second Time Zone ruler when viewing today */}
              {nowIndicatorY !== null && (
                <div
                  data-testid="second-tz-now-tick"
                  style={{
                    position: 'absolute',
                    top: nowIndicatorY - 2,
                    right: 0,
                    width: 4,
                    height: 4,
                    borderRadius: '9999px',
                    backgroundColor: rgbaToCss(withAlpha(ink.red, 0.78)),
                    pointerEvents: 'none',
                  }}
                />
              )}
            </div>
          )}

          {/* Primary Local Hour Ruler Gutter */}
          <div
            aria-hidden="true"
            onClick={onBackgroundClick}
            style={{
              width: PRIMARY_GUTTER_WIDTH,
              flexShrink: 0,
              position: 'relative',
              height: 24 * HOUR_HEIGHT,
            }}
          >
            {HOURS.map((hour) => (
              <div
                key={hour}
                className="woozy-tabular-nums"
                style={{
                  position: 'absolute',
                  top: hour * HOUR_HEIGHT - 7,
                  width: PRIMARY_GUTTER_WIDTH - 8,
                  textAlign: 'right',
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  lineHeight: smallTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                  whiteSpace: 'nowrap',
                }}
              >
                {formatHourLabel(hour, preferences.clock)}
              </div>
            ))}
          </div>

          {/* Day Columns */}
          <div
            ref={stripRef}
            style={{
              flex: 1,
              minWidth: 0,
              display: 'grid',
              gridTemplateColumns: `repeat(${days.length}, minmax(0, 1fr))`,
              height: 24 * HOUR_HEIGHT,
              position: 'relative',
            }}
          >
            {days.map((day) => {
              const iso = formatIsoDate(day);
              const isToday = isSameLocalDay(day, today);
              return (
                <TimeGridDayColumn
                  key={iso}
                  day={day}
                  dayIso={iso}
                  isToday={isToday}
                  wide={span === 'day'}
                  columnWidth={dayColumnWidth}
                  now={now}
                  calendars={calendars}
                  events={events}
                  clock={preferences.clock}
                  defaultLenMinutes={defaultLenMinutes}
                  todayMs={todayMs}
                  selectedEventId={selectedEventId}
                  editingEventId={eventForm?.eventId ?? null}
                  eventForm={formDayIso === iso ? eventForm : null}
                  sketch={sketch?.dayIso === iso ? sketch : null}
                  resizing={resizing && eventOccursOnDay(resizing.event, day) ? resizing : null}
                  movingEventId={moving?.event.id ?? null}
                  moveGhostOnThisDay={moving?.targetDayIso === iso ? moving : null}
                  taskDropPreview={taskDropPreview?.dayIso === iso ? taskDropPreview : null}
                  squareMarks={squareMarks}
                  onStartSketch={startSketch}
                  onUpdateSketch={updateSketch}
                  onCancelSketch={cancelSketch}
                  onFinishSketch={finishSketch}
                  onClickSlot={clickSlot}
                  onEventClick={clickEvent}
                  onEventContextMenu={openEventMenu}
                  onStartMove={startMove}
                  onUpdateMove={updateMove}
                  onCancelMove={cancelMove}
                  onFinishMove={finishMove}
                  onStartResize={startResize}
                  onUpdateResize={updateResize}
                  onCancelResize={cancelResize}
                  onFinishResize={finishResize}
                  onTaskDragOver={taskDragOver}
                  onTaskDragLeave={taskDragLeave}
                  onTaskDrop={dropTask}
                />
              );
            })}
          </div>
        </div>
      </div>
    </div>
  );
}

// MARK: - Day Header & All-Day Subcomponents

interface DayColumnHeaderButtonProps {
  readonly day: Date;
  readonly isToday: boolean;
  readonly isFocused: boolean;
  readonly squareMarks: boolean;
  readonly onClick: () => void;
}

function DayColumnHeaderButton({
  day,
  isToday,
  isFocused,
  squareMarks,
  onClick,
}: DayColumnHeaderButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const wdTypo = resolveRoleTypography(ink, 'note', isToday ? 600 : 400, 'label');
  const numTypo = resolveRoleTypography(ink, 'note', isToday ? 600 : 400, 'body');
  const outline = ink.style.outline;

  return (
    <div style={{ display: 'flex', alignItems: 'center' }}>
      <button
        type="button"
        onClick={onClick}
        onMouseEnter={() => setHovering(true)}
        onMouseLeave={() => setHovering(false)}
        title="Show this day"
        aria-label={`${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}${isToday ? ', today' : ''}`}
        className="woozy-focusable"
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          gap: SPACE.xs,
          minHeight: HEIGHT.compact,
          paddingLeft: EDGE.word,
          paddingRight: SPACE.hair,
          border: 'none',
          borderRadius: ink.radius.compact,
          backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
          cursor: 'pointer',
          transition: 'background-color 120ms ease-out',
        }}
      >
        <span
          className="woozy-role-label"
          style={{
            fontFamily: wdTypo.fontFamily,
            fontSize: wdTypo.fontSizePx,
            fontWeight: wdTypo.fontWeight,
            letterSpacing: wdTypo.letterSpacingPx,
            lineHeight: wdTypo.lineHeightCss,
            color: rgbaToCss(isToday ? ink.primary : ink.secondary),
          }}
        >
          {SHORT_WEEKDAYS[day.getDay()]}
        </span>
        <span
          className="woozy-tabular-nums"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 26,
            height: 26,
            borderRadius: squareMarks ? 0 : '9999px',
            backgroundColor: isToday
              ? rgbaToCss(ink.accent)
              : isFocused
                ? rgbaToCss(ink.wash)
                : 'transparent',
            border:
              isToday && ink.style.loud !== null && outline
                ? `${Math.min(outline.width, 1.5)}px solid ${rgbaToCss(outline.colour)}`
                : 'none',
            fontFamily: numTypo.fontFamily,
            fontSize: numTypo.fontSizePx,
            fontWeight: numTypo.fontWeight,
            lineHeight: 1,
            color: rgbaToCss(isToday ? ink.onAccent : ink.primary),
          }}
        >
          {day.getDate()}
        </span>
      </button>
    </div>
  );
}

interface AllDayAddCellProps {
  readonly day: Date;
  readonly onClick: (rect: DOMRect) => void;
}

function AllDayAddCell({ day, onClick }: AllDayAddCellProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  return (
    <button
      type="button"
      data-testid={`all-day-add-${formatIsoDate(day)}`}
      aria-label={`New all-day event, ${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}`}
      title="New all-day event"
      onClick={(e) => onClick(e.currentTarget.getBoundingClientRect())}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        width: '100%',
        height: ALL_DAY_ROW_HEIGHT,
        paddingLeft: 6,
        paddingRight: 6,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out',
      }}
    >
      <span style={{ opacity: hovering ? 1 : 0, transition: 'opacity 120ms ease-out', display: 'inline-flex' }}>
        <MailIcon icon="plus" size={ICON_SIZE.inline} weight={600} color={rgbaToCss(ink.secondary)} />
      </span>
    </button>
  );
}

interface AllDayEventChipProps {
  readonly event: CalendarEvent;
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly clock: Preferences['clock'];
  readonly open: boolean;
  readonly editing: boolean;
  readonly openLeading: boolean;
  readonly openTrailing: boolean;
  readonly showTitle: boolean;
  readonly onClick: (rect: DOMRect) => void;
  readonly onContextMenu: (clientX: number, clientY: number) => void;
}

function AllDayEventChip({
  event,
  calendars,
  now,
  clock,
  open,
  editing,
  openLeading,
  openTrailing,
  showTitle,
  onClick,
  onContextMenu,
}: AllDayEventChipProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const color = getCalendarColorRgba(event.calendarId, calendars);
  const past = Date.parse(event.end) <= now.getTime();
  const r = ink.radius.compact;
  const radiusCss = `${openLeading ? 0 : r}px ${openTrailing ? 0 : r}px ${openTrailing ? 0 : r}px ${openLeading ? 0 : r}px`;

  const face = resolveEventFaceStyle({
    ink,
    event,
    color,
    past,
    open,
    hovering,
    radiusCss,
  });
  const smallMedTypo = resolveRoleTypography(ink, 'small', 500, 'body');

  return (
    <button
      type="button"
      onClick={(e) => {
        e.stopPropagation();
        onClick(e.currentTarget.getBoundingClientRect());
      }}
      onContextMenu={(e) => {
        e.preventDefault();
        e.stopPropagation();
        onContextMenu(e.clientX, e.clientY);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      title={`${event.title}, ${formatEventTimeWords(event, now, clock)}`}
      aria-label={`${event.title}, all day${face.look.spoken ? `, ${face.look.spoken}` : ''}`}
      className="woozy-focusable"
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        width: `calc(100% + ${(openLeading ? 2 : 0) + (openTrailing ? 2 : 0)}px)`,
        marginLeft: openLeading ? -2 : 0,
        marginRight: openTrailing ? -2 : 0,
        minHeight: 22,
        padding: '2px 6px',
        paddingLeft: face.isRuledLeadingBar && !openLeading ? 8 : 6,
        overflow: 'hidden',
        cursor: 'pointer',
        textAlign: 'left',
        opacity: editing ? 0.35 : 1,
        ...face.containerStyle,
      }}
    >
      {face.isRuledLeadingBar && !openLeading && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 0,
            top: 0,
            bottom: 0,
            width: 2,
            backgroundColor: face.leadingBarColor,
          }}
        />
      )}
      <span
        style={{
          fontFamily: smallMedTypo.fontFamily,
          fontSize: smallMedTypo.fontSizePx,
          fontWeight: smallMedTypo.fontWeight,
          lineHeight: smallMedTypo.lineHeightCss,
          color: face.titleColor,
          textDecoration: face.look.struck ? 'line-through' : 'none',
          whiteSpace: 'nowrap',
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          opacity: showTitle ? 1 : 0,
        }}
      >
        {event.title}
      </span>
    </button>
  );
}

interface FormAllDayGhostChipProps {
  readonly eventForm: EventFormState;
  readonly calendars: readonly CalendarItem[];
  readonly day: Date;
  readonly firstDay: Date;
  readonly exclusiveEndDay: Date;
  readonly firstShownDay: Date | undefined;
}

function FormAllDayGhostChip({
  eventForm,
  calendars,
  day,
  firstDay,
  exclusiveEndDay,
  firstShownDay,
}: FormAllDayGhostChipProps): React.ReactElement {
  const ink = useInk();
  const color = getCalendarColorRgba(eventForm.calendarId, calendars);
  const ends = getAllDayRunEnds(firstDay, exclusiveEndDay, day, firstShownDay);
  const r = ink.radius.compact;
  const title = eventForm.draft.title.trim();
  const isLoud = ink.style.loud !== null;
  const isRuled = ink.style.cards === 'ruled';
  const printed = eventBlock(ink, color, 1);
  const fill = printed
    ? rgbaToCss(printed.colour)
    : isLoud
      ? rgbaToCss(loudFill(ink, color))
      : isRuled
        ? rgbaToCss(ink.paper)
        : rgbaToCss(withAlpha(color, eventLookTint(ink.isDark) * liftedFill(ink)));
  const fgColor = printed
    ? rgbaToCss(printed.words)
    : isLoud
      ? rgbaToCss(ink.style.loud!.words)
      : rgbaToCss(title ? ink.primary : ink.secondary);
  const edgeColor = printed
    ? printed.edge.a > 0.001
      ? printed.edge
      : printed.words
    : isRuled
      ? calendarMark(ink, color)
      : eventEdge(ink, color);
  const smallMedTypo = resolveRoleTypography(ink, 'small', 500, 'body');

  return (
    <div
      aria-hidden="true"
      style={{
        position: 'relative',
        display: 'flex',
        alignItems: 'center',
        minHeight: 22,
        padding: isRuled ? '2px 6px 2px 9px' : '2px 6px',
        marginLeft: ends.openLeading ? -2 : 0,
        marginRight: ends.openTrailing ? -2 : 0,
        borderRadius: ink.style.squareShapes
          ? 0
          : `${ends.openLeading ? 0 : r}px ${ends.openTrailing ? 0 : r}px ${ends.openTrailing ? 0 : r}px ${ends.openLeading ? 0 : r}px`,
        backgroundColor: fill,
        border: `${STROKE.focus}px solid ${rgbaToCss(edgeColor)}`,
        color: fgColor,
        pointerEvents: 'none',
      }}
    >
      {isRuled && !ends.openLeading && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 0,
            top: 0,
            bottom: 0,
            width: 2.5,
            backgroundColor: rgbaToCss(calendarMark(ink, color)),
          }}
        />
      )}
      <span
        style={{
          fontFamily: smallMedTypo.fontFamily,
          fontSize: smallMedTypo.fontSizePx,
          fontWeight: smallMedTypo.fontWeight,
          lineHeight: smallMedTypo.lineHeightCss,
          whiteSpace: 'nowrap',
          overflow: 'hidden',
          textOverflow: 'ellipsis',
          opacity: ends.showTitle ? 1 : 0,
        }}
      >
        {title || 'New event'}
      </span>
    </div>
  );
}

// MARK: - Single Day Time Column

interface TimeGridDayColumnProps {
  readonly day: Date;
  readonly dayIso: string;
  readonly isToday: boolean;
  readonly wide: boolean;
  readonly columnWidth: number;
  readonly now: Date;
  readonly calendars: readonly CalendarItem[];
  readonly events: readonly CalendarEvent[];
  readonly clock: Preferences['clock'];
  readonly defaultLenMinutes: number;
  readonly todayMs: number;
  readonly selectedEventId: string | null;
  readonly editingEventId: string | null;
  /** Only on the day the form's timed event falls on; null on every other day. */
  readonly eventForm: EventFormState | null;
  readonly sketch: { startMin: number; endMin: number } | null;
  readonly resizing: { event: CalendarEvent; dayStartMs: number; endMin: number } | null;
  readonly movingEventId: string | null;
  readonly moveGhostOnThisDay: {
    event: CalendarEvent;
    startMin: number;
    durationMin: number;
  } | null;
  readonly taskDropPreview: {
    minutes: number;
    title: string;
    durationMinutes: number;
  } | null;
  readonly squareMarks: boolean;
  readonly onStartSketch: (day: Date, startMin: number, endMin: number) => void;
  readonly onUpdateSketch: (endMin: number) => void;
  readonly onCancelSketch: () => void;
  readonly onFinishSketch: (day: Date, startMin: number, endMin: number, rect: DOMRect) => void;
  readonly onClickSlot: (day: Date, snappedMin: number, rect: DOMRect) => void;
  readonly onEventClick: (event: CalendarEvent, rect: DOMRect) => void;
  readonly onEventContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
  readonly onStartMove: (
    event: CalendarEvent,
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onUpdateMove: (
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onCancelMove: () => void;
  readonly onFinishMove: (
    event: CalendarEvent,
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onStartResize: (event: CalendarEvent, dayStartMs: number, initialEndMin: number) => void;
  readonly onUpdateResize: (nextEndMin: number) => void;
  readonly onCancelResize: () => void;
  readonly onFinishResize: (event: CalendarEvent, nextEnd: Date) => void;
  readonly onTaskDragOver: (day: Date, minutes: number, payload: TaskDragPayload) => void;
  readonly onTaskDragLeave: (day: Date) => void;
  readonly onTaskDrop: (day: Date, payload: TaskDragPayload, minutes: number, rect: DOMRect) => void;
}

const TimeGridDayColumn = memo(function TimeGridDayColumn({
  day,
  dayIso,
  isToday,
  wide,
  columnWidth,
  now,
  calendars,
  events,
  clock,
  defaultLenMinutes,
  todayMs,
  selectedEventId,
  editingEventId,
  eventForm,
  sketch,
  resizing,
  movingEventId,
  moveGhostOnThisDay,
  taskDropPreview,
  squareMarks,
  onStartSketch,
  onUpdateSketch,
  onCancelSketch,
  onFinishSketch,
  onClickSlot,
  onEventClick,
  onEventContextMenu,
  onStartMove,
  onUpdateMove,
  onCancelMove,
  onFinishMove,
  onStartResize,
  onUpdateResize,
  onCancelResize,
  onFinishResize,
  onTaskDragOver,
  onTaskDragLeave,
  onTaskDrop,
}: TimeGridDayColumnProps): React.ReactElement {
  const ink = useInk();
  const colRef = useRef<HTMLDivElement | null>(null);
  const [hoverMinutes, setHoverMinutes] = useState<number | null>(null);
  const dragStateRef = useRef<{
    pointerId: number;
    startY: number;
    startMin: number;
    currentMin: number;
    moved: boolean;
  } | null>(null);

  const dayStart = useMemo(() => startOfLocalDay(day), [day]);

  const FORM_GHOST_ID = '__woozy_form_ghost__';

  // C-18: Include active FormGhost inside computeDayEventLayout so it takes an overlap lane cleanly
  const { positioned, formGhost } = useMemo(() => {
    const baseEvents = [...events];
    let ghostMeta: {
      title: string | null;
      range: string;
      color: ReturnType<typeof getCalendarColorRgba>;
      isEdit: boolean;
    } | null = null;

    if (eventForm && eventForm.open && !eventForm.draft.isAllDay) {
      const s = new Date(eventForm.draft.start);
      const e = new Date(eventForm.draft.end);
      if (Number.isFinite(s.getTime()) && Number.isFinite(e.getTime()) && isSameLocalDay(s, day)) {
        const endMs = Math.max(e.getTime(), s.getTime() + 15 * 60_000);
        ghostMeta = {
          title: eventForm.draft.title.trim() || null,
          range: formatShortTimeRange(s, new Date(endMs), clock),
          color: getCalendarColorRgba(eventForm.calendarId, calendars),
          isEdit: eventForm.mode === 'edit',
        };
        const filtered =
          eventForm.mode === 'edit' && eventForm.eventId
            ? baseEvents.filter((ev) => ev.id !== eventForm.eventId)
            : baseEvents;
        filtered.push({
          id: FORM_GHOST_ID,
          eventId: FORM_GHOST_ID,
          calendarId: eventForm.calendarId,
          accountEmail: eventForm.accountEmail,
          title: eventForm.draft.title.trim() || 'New event',
          start: s.toISOString(),
          end: new Date(endMs).toISOString(),
          isAllDay: false,
          location: null,
          notes: null,
          webUrl: null,
          isRecurring: false,
          originalStart: null,
          isFree: eventForm.draft.showAsFree,
          guestCount: 0,
          myResponse: null,
          meetingUrl: null,
          alertMinutes: null,
          iCalUid: null,
          recurringEventId: null,
          canChange: true,
        });
        const allPlaced = computeDayEventLayout(filtered, day, columnWidth, {
          hourHeight: HOUR_HEIGHT,
          inset: 2,
        });
        const ghostPlaced = allPlaced.find((p) => p.id === FORM_GHOST_ID) ?? null;
        // Keep the original editing event in positioned (faded) if editing
        const realPositioned =
          eventForm.mode === 'edit' && eventForm.eventId
            ? computeDayEventLayout(baseEvents, day, columnWidth, {
                hourHeight: HOUR_HEIGHT,
                inset: 2,
              })
            : allPlaced.filter((p) => p.id !== FORM_GHOST_ID);
        return {
          positioned: realPositioned,
          formGhost: ghostPlaced
            ? {
                ...ghostMeta,
                top: ghostPlaced.top,
                height: ghostPlaced.height,
                x: ghostPlaced.x,
                width: ghostPlaced.width,
              }
            : null,
        };
      }
    }

    return {
      positioned: computeDayEventLayout(baseEvents, day, columnWidth, {
        hourHeight: HOUR_HEIGHT,
        inset: 2,
      }),
      formGhost: null,
    };
  }, [events, eventForm, day, columnWidth, clock, calendars]);

  const yToQuarterMinutes = (clientY: number): number => {
    const el = colRef.current;
    if (!el) return 9 * 60;
    const rect = el.getBoundingClientRect();
    const relY = Math.max(0, Math.min(24 * HOUR_HEIGHT - 1, clientY - rect.top));
    return Math.min(23 * 60 + 45, Math.max(0, Math.floor((relY / HOUR_HEIGHT) * 4) * 15));
  };

  const yToHalfMinutes = (clientY: number): number => {
    const el = colRef.current;
    if (!el) return 9 * 60;
    const rect = el.getBoundingClientRect();
    const relY = Math.max(0, Math.min(24 * HOUR_HEIGHT - 1, clientY - rect.top));
    return Math.min(23 * 60 + 30, Math.max(0, Math.floor((relY / HOUR_HEIGHT) * 2) * 30));
  };

  const makeSlotRect = (startMin: number, durationMin: number): DOMRect => {
    const el = colRef.current;
    const colRect = el?.getBoundingClientRect() ?? new DOMRect(0, 0, columnWidth, 24 * HOUR_HEIGHT);
    const top = colRect.top + (startMin / 60) * HOUR_HEIGHT;
    const height = Math.max((durationMin / 60) * HOUR_HEIGHT - 2, 24);
    return new DOMRect(colRect.left + 2, top, Math.max(colRect.width - 4, 40), height);
  };

  const handleEmptyPointerDown = (e: React.PointerEvent<HTMLDivElement>): void => {
    if (e.button !== 0) return;
    const startMin = yToQuarterMinutes(e.clientY);
    dragStateRef.current = {
      pointerId: e.pointerId,
      startY: e.clientY,
      startMin,
      currentMin: Math.min(24 * 60, startMin + 30),
      moved: false,
    };
    e.currentTarget.setPointerCapture?.(e.pointerId);
  };

  const handleEmptyPointerMove = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = dragStateRef.current;
    if (!drag) {
      setHoverMinutes(yToQuarterMinutes(e.clientY));
      return;
    }
    const dy = Math.abs(e.clientY - drag.startY);
    const nextMin = Math.min(24 * 60, Math.max(0, Math.round((yToQuarterMinutes(e.clientY) + 15) / 15) * 15));
    if (dy >= 6) {
      if (!drag.moved) {
        drag.moved = true;
        setHoverMinutes(null);
        onStartSketch(day, drag.startMin, nextMin);
      } else {
        onUpdateSketch(nextMin);
      }
      drag.currentMin = nextMin;
    }
  };

  const handleEmptyPointerUp = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = dragStateRef.current;
    if (!drag) return;
    dragStateRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    if (drag.moved) {
      const a = Math.min(drag.startMin, drag.currentMin);
      const b = Math.max(drag.startMin, drag.currentMin);
      onFinishSketch(day, a, b, makeSlotRect(a, Math.max(b - a, 15)));
    } else {
      const snapped = yToHalfMinutes(e.clientY);
      onClickSlot(day, snapped, makeSlotRect(snapped, defaultLenMinutes));
    }
  };

  const handleEmptyPointerCancel = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = dragStateRef.current;
    if (!drag) return;
    dragStateRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    setHoverMinutes(null);
    onCancelSketch();
  };

  const handleDragOver = (e: React.DragEvent<HTMLDivElement>): void => {
    if (!e.dataTransfer.types.includes(CALENDAR_TASK_DND_MIME)) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'copy';
    const minutes = yToQuarterMinutes(e.clientY);
    const activeDrag = getActiveTaskDrag();
    const title = activeDrag?.title || e.dataTransfer.getData('text/plain') || 'Task';
    onTaskDragOver(day, minutes, {
      taskId: activeDrag?.taskId ?? 0,
      title,
      estimatedMinutes: activeDrag?.estimatedMinutes ?? null,
    });
  };

  const handleDrop = (e: React.DragEvent<HTMLDivElement>): void => {
    const raw = e.dataTransfer.getData(CALENDAR_TASK_DND_MIME);
    const activeDrag = getActiveTaskDrag();
    setActiveTaskDrag(null);
    if (!raw && !activeDrag) return;
    e.preventDefault();
    try {
      const payload = raw ? (JSON.parse(raw) as TaskDragPayload) : activeDrag!;
      const minutes = yToQuarterMinutes(e.clientY);
      const dur = payload.estimatedMinutes ?? defaultLenMinutes;
      onTaskDrop(day, payload, minutes, makeSlotRect(minutes, dur));
    } catch {
      onTaskDragLeave(day);
    }
  };

  // Current time red line position
  const nowY = isToday
    ? (now.getHours() + now.getMinutes() / 60) * HOUR_HEIGHT
    : null;

  const todayTintAlpha = (ink.isDark ? 0.07 : 0.035) * eventFill(ink);
  const tinyMedTypo = resolveRoleTypography(ink, 'tiny', 500, 'body');
  const homeColor = getCalendarColorRgba(calendars[0]?.id ?? 'primary', calendars);

  return (
    <div
      ref={colRef}
      data-testid={`day-column-${dayIso}`}
      onDragOver={handleDragOver}
      onDragLeave={() => onTaskDragLeave(day)}
      onDrop={handleDrop}
      style={{
        position: 'relative',
        height: 24 * HOUR_HEIGHT,
        borderLeft: `var(--ink-hairline) solid ${rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.7))}`,
        backgroundColor: isToday
          ? rgbaToCss(withAlpha(ink.accent, todayTintAlpha))
          : 'transparent',
      }}
    >
      {/* Empty Slot Interactive Background (Click or Drag to create event) */}
      <div
        role="button"
        tabIndex={-1}
        aria-label={`Click or drag to add an event on ${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}`}
        title="Click or drag to add an event"
        data-testid={`empty-slot-${dayIso}`}
        onPointerDown={handleEmptyPointerDown}
        onPointerMove={handleEmptyPointerMove}
        onPointerUp={handleEmptyPointerUp}
        onPointerCancel={handleEmptyPointerCancel}
        onPointerLeave={() => {
          if (!dragStateRef.current) setHoverMinutes(null);
        }}
        style={{
          position: 'absolute',
          inset: 0,
          cursor: 'pointer',
          touchAction: 'none',
        }}
      />

      {/* Hover Time Line Indicator */}
      {hoverMinutes !== null && !sketch && !resizing && (
        <div
          aria-hidden="true"
          style={{
            position: 'absolute',
            top: (hoverMinutes / 60) * HOUR_HEIGHT - 7,
            left: 0,
            right: 0,
            display: 'flex',
            alignItems: 'center',
            gap: 4,
            pointerEvents: 'none',
            zIndex: 4,
          }}
        >
          <span
            className="woozy-tabular-nums"
            style={{
              padding: '0 4px',
              borderRadius: 9999,
              backgroundColor: rgbaToCss(ink.paper),
              fontFamily: tinyMedTypo.fontFamily,
              fontSize: tinyMedTypo.fontSizePx,
              fontWeight: tinyMedTypo.fontWeight,
              lineHeight: tinyMedTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
              whiteSpace: 'nowrap',
            }}
          >
            {formatClock(
              new Date(
                day.getFullYear(),
                day.getMonth(),
                day.getDate(),
                Math.floor(hoverMinutes / 60),
                hoverMinutes % 60
              ),
              clock
            )}
          </span>
          <span
            style={{
              flex: 1,
              height: 'var(--ink-hairline)',
              backgroundColor: rgbaToCss(withAlpha(ink.secondary, 0.45)),
            }}
          />
        </div>
      )}

      {/* Timed Events with Exact Cascading Overlap Layout */}
      {positioned.map((item) => {
        const isEditing = editingEventId === item.event.id;
        const isMovingThis = movingEventId === item.event.id;
        const isResizingThis = resizing?.event.id === item.event.id;
        const effectiveHeight = isResizingThis
          ? Math.max((resizing.endMin / 60) * HOUR_HEIGHT - item.top - 2, 18)
          : item.height;

        return (
          <TimedEventBlock
            key={item.id}
            item={item}
            height={effectiveHeight}
            wide={wide}
            past={Date.parse(item.event.end) < now.getTime()}
            todayMs={todayMs}
            clock={clock}
            color={getCalendarColorRgba(item.event.calendarId, calendars)}
            changeable={canEditEvent(item.event, calendars)}
            open={selectedEventId === item.event.id}
            faded={isEditing || isMovingThis}
            colRef={colRef}
            dayStartMs={dayStart.getTime()}
            onClick={onEventClick}
            onContextMenu={onEventContextMenu}
            onStartMove={onStartMove}
            onUpdateMove={onUpdateMove}
            onCancelMove={onCancelMove}
            onFinishMove={onFinishMove}
            onStartResize={onStartResize}
            onUpdateResize={onUpdateResize}
            onCancelResize={onCancelResize}
            onFinishResize={onFinishResize}
          />
        );
      })}

      {/* C-8: Translucent MoveGhost while dragging a timed event across times or days */}
      {moveGhostOnThisDay && (
        <GhostEventBlock
          testId="calendar-move-ghost"
          title={moveGhostOnThisDay.event.title}
          range={formatShortTimeRange(
            new Date(dayStart.getTime() + moveGhostOnThisDay.startMin * 60_000),
            new Date(
              dayStart.getTime() +
                (moveGhostOnThisDay.startMin + moveGhostOnThisDay.durationMin) * 60_000
            ),
            clock
          )}
          color={getCalendarColorRgba(moveGhostOnThisDay.event.calendarId, calendars)}
          top={(moveGhostOnThisDay.startMin / 60) * HOUR_HEIGHT}
          height={Math.max((moveGhostOnThisDay.durationMin / 60) * HOUR_HEIGHT - 2, 20)}
          solidBackdrop
        />
      )}

      {/* Drag-Sketch Ghost */}
      {sketch && (
        <GhostEventBlock
          title={null}
          range={formatShortTimeRange(
            new Date(dayStart.getTime() + Math.min(sketch.startMin, sketch.endMin) * 60_000),
            new Date(
              dayStart.getTime() +
                Math.max(Math.max(sketch.startMin, sketch.endMin), Math.min(sketch.startMin, sketch.endMin) + 15) *
                  60_000
            ),
            clock
          )}
          color={homeColor}
          top={(Math.min(sketch.startMin, sketch.endMin) / 60) * HOUR_HEIGHT}
          height={Math.max(
            (Math.max(Math.abs(sketch.endMin - sketch.startMin), 15) / 60) * HOUR_HEIGHT - 2,
            18
          )}
          solidBackdrop={false}
        />
      )}

      {/* Task Drag-Drop Preview Ghost */}
      {taskDropPreview && (
        <GhostEventBlock
          title={taskDropPreview.title}
          range={formatShortTimeRange(
            new Date(dayStart.getTime() + taskDropPreview.minutes * 60_000),
            new Date(
              dayStart.getTime() +
                (taskDropPreview.minutes + taskDropPreview.durationMinutes) * 60_000
            ),
            clock
          )}
          color={homeColor}
          top={(taskDropPreview.minutes / 60) * HOUR_HEIGHT}
          height={Math.max((taskDropPreview.durationMinutes / 60) * HOUR_HEIGHT - 2, 22)}
          solidBackdrop={false}
        />
      )}

      {/* Live FormGhost while creating/editing a timed event (participates in overlap lanes per C-18) */}
      {formGhost && (
        <GhostEventBlock
          title={formGhost.title}
          range={formGhost.range}
          color={formGhost.color}
          left={formGhost.x}
          width={formGhost.width}
          top={formGhost.top}
          height={formGhost.height}
          solidBackdrop={formGhost.isEdit}
        />
      )}

      {/* Crisp Live Red Now Line & Dot on Today */}
      {nowY !== null && (
        <div
          aria-hidden="true"
          data-testid="calendar-now-line"
          style={{
            position: 'absolute',
            top: nowY - 3.5,
            left: -3,
            right: 0,
            display: 'flex',
            alignItems: 'center',
            pointerEvents: 'none',
            zIndex: 30,
          }}
        >
          <span
            style={{
              width: 7,
              height: 7,
              borderRadius: squareMarks ? 0 : '9999px',
              backgroundColor: rgbaToCss(ink.red),
              flexShrink: 0,
            }}
          />
          <span
            style={{
              flex: 1,
              height: 1.5,
              backgroundColor: rgbaToCss(ink.red),
            }}
          />
        </div>
      )}
    </div>
  );
});

// MARK: - Timed Event Block

interface TimedEventBlockProps {
  readonly item: PositionedDayEvent;
  readonly height: number;
  readonly wide: boolean;
  readonly past: boolean;
  /** The start of today, for the words of the day in the tooltip. */
  readonly todayMs: number;
  readonly clock: Preferences['clock'];
  readonly color: ReturnType<typeof getCalendarColorRgba>;
  readonly changeable: boolean;
  readonly open: boolean;
  readonly faded: boolean;
  readonly colRef: React.RefObject<HTMLDivElement | null>;
  readonly dayStartMs: number;
  readonly onClick: (event: CalendarEvent, rect: DOMRect) => void;
  readonly onContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
  readonly onStartMove: (
    event: CalendarEvent,
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onUpdateMove: (
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onCancelMove: () => void;
  readonly onFinishMove: (
    event: CalendarEvent,
    clientX: number,
    clientY: number,
    grabOffsetMin: number,
    durationMin: number
  ) => void;
  readonly onStartResize: (event: CalendarEvent, dayStartMs: number, initialEndMin: number) => void;
  readonly onUpdateResize: (nextEndMin: number) => void;
  readonly onCancelResize: () => void;
  readonly onFinishResize: (event: CalendarEvent, nextEnd: Date) => void;
}

/** Two sets of props draw the same block: a refresh that brings the same event back as a new object draws nothing. */
export function sameEventBlock(a: TimedEventBlockProps, b: TimedEventBlockProps): boolean {
  const { item: itemA, color: colorA, ...restA } = a;
  const { item: itemB, color: colorB, ...restB } = b;
  const { event: eventA, ...placeA } = itemA;
  const { event: eventB, ...placeB } = itemB;
  return (
    sameValues(restA, restB) &&
    sameValues(placeA, placeB) &&
    sameValues(eventA, eventB) &&
    sameValues(colorA, colorB)
  );
}

const TimedEventBlock = memo(function TimedEventBlock({
  item,
  height,
  wide,
  past,
  todayMs,
  clock,
  color,
  changeable,
  open,
  faded,
  colRef,
  dayStartMs,
  onClick,
  onContextMenu,
  onStartMove,
  onUpdateMove,
  onCancelMove,
  onFinishMove,
  onStartResize,
  onUpdateResize,
  onCancelResize,
  onFinishResize,
}: TimedEventBlockProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const { event } = item;

  const face = resolveEventFaceStyle({
    ink,
    event,
    color,
    past,
    open,
    hovering,
    cascaded: item.liesOver,
  });

  const smallMedTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const range = formatShortTimeRange(new Date(event.start), new Date(event.end), clock);
  const detailLine = wide && event.location ? `${range}, ${event.location}` : range;
  const showDetail = height >= 36;
  const titleLines = height >= 56 ? 3 : height >= 34 ? 2 : 1;

  const resizeRef = useRef<{ startMin: number; lastEndMin: number } | null>(null);
  const moveDragRef = useRef<{
    pointerId: number;
    startX: number;
    startY: number;
    grabOffsetMin: number;
    durationMin: number;
    moved: boolean;
  } | null>(null);
  const suppressClickAfterDragRef = useRef(false);

  const handleBodyPointerDown = (e: React.PointerEvent<HTMLDivElement>): void => {
    if (!changeable || e.button !== 0) return;
    const rawDuration = Math.max(
      15,
      Math.round((Date.parse(event.end) - Date.parse(event.start)) / 60_000)
    );
    const blockRect = e.currentTarget.getBoundingClientRect();
    const grabOffsetMin = Math.max(
      0,
      Math.min(rawDuration, Math.round(((e.clientY - blockRect.top) / HOUR_HEIGHT) * 60))
    );
    moveDragRef.current = {
      pointerId: e.pointerId,
      startX: e.clientX,
      startY: e.clientY,
      grabOffsetMin,
      durationMin: rawDuration,
      moved: false,
    };
  };

  const handleBodyPointerMove = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = moveDragRef.current;
    if (!drag) return;
    const dist = Math.hypot(e.clientX - drag.startX, e.clientY - drag.startY);
    if (!drag.moved && dist >= 6) {
      drag.moved = true;
      e.currentTarget.setPointerCapture?.(drag.pointerId);
      onStartMove(event, e.clientX, e.clientY, drag.grabOffsetMin, drag.durationMin);
    } else if (drag.moved) {
      onUpdateMove(e.clientX, e.clientY, drag.grabOffsetMin, drag.durationMin);
    }
  };

  const handleBodyPointerUp = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = moveDragRef.current;
    if (!drag) return;
    moveDragRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    if (drag.moved) {
      suppressClickAfterDragRef.current = true;
      onFinishMove(event, e.clientX, e.clientY, drag.grabOffsetMin, drag.durationMin);
    }
  };

  const handleBodyPointerCancel = (e: React.PointerEvent<HTMLDivElement>): void => {
    const drag = moveDragRef.current;
    if (!drag) return;
    moveDragRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    if (drag.moved) {
      onCancelMove();
    }
  };

  const handleResizePointerDown = (e: React.PointerEvent<HTMLDivElement>): void => {
    if (!changeable || e.button !== 0) return;
    e.stopPropagation();
    e.preventDefault();
    const startMin = Math.round((item.startMs - dayStartMs) / 60_000);
    const initialEndMin = Math.round((item.endMs - dayStartMs) / 60_000);
    resizeRef.current = { startMin, lastEndMin: initialEndMin };
    e.currentTarget.setPointerCapture?.(e.pointerId);
    onStartResize(event, dayStartMs, initialEndMin);
  };

  const handleResizePointerMove = (e: React.PointerEvent<HTMLDivElement>): void => {
    const state = resizeRef.current;
    const colEl = colRef.current;
    if (!state || !colEl) return;
    e.stopPropagation();
    const relY = e.clientY - colEl.getBoundingClientRect().top;
    const rawMin = Math.round(((relY / HOUR_HEIGHT) * 60) / 15) * 15;
    const clampedEnd = Math.min(24 * 60, Math.max(state.startMin + 15, rawMin));
    state.lastEndMin = clampedEnd;
    onUpdateResize(clampedEnd);
  };

  const handleResizePointerUp = (e: React.PointerEvent<HTMLDivElement>): void => {
    const state = resizeRef.current;
    if (!state) return;
    e.stopPropagation();
    resizeRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    const nextEnd = new Date(dayStartMs + state.lastEndMin * 60_000);
    onFinishResize(event, nextEnd);
  };

  const handleResizePointerCancel = (e: React.PointerEvent<HTMLDivElement>): void => {
    if (!resizeRef.current) return;
    e.stopPropagation();
    resizeRef.current = null;
    if (e.currentTarget.hasPointerCapture?.(e.pointerId)) {
      e.currentTarget.releasePointerCapture(e.pointerId);
    }
    onCancelResize();
  };

  return (
    <div
      role="button"
      tabIndex={0}
      data-testid={`event-block-${event.id}`}
      data-cascaded={item.liesOver ? 'true' : 'false'}
      data-event-ruled={face.isRuledLeadingBar ? 'true' : 'false'}
      data-event-dashed={face.look.dashed ? 'true' : 'false'}
      aria-label={`${event.title}, ${range}${event.location ? `, ${event.location}` : ''}${event.meetingUrl ? ', video call' : ''}${face.look.spoken ? `, ${face.look.spoken}` : ''}`}
      title={`${event.title}, ${formatEventTimeWords(event, new Date(todayMs), clock)}${event.location ? `, ${event.location}` : ''}`}
      onPointerDown={handleBodyPointerDown}
      onPointerMove={handleBodyPointerMove}
      onPointerUp={handleBodyPointerUp}
      onPointerCancel={handleBodyPointerCancel}
      onClick={(e) => {
        e.stopPropagation();
        if (suppressClickAfterDragRef.current) {
          suppressClickAfterDragRef.current = false;
          return;
        }
        onClick(event, e.currentTarget.getBoundingClientRect());
      }}
      onKeyDown={(e) => {
        if (e.key === 'Enter' || e.key === ' ') {
          e.preventDefault();
          e.stopPropagation();
          onClick(event, e.currentTarget.getBoundingClientRect());
        }
      }}
      onContextMenu={(e) => {
        e.preventDefault();
        e.stopPropagation();
        onContextMenu(event, e.clientX, e.clientY);
      }}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        position: 'absolute',
        left: item.x,
        top: item.top,
        width: item.width,
        height,
        zIndex: 10 + item.layer,
        paddingLeft: face.isRuledLeadingBar ? 8 : 6,
        paddingRight: 6,
        paddingTop: height > 26 ? SPACE.xs : 1,
        paddingBottom: height > 26 ? SPACE.xs : 1,
        overflow: 'hidden',
        cursor: 'pointer',
        opacity: faded ? 0.35 : 1,
        display: 'flex',
        flexDirection: 'column',
        gap: 1,
        transition: 'box-shadow 120ms ease-out, border-color 120ms ease-out',
        ...face.containerStyle,
      }}
    >
      {/* Noir / Ruled style: crisp 2px colored leading rule */}
      {face.isRuledLeadingBar && (
        <span
          aria-hidden="true"
          data-testid={`event-leading-rule-${event.id}`}
          style={{
            position: 'absolute',
            left: 0,
            top: 0,
            bottom: 0,
            width: 2,
            backgroundColor: face.leadingBarColor,
            pointerEvents: 'none',
          }}
        />
      )}

      {/* Title Line (+ optional meeting video dot) */}
      <div
        style={{
          display: 'flex',
          alignItems: 'baseline',
          gap: SPACE.xs,
          minWidth: 0,
        }}
      >
        {event.meetingUrl && (
          <svg
            aria-hidden="true"
            width={10}
            height={10}
            viewBox="0 0 16 16"
            fill={face.metaColor}
            style={{ flexShrink: 0, transform: 'translateY(1px)' }}
          >
            <rect x="1.5" y="4" width="9" height="8" rx="1.5" />
            <polygon points="11.2,6.5 14.8,4.3 14.8,11.7 11.2,9.5" />
          </svg>
        )}
        <span
          style={{
            fontFamily: smallMedTypo.fontFamily,
            fontSize: smallMedTypo.fontSizePx,
            fontWeight: smallMedTypo.fontWeight,
            lineHeight: smallMedTypo.lineHeightCss,
            color: face.titleColor,
            textDecoration: face.look.struck ? 'line-through' : 'none',
            display: '-webkit-box',
            WebkitLineClamp: titleLines,
            WebkitBoxOrient: 'vertical',
            overflow: 'hidden',
            wordBreak: 'break-word',
          }}
        >
          {event.title}
        </span>
      </div>

      {/* Time (& Place in Day view) */}
      {showDetail && (
        <div
          className="woozy-tabular-nums"
          style={{
            fontFamily: tinyTypo.fontFamily,
            fontSize: tinyTypo.fontSizePx,
            lineHeight: tinyTypo.lineHeightCss,
            color: face.metaColor,
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {detailLine}
        </div>
      )}

      {/* Bottom 6px Resize Edge for editable events */}
      {changeable && (
        <div
          aria-hidden="true"
          onPointerDown={handleResizePointerDown}
          onPointerMove={handleResizePointerMove}
          onPointerUp={handleResizePointerUp}
          onPointerCancel={handleResizePointerCancel}
          onClick={(e) => e.stopPropagation()}
          style={{
            position: 'absolute',
            left: 0,
            right: 0,
            bottom: 0,
            height: 6,
            cursor: 'ns-resize',
            touchAction: 'none',
          }}
        />
      )}
    </div>
  );
}, sameEventBlock);

// MARK: - Ghost Block (Sketch / Form / Task Drop)

interface GhostEventBlockProps {
  readonly testId?: string;
  readonly title: string | null;
  readonly range: string;
  readonly color: { readonly r: number; readonly g: number; readonly b: number; readonly a: number };
  readonly left?: number;
  readonly width?: number;
  readonly top: number;
  readonly height: number;
  readonly solidBackdrop: boolean;
}

function GhostEventBlock({
  testId,
  title,
  range,
  color,
  left,
  width,
  top,
  height,
  solidBackdrop,
}: GhostEventBlockProps): React.ReactElement {
  const ink = useInk();
  const isLoud = ink.style.loud !== null;
  const isRuled = ink.style.cards === 'ruled';
  const printed = eventBlock(ink, color, 1);
  const smallMedTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', title ? 400 : 600, 'body');
  const tintCss = printed
    ? rgbaToCss(printed.colour)
    : isLoud
      ? rgbaToCss(loudFill(ink, color))
      : isRuled
        ? rgbaToCss(ink.paper)
        : rgbaToCss(withAlpha(color, eventLookTint(ink.isDark) * liftedFill(ink)));
  const bg =
    solidBackdrop && !isLoud && !printed && !isRuled
      ? `linear-gradient(${tintCss}, ${tintCss}), ${rgbaToCss(ink.paper)}`
      : tintCss;
  const edgeCol = printed
    ? printed.edge.a > 0.001
      ? printed.edge
      : printed.words
    : isRuled
      ? calendarMark(ink, color)
      : eventEdge(ink, color);
  const titleFg = printed
    ? rgbaToCss(printed.words)
    : isLoud
      ? rgbaToCss(ink.style.loud!.words)
      : rgbaToCss(ink.primary);
  const rangeFg = printed
    ? rgbaToCss(withAlpha(printed.words, title ? 0.82 : 1))
    : isLoud
      ? rgbaToCss(ink.style.loud!.words)
      : rgbaToCss(title ? ink.secondary : ink.primary);

  return (
    <div
      data-testid={testId}
      aria-hidden="true"
      style={{
        position: 'absolute',
        left: left !== undefined ? left : 2,
        right: width !== undefined ? undefined : 2,
        width: width !== undefined ? width : undefined,
        top,
        height,
        zIndex: 25,
        padding: `${height > 26 ? 4 : 1}px 6px ${height > 26 ? 4 : 1}px ${isRuled ? 9 : 6}px`,
        borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
        background: bg,
        border: `${STROKE.focus}px solid ${rgbaToCss(edgeCol)}`,
        boxShadow: 'var(--shadow-floating)',
        pointerEvents: 'none',
        overflow: 'hidden',
        display: 'flex',
        flexDirection: 'column',
        gap: 1,
      }}
    >
      {isRuled && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            left: 0,
            top: 0,
            bottom: 0,
            width: 2.5,
            backgroundColor: rgbaToCss(calendarMark(ink, color)),
          }}
        />
      )}
      {title && (
        <span
          style={{
            fontFamily: smallMedTypo.fontFamily,
            fontSize: smallMedTypo.fontSizePx,
            fontWeight: smallMedTypo.fontWeight,
            lineHeight: smallMedTypo.lineHeightCss,
            color: titleFg,
            whiteSpace: 'nowrap',
            overflow: 'hidden',
            textOverflow: 'ellipsis',
          }}
        >
          {title}
        </span>
      )}
      <span
        className="woozy-tabular-nums"
        style={{
          fontFamily: tinyTypo.fontFamily,
          fontSize: tinyTypo.fontSizePx,
          fontWeight: tinyTypo.fontWeight,
          lineHeight: tinyTypo.lineHeightCss,
          color: rangeFg,
          whiteSpace: 'nowrap',
        }}
      >
        {range}
      </span>
    </div>
  );
}
