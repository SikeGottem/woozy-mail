// Crisp 5/6-row MonthGridView with themed dot+title event rows, all-day bars, +N more overflow popover, day-switch header clicks, and quick slot creation.
import React, { memo, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import { EmptyState, FloatingCard, IconButton, TextButton } from '../../components/ui';
import {
  calendarMark,
  eventEdge,
  isSquareMark,
  loudFill,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import type { CalendarEvent, CalendarItem, Preferences } from '../../types/models';
import { getSpanDays } from '../../utils/calendarLayout';
import { formatIsoDate, startOfLocalDay } from '../../utils/dateParser';
import { sameValues } from '../../utils/keepUnchanged';
import { useStableCallback } from '../../utils/useStableCallback';
import {
  canEditEvent,
  computeEventLook,
  eventOccursOnDay,
  formatClock,
  formatEventTimeWords,
  getCalendarColorRgba,
  getWeekdayShortNames,
  isSameLocalDay,
  LONG_WEEKDAYS,
  placeCardBeside,
  resolveEventFaceStyle,
  SHORT_MONTHS,
  type RectBox,
} from './calendarHelpers';

const MONTH_EVENT_DND_MIME = 'application/x-woozy-month-event';

export interface MonthGridViewProps {
  readonly anchorDate: Date;
  readonly now: Date;
  readonly calendars: readonly CalendarItem[];
  readonly events: readonly CalendarEvent[];
  readonly preferences: Preferences;
  readonly selectedEventId: string | null;
  readonly sheetRef: React.RefObject<HTMLDivElement | null>;
  readonly hasHiddenEventsInSpan?: boolean;
  readonly onShowAllCalendars?: () => void;
  readonly onHeaderBottomChange: (bottomPx: number) => void;
  readonly onShowDay: (day: Date) => void;
  readonly onCreateOnDay: (day: Date, anchor: RectBox) => void;
  readonly onEventClick: (event: CalendarEvent, anchor: RectBox) => void;
  readonly onEventContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
  readonly onMoveEvent?: (event: CalendarEvent, nextStart: Date, nextEnd: Date) => void;
  readonly onOpenNewDefault: () => void;
}

export function MonthGridView({
  anchorDate,
  now,
  calendars,
  events,
  preferences,
  selectedEventId,
  sheetRef,
  hasHiddenEventsInSpan = false,
  onShowAllCalendars,
  onHeaderBottomChange,
  onShowDay,
  onCreateOnDay,
  onEventClick,
  onEventContextMenu,
  onMoveEvent,
  onOpenNewDefault,
}: MonthGridViewProps): React.ReactElement {
  const ink = useInk();
  const headerRef = useRef<HTMLDivElement | null>(null);
  const gridRef = useRef<HTMLDivElement | null>(null);
  const [gridHeight, setGridHeight] = useState(540);
  const [overflowDay, setOverflowDay] = useState<{
    day: Date;
    anchor: RectBox;
  } | null>(null);
  const [draggingEvent, setDraggingEvent] = useState<CalendarEvent | null>(null);
  const [dropTargetIso, setDropTargetIso] = useState<string | null>(null);

  const todayMs = startOfLocalDay(now).getTime();
  const today = useMemo(() => new Date(todayMs), [todayMs]);
  // The clock ticks twice a minute, but a month looks different only once an event ends or the day does.
  const endedCount = useMemo(
    () => events.reduce((count, ev) => (Date.parse(ev.end) <= now.getTime() ? count + 1 : count), 0),
    [events, now]
  );
  // eslint-disable-next-line react-hooks/exhaustive-deps
  const shownNow = useMemo(() => now, [endedCount, todayMs]);
  const weekdayNames = useMemo(
    () => getWeekdayShortNames(preferences.weekStart),
    [preferences.weekStart]
  );

  // Build 5 or 6 week rows (drop 6th row when it belongs wholly to the next month)
  const anchorYear = anchorDate.getFullYear();
  const monthIndex = anchorDate.getMonth();
  const { days, rowCount } = useMemo(() => {
    const all42 = getSpanDays(new Date(anchorYear, monthIndex, 1), 'month', {
      weekStart: preferences.weekStart,
    });
    const lastRowHasMonthDay = all42.slice(35, 42).some((d) => d.getMonth() === monthIndex);
    const trimmed = lastRowHasMonthDay ? all42 : all42.slice(0, 35);
    return { days: trimmed, rowCount: trimmed.length / 7 };
  }, [anchorYear, monthIndex, preferences.weekStart]);

  // Measure header bottom and grid height for crisp dynamic row overflow calculation
  useLayoutEffect(() => {
    const measure = (): void => {
      if (headerRef.current && sheetRef.current) {
        const hRect = headerRef.current.getBoundingClientRect();
        const sRect = sheetRef.current.getBoundingClientRect();
        onHeaderBottomChange(Math.max(0, hRect.bottom - sRect.top));
      }
      if (gridRef.current) {
        const h = gridRef.current.getBoundingClientRect().height;
        if (h > 0) setGridHeight(h);
      }
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const ro = new ResizeObserver(measure);
    if (headerRef.current) ro.observe(headerRef.current);
    if (gridRef.current) ro.observe(gridRef.current);
    return () => ro.disconnect();
  }, [sheetRef, onHeaderBottomChange, rowCount]);

  // Close overflow popover on month change or Esc
  useEffect(() => {
    setOverflowDay(null);
  }, [anchorDate]);

  useEffect(() => {
    if (!overflowDay) return;
    const onKey = (e: KeyboardEvent): void => {
      if (e.key === 'Escape') {
        e.preventDefault();
        e.stopPropagation();
        setOverflowDay(null);
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [overflowDay]);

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

  // Pre-group sorted agenda events per day (all-day first, then chronological timed events)
  const eventsByDayIso = useMemo(() => {
    const map = new Map<string, CalendarEvent[]>();
    for (const day of days) {
      const iso = formatIsoDate(day);
      const dayEvents = events
        .filter((ev) => eventOccursOnDay(ev, day))
        .sort((a, b) => {
          if (a.isAllDay !== b.isAllDay) return a.isAllDay ? -1 : 1;
          const diff = Date.parse(a.start) - Date.parse(b.start);
          if (diff !== 0) return diff;
          return a.title.localeCompare(b.title);
        });
      map.set(iso, dayEvents);
    }
    return map;
  }, [days, events]);

  const hasAnyMonthEvent = useMemo(() => {
    for (const list of eventsByDayIso.values()) {
      if (list.length > 0) return true;
    }
    return false;
  }, [eventsByDayIso]);

  const rowHeight = gridHeight / Math.max(rowCount, 5);
  // Reserve 32px for day number + 18px for "+N more" line, 20px per event row, capped 1..4
  const maxRowsPerCell = Math.max(1, Math.min(4, Math.floor((rowHeight - 50) / 20)));

  // One set of handlers for every cell, the same at each draw, so a cell is drawn again only when it looks different.
  const showDay = useStableCallback(onShowDay);
  const createOnDay = useStableCallback((day: Date, rect: DOMRect): void =>
    onCreateOnDay(day, toSheetRect(rect))
  );
  const openEvent = useStableCallback((ev: CalendarEvent, rect: DOMRect): void => {
    setOverflowDay(null);
    onEventClick(ev, toSheetRect(rect));
  });
  const openEventMenu = useStableCallback(onEventContextMenu);
  const startDrag = useStableCallback((ev: CalendarEvent): void => setDraggingEvent(ev));
  const endDrag = useStableCallback((): void => {
    setDraggingEvent(null);
    setDropTargetIso(null);
  });
  const dragOverDay = useStableCallback((iso: string, e: React.DragEvent<HTMLDivElement>): void => {
    if (!onMoveEvent) return;
    const hasPayload =
      draggingEvent !== null ||
      Array.from(e.dataTransfer.types ?? []).includes(MONTH_EVENT_DND_MIME);
    if (!hasPayload) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'move';
    if (dropTargetIso !== iso) setDropTargetIso(iso);
  });
  const dragLeaveDay = useStableCallback((iso: string): void => {
    setDropTargetIso((cur) => (cur === iso ? null : cur));
  });
  const dropOnDay = useStableCallback((day: Date, e: React.DragEvent<HTMLDivElement>): void => {
    if (!onMoveEvent) return;
    const rawId = e.dataTransfer.getData(MONTH_EVENT_DND_MIME);
    const moved =
      draggingEvent ?? (rawId ? events.find((ev) => ev.id === rawId) ?? null : null);
    setDraggingEvent(null);
    setDropTargetIso(null);
    if (!moved || !canEditEvent(moved, calendars)) return;
    e.preventDefault();
    const origStart = new Date(moved.start);
    const origEnd = new Date(moved.end);
    if (Number.isNaN(origStart.getTime()) || Number.isNaN(origEnd.getTime())) return;
    if (isSameLocalDay(origStart, day)) return;
    const durationMs = Math.max(15 * 60_000, origEnd.getTime() - origStart.getTime());
    const nextStart = moved.isAllDay
      ? startOfLocalDay(day)
      : new Date(
          day.getFullYear(),
          day.getMonth(),
          day.getDate(),
          origStart.getHours(),
          origStart.getMinutes(),
          origStart.getSeconds(),
          0
        );
    const nextEnd = new Date(nextStart.getTime() + durationMs);
    onMoveEvent(moved, nextStart, nextEnd);
  });
  const openOverflow = useStableCallback((day: Date, rect: DOMRect): void =>
    setOverflowDay({ day, anchor: toSheetRect(rect) })
  );

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'label');
  const squareMarks = isSquareMark(ink);

  // Overflow popover placement
  const overflowPlacement = useMemo(() => {
    if (!overflowDay) return null;
    const sheetRect = sheetRef.current?.getBoundingClientRect();
    const container: RectBox = {
      left: 0,
      top: 56,
      width: sheetRect?.width ?? 900,
      height: Math.max(300, (sheetRect?.height ?? 650) - 56),
    };
    return placeCardBeside(overflowDay.anchor, container, { width: 276, height: 280 }, 6, 12);
  }, [overflowDay, sheetRef]);

  return (
    <div
      style={{
        display: 'flex',
        flexDirection: 'column',
        flex: 1,
        minHeight: 0,
        position: 'relative',
        overflow: 'hidden',
      }}
    >
      {/* Weekday Header Row */}
      <div
        ref={headerRef}
        aria-hidden="true"
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(7, minmax(0, 1fr))',
          paddingLeft: SPACE.m,
          paddingRight: SPACE.m,
          paddingBottom: SPACE.s,
          flexShrink: 0,
        }}
      >
        {weekdayNames.map((name) => (
          <div
            key={name}
            style={{
              paddingLeft: SPACE.s,
            }}
          >
            <span
              className="woozy-role-label"
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
                width: 26,
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                fontWeight: noteTypo.fontWeight,
                letterSpacing: noteTypo.letterSpacingPx,
                lineHeight: noteTypo.lineHeightCss,
                color: rgbaToCss(ink.secondary),
              }}
            >
              {name}
            </span>
          </div>
        ))}
      </div>

      {/* Empty month quiet prompt */}
      {!hasAnyMonthEvent && (
        <div style={{ paddingLeft: SPACE.m + SPACE.s, paddingBottom: SPACE.s, flexShrink: 0 }}>
          {hasHiddenEventsInSpan && onShowAllCalendars ? (
            <EmptyState
              title="Some calendars are hidden this month."
              actionTitle="Show all calendars"
              onAction={onShowAllCalendars}
            />
          ) : (
            <EmptyState
              title="Nothing scheduled this month."
              actionTitle="New event"
              onAction={onOpenNewDefault}
            />
          )}
        </div>
      )}

      {/* 5/6-Row Month Grid */}
      <div
        ref={gridRef}
        role="grid"
        aria-label="Month calendar"
        style={{
          flex: 1,
          minHeight: 0,
          display: 'grid',
          gridTemplateColumns: 'repeat(7, minmax(0, 1fr))',
          gridTemplateRows: `repeat(${rowCount}, minmax(0, 1fr))`,
          marginLeft: SPACE.m,
          marginRight: SPACE.m,
          marginBottom: SPACE.m,
          overflow: 'hidden',
        }}
      >
        {days.map((day, idx) => {
          const iso = formatIsoDate(day);
          const colIdx = idx % 7;
          const isToday = isSameLocalDay(day, today);
          const inMonth = day.getMonth() === anchorDate.getMonth();
          const isFocused = isSameLocalDay(day, anchorDate);
          const dayEvents = eventsByDayIso.get(iso) ?? [];
          const shownEvents = dayEvents.slice(0, maxRowsPerCell);
          const hiddenCount = dayEvents.length - shownEvents.length;

          return (
            <MonthDayCell
              key={iso}
              day={day}
              iso={iso}
              hasLeftBorder={colIdx > 0}
              isToday={isToday}
              inMonth={inMonth}
              isFocused={isFocused}
              isDropTarget={dropTargetIso === iso}
              squareMarks={squareMarks}
              shownEvents={shownEvents}
              hiddenCount={hiddenCount}
              totalCount={dayEvents.length}
              calendars={calendars}
              now={shownNow}
              clock={preferences.clock}
              selectedEventId={shownEvents.some((ev) => ev.id === selectedEventId) ? selectedEventId : null}
              canDragMove={Boolean(onMoveEvent)}
              onShowDay={showDay}
              onCreateOnDay={createOnDay}
              onEventClick={openEvent}
              onEventContextMenu={openEventMenu}
              onEventDragStart={startDrag}
              onEventDragEnd={endDrag}
              onCellDragOver={dragOverDay}
              onCellDragLeave={dragLeaveDay}
              onCellDrop={dropOnDay}
              onOpenOverflow={openOverflow}
            />
          );
        })}
      </div>

      {/* +N more Overflow Popover */}
      {overflowDay && overflowPlacement && (
        <>
          <div
            aria-hidden="true"
            onClick={() => setOverflowDay(null)}
            style={{
              position: 'absolute',
              inset: 0,
              zIndex: 34,
            }}
          />
          <div
            style={{
              position: 'absolute',
              left: overflowPlacement.x,
              top: overflowPlacement.y,
              zIndex: 36,
            }}
          >
            <MonthOverflowPopover
              day={overflowDay.day}
              events={eventsByDayIso.get(formatIsoDate(overflowDay.day)) ?? []}
              calendars={calendars}
              now={now}
              clock={preferences.clock}
              selectedEventId={selectedEventId}
              maxHeight={overflowPlacement.maxHeight}
              onClose={() => setOverflowDay(null)}
              onShowDay={() => {
                const target = overflowDay.day;
                setOverflowDay(null);
                onShowDay(target);
              }}
              onCreateOnDay={() => {
                const target = overflowDay.day;
                const anchor = overflowDay.anchor;
                setOverflowDay(null);
                onCreateOnDay(target, anchor);
              }}
              onEventClick={(ev, rect) => {
                setOverflowDay(null);
                onEventClick(ev, toSheetRect(rect));
              }}
              onEventContextMenu={onEventContextMenu}
            />
          </div>
        </>
      )}
    </div>
  );
}

// MARK: - Month Cell & Event Line Subcomponents

interface MonthDayCellProps {
  readonly day: Date;
  readonly iso: string;
  readonly hasLeftBorder: boolean;
  readonly isToday: boolean;
  readonly inMonth: boolean;
  readonly isFocused: boolean;
  readonly isDropTarget: boolean;
  readonly squareMarks: boolean;
  readonly shownEvents: readonly CalendarEvent[];
  readonly hiddenCount: number;
  readonly totalCount: number;
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly clock: Preferences['clock'];
  readonly selectedEventId: string | null;
  readonly canDragMove: boolean;
  readonly onShowDay: (day: Date) => void;
  readonly onCreateOnDay: (day: Date, rect: DOMRect) => void;
  readonly onEventClick: (event: CalendarEvent, rect: DOMRect) => void;
  readonly onEventContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
  readonly onEventDragStart: (event: CalendarEvent) => void;
  readonly onEventDragEnd: () => void;
  readonly onCellDragOver: (iso: string, e: React.DragEvent<HTMLDivElement>) => void;
  readonly onCellDragLeave: (iso: string) => void;
  readonly onCellDrop: (day: Date, e: React.DragEvent<HTMLDivElement>) => void;
  readonly onOpenOverflow: (day: Date, rect: DOMRect) => void;
}

/** Two sets of props draw the same day: a refresh that brings its events back as new objects draws nothing. */
function sameMonthDay(a: MonthDayCellProps, b: MonthDayCellProps): boolean {
  const { shownEvents: eventsA, ...restA } = a;
  const { shownEvents: eventsB, ...restB } = b;
  return (
    sameValues(restA, restB) &&
    eventsA.length === eventsB.length &&
    eventsA.every((event, index) => sameValues(event, eventsB[index]))
  );
}

const MonthDayCell = memo(function MonthDayCell({
  day,
  iso,
  hasLeftBorder,
  isToday,
  inMonth,
  isFocused,
  isDropTarget,
  squareMarks,
  shownEvents,
  hiddenCount,
  totalCount,
  calendars,
  now,
  clock,
  selectedEventId,
  canDragMove,
  onShowDay,
  onCreateOnDay,
  onEventClick,
  onEventContextMenu,
  onEventDragStart,
  onEventDragEnd,
  onCellDragOver,
  onCellDragLeave,
  onCellDrop,
  onOpenOverflow,
}: MonthDayCellProps): React.ReactElement {
  const ink = useInk();
  const [hoverDayNum, setHoverDayNum] = useState(false);
  const [hoverMore, setHoverMore] = useState(false);

  const numTypo = resolveRoleTypography(ink, 'note', isToday ? 600 : 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const outline = ink.style.outline;

  return (
    <div
      role="gridcell"
      data-testid={`month-cell-${iso}`}
      onDragOver={(e) => onCellDragOver(iso, e)}
      onDragLeave={() => onCellDragLeave(iso)}
      onDrop={(e) => onCellDrop(day, e)}
      onClick={(e) => {
        if (e.target === e.currentTarget) {
          onCreateOnDay(day, e.currentTarget.getBoundingClientRect());
        }
      }}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'stretch',
        gap: SPACE.hair,
        padding: `${SPACE.xs}px ${SPACE.hair}px ${SPACE.xs}px ${SPACE.hair}px`,
        borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        borderLeft: hasLeftBorder ? `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}` : 'none',
        backgroundColor: isDropTarget ? rgbaToCss(ink.wash) : 'transparent',
        outline: isDropTarget ? `1.5px solid ${rgbaToCss(ink.accent)}` : 'none',
        outlineOffset: -2,
        minWidth: 0,
        minHeight: 0,
        overflow: 'hidden',
        cursor: 'pointer',
      }}
    >
      {/* Day Number Button (switches to Day view) */}
      <div style={{ paddingLeft: SPACE.s - SPACE.hair, flexShrink: 0 }}>
        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            onShowDay(day);
          }}
          onMouseEnter={() => setHoverDayNum(true)}
          onMouseLeave={() => setHoverDayNum(false)}
          title="Show this day"
          aria-label={`${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}${isToday ? ', today' : ''}, ${totalCount === 1 ? '1 event' : `${totalCount} events`}`}
          className="woozy-focusable woozy-tabular-nums"
          style={{
            display: 'inline-flex',
            alignItems: 'center',
            justifyContent: 'center',
            width: 26,
            height: 26,
            padding: 0,
            borderRadius: squareMarks ? 0 : '9999px',
            border:
              isToday && ink.style.loud !== null && outline
                ? `${Math.min(outline.width, 1.5)}px solid ${rgbaToCss(outline.colour)}`
                : 'none',
            backgroundColor: isToday
              ? rgbaToCss(ink.accent)
              : isFocused && !isToday
                ? rgbaToCss(ink.wash)
                : hoverDayNum
                  ? rgbaToCss(ink.hover)
                  : 'transparent',
            fontFamily: numTypo.fontFamily,
            fontSize: numTypo.fontSizePx,
            fontWeight: numTypo.fontWeight,
            lineHeight: 1,
            color: isToday
              ? rgbaToCss(ink.onAccent)
              : !inMonth
                ? rgbaToCss(ink.secondary)
                : rgbaToCss(ink.primary),
            cursor: 'pointer',
            transition: 'background-color 120ms ease-out',
          }}
        >
          {day.getDate()}
        </button>
      </div>

      {/* Event Lines */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair, minWidth: 0 }}>
        {shownEvents.map((ev) => (
          <MonthEventLine
            key={ev.id}
            event={ev}
            calendars={calendars}
            now={now}
            clock={clock}
            open={selectedEventId === ev.id}
            squareMarks={squareMarks}
            draggable={canDragMove && canEditEvent(ev, calendars)}
            onDragStart={() => onEventDragStart(ev)}
            onDragEnd={onEventDragEnd}
            onClick={(rect) => onEventClick(ev, rect)}
            onContextMenu={(cx, cy) => onEventContextMenu(ev, cx, cy)}
          />
        ))}
      </div>

      {/* +N more Overflow Button */}
      {hiddenCount > 0 && (
        <button
          type="button"
          data-testid={`month-more-${iso}`}
          onClick={(e) => {
            e.stopPropagation();
            onOpenOverflow(day, e.currentTarget.getBoundingClientRect());
          }}
          onMouseEnter={() => setHoverMore(true)}
          onMouseLeave={() => setHoverMore(false)}
          title={`Show all ${totalCount} events on ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}`}
          className="woozy-focusable"
          style={{
            alignSelf: 'flex-start',
            border: 'none',
            borderRadius: ink.radius.compact,
            backgroundColor: hoverMore ? rgbaToCss(ink.hover) : 'transparent',
            padding: '1px 6px',
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            fontWeight: 500,
            lineHeight: smallTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
            cursor: 'pointer',
            transition: 'background-color 120ms ease-out',
          }}
        >
          +{hiddenCount} more
        </button>
      )}
    </div>
  );
}, sameMonthDay);

interface MonthEventLineProps {
  readonly event: CalendarEvent;
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly clock: Preferences['clock'];
  readonly open: boolean;
  readonly squareMarks: boolean;
  readonly showTime?: boolean;
  readonly draggable?: boolean;
  readonly onDragStart?: () => void;
  readonly onDragEnd?: () => void;
  readonly onClick: (rect: DOMRect) => void;
  readonly onContextMenu: (clientX: number, clientY: number) => void;
}

function MonthEventLine({
  event,
  calendars,
  now,
  clock,
  open,
  squareMarks,
  showTime = false,
  draggable = false,
  onDragStart,
  onDragEnd,
  onClick,
  onContextMenu,
}: MonthEventLineProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const color = getCalendarColorRgba(event.calendarId, calendars);
  const past = Date.parse(event.end) <= now.getTime();
  const smallMedTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const handleDragStart = (e: React.DragEvent<HTMLButtonElement>): void => {
    if (!draggable) return;
    e.stopPropagation();
    e.dataTransfer.setData(MONTH_EVENT_DND_MIME, event.id);
    e.dataTransfer.setData('text/plain', event.title);
    e.dataTransfer.effectAllowed = 'move';
    onDragStart?.();
  };

  if (event.isAllDay) {
    const face = resolveEventFaceStyle({
      ink,
      event,
      color,
      past,
      open,
      hovering,
    });
    return (
      <button
        type="button"
        draggable={draggable}
        onDragStart={handleDragStart}
        onDragEnd={onDragEnd}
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
        className="woozy-focusable"
        style={{
          position: 'relative',
          display: 'flex',
          alignItems: 'center',
          width: '100%',
          padding: '1.5px 5px',
          paddingLeft: face.isRuledLeadingBar ? 7 : 5,
          cursor: 'pointer',
          textAlign: 'left',
          overflow: 'hidden',
          ...face.containerStyle,
        }}
      >
        {face.isRuledLeadingBar && (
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
          }}
        >
          {event.title}
        </span>
      </button>
    );
  }

  // Timed event: colored dot + title (with optional time in overflow popover)
  const look = computeEventLook(event, ink.isDark, past);
  const marked = calendarMark(ink, color);
  const isLoud = ink.style.loud !== null;
  const dotFill = look.dashed
    ? 'transparent'
    : rgbaToCss(isLoud ? loudFill(ink, marked) : marked);
  const dotBorder = rgbaToCss(isLoud ? eventEdge(ink, marked) : marked);

  return (
    <button
      type="button"
      draggable={draggable}
      onDragStart={handleDragStart}
      onDragEnd={onDragEnd}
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
      className="woozy-focusable"
      style={{
        display: 'flex',
        alignItems: 'center',
        gap: 5,
        width: '100%',
        padding: '1.5px 5px',
        border: open
          ? `${STROKE.focus}px solid ${rgbaToCss(eventEdge(ink, marked))}`
          : '1px solid transparent',
        borderRadius: ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        cursor: 'pointer',
        textAlign: 'left',
        minWidth: 0,
        transition: 'background-color 120ms ease-out',
      }}
    >
      <span
        aria-hidden="true"
        style={{
          width: 7,
          height: 7,
          borderRadius: squareMarks ? 0 : '9999px',
          backgroundColor: dotFill,
          border: `${STROKE.outline}px solid ${dotBorder}`,
          flexShrink: 0,
        }}
      />
      <span
        style={{
          flex: 1,
          minWidth: 0,
          fontFamily: smallMedTypo.fontFamily,
          fontSize: smallMedTypo.fontSizePx,
          fontWeight: smallMedTypo.fontWeight,
          lineHeight: smallMedTypo.lineHeightCss,
          color: rgbaToCss(past ? withAlpha(ink.primary, 0.72) : ink.primary),
          textDecoration: look.struck ? 'line-through' : 'none',
          whiteSpace: 'nowrap',
          overflow: 'hidden',
          textOverflow: 'ellipsis',
        }}
      >
        {event.title}
      </span>
      {showTime && (
        <span
          className="woozy-tabular-nums"
          style={{
            flexShrink: 0,
            fontFamily: tinyTypo.fontFamily,
            fontSize: tinyTypo.fontSizePx,
            lineHeight: tinyTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
            whiteSpace: 'nowrap',
          }}
        >
          {formatClock(new Date(event.start), clock, { compact: true })}
        </span>
      )}
    </button>
  );
}

// MARK: - Month Overflow Popover

interface MonthOverflowPopoverProps {
  readonly day: Date;
  readonly events: readonly CalendarEvent[];
  readonly calendars: readonly CalendarItem[];
  readonly now: Date;
  readonly clock: Preferences['clock'];
  readonly selectedEventId: string | null;
  readonly maxHeight: number;
  readonly onClose: () => void;
  readonly onShowDay: () => void;
  readonly onCreateOnDay: () => void;
  readonly onEventClick: (event: CalendarEvent, rect: DOMRect) => void;
  readonly onEventContextMenu: (event: CalendarEvent, clientX: number, clientY: number) => void;
}

function MonthOverflowPopover({
  day,
  events,
  calendars,
  now,
  clock,
  selectedEventId,
  maxHeight,
  onClose,
  onShowDay,
  onCreateOnDay,
  onEventClick,
  onEventContextMenu,
}: MonthOverflowPopoverProps): React.ReactElement {
  const ink = useInk();
  const titleTypo = resolveRoleTypography(ink, 'body', 600, 'display');
  const squareMarks = isSquareMark(ink);

  return (
    <FloatingCard
      width={276}
      role="dialog"
      aria-label={`Events on ${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}`}
      style={{
        maxHeight,
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        padding: SPACE.m,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
        <span
          style={{
            flex: 1,
            fontFamily: titleTypo.fontFamily,
            fontSize: titleTypo.fontSizePx,
            fontWeight: titleTypo.fontWeight,
            lineHeight: titleTypo.lineHeightCss,
            color: rgbaToCss(ink.primary),
          }}
        >
          {LONG_WEEKDAYS[day.getDay()]} {day.getDate()} {SHORT_MONTHS[day.getMonth()]}
        </span>
        <IconButton icon="xmark" label="Close" help="Close, Esc" size="compact" onClick={onClose} />
      </div>

      <div
        style={{
          flex: 1,
          minHeight: 0,
          overflowY: 'auto',
          display: 'flex',
          flexDirection: 'column',
          gap: SPACE.xs,
        }}
      >
        {events.map((ev) => (
          <MonthEventLine
            key={ev.id}
            event={ev}
            calendars={calendars}
            now={now}
            clock={clock}
            open={selectedEventId === ev.id}
            squareMarks={squareMarks}
            showTime
            onClick={(rect) => onEventClick(ev, rect)}
            onContextMenu={(cx, cy) => onEventContextMenu(ev, cx, cy)}
          />
        ))}
      </div>

      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: SPACE.l,
          paddingTop: SPACE.xs,
          borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
        }}
      >
        <TextButton title="Show day" tone="accent" onClick={onShowDay} />
        <TextButton title="New event" tone="quiet" onClick={onCreateOnDay} />
      </div>
    </FloatingCard>
  );
}
