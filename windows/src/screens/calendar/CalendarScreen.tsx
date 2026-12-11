// Complete 2-pane Calendar screen: resizable CalendarSidebar + main Calendar sheet with toolbar, TimeGridView, MonthGridView, floating EventFormCard, and FreeTimesModal.
import React, { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import {
  Banner,
  BoxField,
  IconButton,
  MailButton,
  MailIcon,
  PaneMath,
  PaneResizeHandle,
  ProgressDot,
  Segmented,
  TextButton,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { boxEdge, boxEdgeWidth, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography, shadowsToCss } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import {
  EDGE,
  HEIGHT,
  ICON_SIZE,
  ROOT_LAYOUT,
  SPACE,
  STROKE,
} from '../../theme/types';
import type { CalendarEvent, CalendarSpan, InboxRow, SeriesScope } from '../../types/models';
import {
  addLocalDays,
  formatIsoDate,
  parseCalendarQuickAdd,
  parseIsoDate,
  resolveCalendarQuickAdd,
  startOfLocalDay,
} from '../../utils/dateParser';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import {
  canEditEvent,
  EVENT_CARD_WIDTH,
  formatPeriodTitle,
  getVisibleSpanDays,
  HOUR_HEIGHT,
  isAnchorShowingToday,
  isSameLocalDay,
  placeCardBeside,
  PRIMARY_GUTTER_WIDTH,
  SECOND_GUTTER_WIDTH,
  spanNoun,
  type RectBox,
  type TaskDragPayload,
} from './calendarHelpers';
import { CalendarSidebar } from './CalendarSidebar';
import { EventFormCard } from './EventFormCard';
import { FreeTimesModal } from './FreeTimesModal';
import { MonthGridView } from './MonthGridView';
import { TimeGridView } from './TimeGridView';

export interface CalendarScreenProps {
  /** Optional clock override (primarily for deterministic testing/snapshots). */
  readonly nowOverride?: Date;
}

export function CalendarScreen({ nowOverride }: CalendarScreenProps = {}): React.ReactElement {
  const {
    calendars,
    calendarEvents,
    calendarSpan,
    setCalendarSpan,
    calendarAnchorDate,
    setCalendarAnchorDate,
    stepCalendarPeriod,
    goToCalendarToday,
    hiddenCalendarIds,
    selectedEventId,
    selectEvent,
    eventForm,
    openNewEventForm,
    openEditEventForm,
    closeEventForm,
    updateEvent,
    deleteEvent,
    refreshCalendar,
    status,
    preferences,
    paneWidths,
    setPaneWidth,
    resetPaneWidth,
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    composeOpen,
    linkWarning,
    pushToast,
  } = useApp();

  const ink = useInk();
  const rootRef = useRef<HTMLDivElement | null>(null);
  const sheetRef = useRef<HTMLDivElement | null>(null);

  const [now, setNow] = useState<Date>(() => nowOverride ?? new Date());
  const [rootWidth, setRootWidth] = useState<number>(1240);
  const [sheetSize, setSheetSize] = useState<{ width: number; height: number }>({
    width: 900,
    height: 760,
  });
  const [headerBottomPx, setHeaderBottomPx] = useState<number>(112);
  const [cardAnchor, setCardAnchor] = useState<RectBox | null>(null);
  const [formDirty, setFormDirty] = useState<boolean>(false);
  const [shakeKey, setShakeKey] = useState<number>(0);
  const [freeTimesOpen, setFreeTimesOpen] = useState<boolean>(false);
  const [quickAddText, setQuickAddText] = useState<string>('');
  const [contextMenu, setContextMenu] = useState<{
    event: CalendarEvent;
    x: number;
    y: number;
  } | null>(null);

  // Sync live clock every 30s unless overridden by prop
  useEffect(() => {
    if (nowOverride) {
      setNow(nowOverride);
      return undefined;
    }
    const id = setInterval(() => setNow(new Date()), 30_000);
    return () => clearInterval(id);
  }, [nowOverride]);

  // Observe screen & sheet dimensions for responsive toolbar, pane clamping, and smart popover placement
  useLayoutEffect(() => {
    const update = (): void => {
      if (rootRef.current) {
        const w = rootRef.current.getBoundingClientRect().width;
        if (w > 0) setRootWidth(w);
      }
      if (sheetRef.current) {
        const rect = sheetRef.current.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          setSheetSize({ width: rect.width, height: rect.height });
        }
      }
    };
    update();
    if (typeof ResizeObserver === 'undefined') return undefined;
    const ro = new ResizeObserver(update);
    if (rootRef.current) ro.observe(rootRef.current);
    if (sheetRef.current) ro.observe(sheetRef.current);
    return () => ro.disconnect();
  }, []);

  const anchorDate = useMemo(
    () => parseIsoDate(calendarAnchorDate) ?? startOfLocalDay(now),
    [calendarAnchorDate, now]
  );

  const hiddenSet = useMemo(() => new Set(hiddenCalendarIds), [hiddenCalendarIds]);
  const visibleEvents = useMemo(
    () => calendarEvents.filter((ev) => !hiddenSet.has(ev.calendarId)),
    [calendarEvents, hiddenSet]
  );

  const compact = rootWidth < ROOT_LAYOUT.compactBreakpoint;
  const sidebarRange = useMemo(
    () => PaneMath.range('calendarColumn', rootWidth),
    [rootWidth]
  );
  const sidebarWidth = useMemo(
    () => PaneMath.width('calendarColumn', rootWidth, paneWidths.calendarColumn),
    [rootWidth, paneWidths.calendarColumn]
  );

  const atToday = useMemo(
    () =>
      isAnchorShowingToday(anchorDate, calendarSpan, {
        weekStart: preferences.weekStart,
        showsWeekends: preferences.showsWeekends,
        now,
      }),
    [anchorDate, calendarSpan, preferences.weekStart, preferences.showsWeekends, now]
  );

  const periodTitle = useMemo(
    () =>
      formatPeriodTitle(anchorDate, calendarSpan, {
        weekStart: preferences.weekStart,
        showsWeekends: preferences.showsWeekends,
        now,
      }),
    [anchorDate, calendarSpan, preferences.weekStart, preferences.showsWeekends, now]
  );

  const selectedEvent = useMemo(
    () => (selectedEventId ? calendarEvents.find((e) => e.id === selectedEventId) ?? null : null),
    [selectedEventId, calendarEvents]
  );

  const activeCardEvent = useMemo(() => {
    if (eventForm?.mode === 'edit' && eventForm.eventId) {
      return calendarEvents.find((e) => e.id === eventForm.eventId) ?? selectedEvent;
    }
    if (eventForm?.mode === 'create') return null;
    return selectedEvent;
  }, [eventForm, calendarEvents, selectedEvent]);

  const isCardOpen = Boolean(eventForm?.open || selectedEvent);

  // If an editable event is selected externally (e.g. from Home via openEventInCalendar), open it in edit form automatically.
  useEffect(() => {
    if (selectedEvent && !eventForm && canEditEvent(selectedEvent, calendars)) {
      openEditEventForm(selectedEvent);
    }
  }, [selectedEvent, eventForm, calendars, openEditEventForm]);

  const closeActiveCard = useCallback((): void => {
    closeEventForm();
    selectEvent(null);
    setCardAnchor(null);
    setFormDirty(false);
  }, [closeEventForm, selectEvent]);

  const tryDismissCard = useCallback((): void => {
    if (eventForm?.open && formDirty) {
      setShakeKey((k) => k + 1);
      return;
    }
    closeActiveCard();
  }, [eventForm?.open, formDirty, closeActiveCard]);

  const handleOpenEvent = useCallback(
    (event: CalendarEvent, anchor: RectBox | null): void => {
      if (eventForm?.open && formDirty) {
        setShakeKey((k) => k + 1);
        return;
      }
      setContextMenu(null);
      setCardAnchor(anchor);
      if (canEditEvent(event, calendars)) {
        openEditEventForm(event);
      } else {
        closeEventForm();
        selectEvent(event.id);
      }
    },
    [eventForm?.open, formDirty, calendars, openEditEventForm, closeEventForm, selectEvent]
  );

  const handleEmptySlotClick = useCallback(
    (day: Date, start: Date, end: Date, anchor: RectBox): void => {
      if (eventForm?.open) {
        tryDismissCard();
        return;
      }
      if (selectedEvent) {
        selectEvent(null);
        setCardAnchor(null);
        return;
      }
      setCalendarAnchorDate(formatIsoDate(day));
      setCardAnchor(anchor);
      openNewEventForm({
        start: start.toISOString(),
        end: end.toISOString(),
        isAllDay: false,
      });
    },
    [eventForm?.open, tryDismissCard, selectedEvent, selectEvent, setCalendarAnchorDate, openNewEventForm]
  );

  const handleAllDayClick = useCallback(
    (day: Date, anchor: RectBox): void => {
      if (eventForm?.open && formDirty) {
        setShakeKey((k) => k + 1);
        return;
      }
      const dayStart = startOfLocalDay(day);
      setCalendarAnchorDate(formatIsoDate(dayStart));
      setCardAnchor(anchor);
      openNewEventForm({
        start: dayStart.toISOString(),
        end: addLocalDays(dayStart, 1).toISOString(),
        isAllDay: true,
      });
    },
    [eventForm?.open, formDirty, setCalendarAnchorDate, openNewEventForm]
  );

  const handleCreateOnMonthDay = useCallback(
    (day: Date, anchor: RectBox): void => {
      if (eventForm?.open) {
        tryDismissCard();
        return;
      }
      if (selectedEvent) {
        selectEvent(null);
        setCardAnchor(null);
        return;
      }
      const start = new Date(
        day.getFullYear(),
        day.getMonth(),
        day.getDate(),
        preferences.newEventHour || 9,
        0,
        0,
        0
      );
      const lenMin =
        preferences.eventLength === 'lastUsed' ? 60 : Number(preferences.eventLength) || 60;
      const end = new Date(start.getTime() + lenMin * 60_000);
      setCalendarAnchorDate(formatIsoDate(day));
      setCardAnchor(anchor);
      openNewEventForm({
        start: start.toISOString(),
        end: end.toISOString(),
        isAllDay: false,
      });
    },
    [
      eventForm?.open,
      tryDismissCard,
      selectedEvent,
      selectEvent,
      preferences.newEventHour,
      preferences.eventLength,
      setCalendarAnchorDate,
      openNewEventForm,
    ]
  );

  const handleOpenNewDefault = useCallback((): void => {
    setContextMenu(null);
    setCardAnchor(null);
    selectEvent(null);
    openNewEventForm();
  }, [selectEvent, openNewEventForm]);

  const handleDuplicateEvent = useCallback(
    (event: CalendarEvent): void => {
      setContextMenu(null);
      setCardAnchor(null);
      openNewEventForm({
        calendarId: event.calendarId,
        title: event.title,
        start: event.start,
        end: event.end,
        isAllDay: event.isAllDay,
        location: event.location ?? '',
        notes: event.notes ?? '',
        showAsFree: event.isFree,
      });
    },
    [openNewEventForm]
  );

  const handleResizeEventEnd = useCallback(
    (event: CalendarEvent, nextEnd: Date): void => {
      if (nextEnd.getTime() <= Date.parse(event.start)) return;
      void updateEvent(
        event.id,
        {
          title: event.title,
          start: event.start,
          end: nextEnd.toISOString(),
          isAllDay: event.isAllDay,
          location: event.location ?? '',
          notes: event.notes ?? '',
          repeatRule: null,
          reminder:
            event.alertMinutes === 30
              ? 'thirtyMinutes'
              : event.alertMinutes === 60
                ? 'hour'
                : event.alertMinutes === 1440
                  ? 'day'
                  : event.alertMinutes === 10
                    ? 'tenMinutes'
                    : null,
          withMeet: Boolean(event.meetingUrl),
          showAsFree: event.isFree,
        },
        'single'
      );
    },
    [updateEvent]
  );

  const handleTaskDrop = useCallback(
    (payload: TaskDragPayload, day: Date, start: Date, anchor: RectBox): void => {
      const lenMin =
        payload.estimatedMinutes ??
        (preferences.eventLength === 'lastUsed' ? 60 : Number(preferences.eventLength) || 60);
      const end = new Date(start.getTime() + lenMin * 60_000);
      setCalendarAnchorDate(formatIsoDate(day));
      setCardAnchor(anchor);
      openNewEventForm({
        title: payload.title,
        start: start.toISOString(),
        end: end.toISOString(),
        isAllDay: false,
      });
    },
    [preferences.eventLength, setCalendarAnchorDate, openNewEventForm]
  );

  const handleAddMailSuggestion = useCallback(
    (row: InboxRow): void => {
      const ev = row.brief?.event;
      if (!ev) return;
      const baseDay = parseIsoDate(ev.date) ?? startOfLocalDay(now);
      setCalendarAnchorDate(formatIsoDate(baseDay));
      setCardAnchor(null);
      if (ev.time) {
        const [sh, sm] = ev.time.split(':').map(Number);
        const start = new Date(
          baseDay.getFullYear(),
          baseDay.getMonth(),
          baseDay.getDate(),
          Number.isFinite(sh) ? sh : 9,
          Number.isFinite(sm) ? sm : 0
        );
        let end: Date;
        if (ev.endTime) {
          const [eh, em] = ev.endTime.split(':').map(Number);
          end = new Date(
            baseDay.getFullYear(),
            baseDay.getMonth(),
            baseDay.getDate(),
            Number.isFinite(eh) ? eh : start.getHours() + 1,
            Number.isFinite(em) ? em : start.getMinutes()
          );
          if (end.getTime() <= start.getTime()) {
            end = new Date(start.getTime() + 60 * 60_000);
          }
        } else {
          end = new Date(start.getTime() + 60 * 60_000);
        }
        openNewEventForm({
          title: ev.title,
          start: start.toISOString(),
          end: end.toISOString(),
          isAllDay: false,
          location: ev.place ?? '',
        });
      } else {
        openNewEventForm({
          title: ev.title,
          start: baseDay.toISOString(),
          end: addLocalDays(baseDay, 1).toISOString(),
          isAllDay: true,
          location: ev.place ?? '',
        });
      }
    },
    [now, setCalendarAnchorDate, openNewEventForm]
  );

  const handleQuickAddSubmit = (): void => {
    const raw = quickAddText.trim();
    if (!raw) return;
    const parsed = parseCalendarQuickAdd(raw, now);
    const defaultLengthMinutes =
      preferences.eventLength === 'lastUsed' ? 60 : Number(preferences.eventLength) || 60;
    const resolved = resolveCalendarQuickAdd(parsed, {
      now,
      fallbackDay: anchorDate,
      defaultStartHour: preferences.newEventHour || 9,
      defaultLengthMinutes,
    });
    const endDate = resolved.isAllDay ? addLocalDays(resolved.end, 1) : resolved.end;
    setCalendarAnchorDate(formatIsoDate(resolved.start));
    setCardAnchor(null);
    openNewEventForm({
      title: resolved.title || raw,
      start: resolved.start.toISOString(),
      end: endDate.toISOString(),
      isAllDay: resolved.isAllDay,
      repeatRule: resolved.repeatRule,
    });
    setQuickAddText('');
  };

  // Close context menu on outside click
  useEffect(() => {
    if (!contextMenu) return undefined;
    const onDown = (): void => setContextMenu(null);
    window.addEventListener('mousedown', onDown);
    return () => window.removeEventListener('mousedown', onDown);
  }, [contextMenu]);

  // Calendar keyboard shortcuts (respecting typing/IME/modal guards including composeOpen & linkWarning — UX-024, UX-026)
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent): void => {
      if (e.defaultPrevented || isImeComposing(e)) return;
      if (
        settingsOpen ||
        commandBarOpen ||
        shortcutsOpen ||
        accountsModalOpen ||
        composeOpen ||
        linkWarning !== null
      ) {
        return;
      }

      if (e.key === 'Escape') {
        if (contextMenu) {
          e.preventDefault();
          setContextMenu(null);
          return;
        }
        if (freeTimesOpen) {
          e.preventDefault();
          setFreeTimesOpen(false);
          return;
        }
        if (isCardOpen) {
          e.preventDefault();
          closeActiveCard();
          return;
        }
        return;
      }

      if (freeTimesOpen) return;
      const mod = e.ctrlKey || e.metaKey;
      const lower = e.key.toLowerCase();

      if (mod && !e.altKey) {
        if (e.key === '[') {
          e.preventDefault();
          stepCalendarPeriod(-1);
          return;
        }
        if (e.key === ']') {
          e.preventDefault();
          stepCalendarPeriod(1);
          return;
        }
        if (lower === 'd' && activeCardEvent) {
          e.preventDefault();
          handleDuplicateEvent(activeCardEvent);
          return;
        }
        return;
      }

      if (isTypingTarget(e.target) || e.altKey) return;

      if (lower === 'j') {
        e.preventDefault();
        stepCalendarPeriod(1);
      } else if (lower === 'k') {
        e.preventDefault();
        stepCalendarPeriod(-1);
      } else if (e.key === 'ArrowLeft') {
        e.preventDefault();
        setCalendarAnchorDate(formatIsoDate(addLocalDays(anchorDate, -1)));
      } else if (e.key === 'ArrowRight') {
        e.preventDefault();
        setCalendarAnchorDate(formatIsoDate(addLocalDays(anchorDate, 1)));
      } else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
        const delta = e.key === 'ArrowDown' ? 1 : -1;
        if (calendarSpan === 'month') {
          e.preventDefault();
          setCalendarAnchorDate(formatIsoDate(addLocalDays(anchorDate, delta * 7)));
        } else if (!eventForm?.open) {
          const sorted = [...visibleEvents].sort(
            (a, b) => Date.parse(a.start) - Date.parse(b.start)
          );
          if (sorted.length > 0) {
            e.preventDefault();
            const curIdx = activeCardEvent
              ? sorted.findIndex((ev) => ev.id === activeCardEvent.id)
              : -1;
            const nextIdx =
              curIdx === -1
                ? delta > 0
                  ? 0
                  : sorted.length - 1
                : (curIdx + delta + sorted.length) % sorted.length;
            const targetEv = sorted[nextIdx];
            if (targetEv) {
              setCalendarAnchorDate(formatIsoDate(new Date(targetEv.start)));
              selectEvent(targetEv.id);
            }
          }
        }
      } else if (e.key === 'Enter' && activeCardEvent && !eventForm?.open) {
        const targetEl = e.target as HTMLElement | null;
        if (
          typeof targetEl?.closest === 'function' &&
          targetEl.closest(
            'button, a, [role="button"], [role="tab"], [role="radio"], [role="menuitem"], [role="option"], [role="switch"]'
          )
        ) {
          return;
        }
        if (canEditEvent(activeCardEvent, calendars)) {
          e.preventDefault();
          openEditEventForm(activeCardEvent);
        }
      } else if (lower === 't') {
        e.preventDefault();
        goToCalendarToday();
      } else if (lower === 'd') {
        e.preventDefault();
        setCalendarSpan('day');
      } else if (lower === 'w') {
        e.preventDefault();
        setCalendarSpan('week');
      } else if (lower === 'm') {
        e.preventDefault();
        setCalendarSpan('month');
      } else if (lower === 'n') {
        e.preventDefault();
        handleOpenNewDefault();
      } else if ((e.key === 'Delete' || e.key === 'Backspace') && activeCardEvent) {
        if (canEditEvent(activeCardEvent, calendars)) {
          e.preventDefault();
          void deleteEvent(activeCardEvent.id, 'single');
          closeActiveCard();
        } else {
          pushToast({ text: 'Change this event in Google Calendar.', tone: 'note' });
        }
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    settingsOpen,
    commandBarOpen,
    shortcutsOpen,
    accountsModalOpen,
    composeOpen,
    linkWarning,
    contextMenu,
    freeTimesOpen,
    isCardOpen,
    closeActiveCard,
    stepCalendarPeriod,
    activeCardEvent,
    handleDuplicateEvent,
    anchorDate,
    calendarSpan,
    eventForm?.open,
    visibleEvents,
    selectEvent,
    openEditEventForm,
    setCalendarAnchorDate,
    goToCalendarToday,
    setCalendarSpan,
    handleOpenNewDefault,
    calendars,
    deleteEvent,
    pushToast,
  ]);

  // Compute smart floating card placement (strictly below day headers, placed beside target block even when opened from toolbar)
  const cardPlacement = useMemo(() => {
    if (!isCardOpen) return null;
    const container: RectBox = {
      left: 0,
      top: headerBottomPx,
      width: sheetSize.width,
      height: Math.max(240, sheetSize.height - headerBottomPx),
    };

    let effectiveAnchor = cardAnchor;
    if (!effectiveAnchor && calendarSpan !== 'month') {
      const targetStartIso = eventForm?.open
        ? eventForm.draft.start
        : activeCardEvent?.start;
      const targetEndIso = eventForm?.open
        ? eventForm.draft.end
        : activeCardEvent?.end;
      const targetIsAllDay = eventForm?.open
        ? eventForm.draft.isAllDay
        : Boolean(activeCardEvent?.isAllDay);
      if (targetStartIso) {
        const startDate = new Date(targetStartIso);
        if (!Number.isNaN(startDate.getTime())) {
          const visibleDays = getVisibleSpanDays(anchorDate, calendarSpan, {
            weekStart: preferences.weekStart,
            showsWeekends: preferences.showsWeekends,
          });
          const dayIndex = visibleDays.findIndex((d) => isSameLocalDay(d, startDate));
          if (dayIndex >= 0 && visibleDays.length > 0) {
            const hasSecondTz = Boolean(
              preferences.secondTimeZone && preferences.secondTimeZone.trim().length > 0
            );
            const totalGutter = PRIMARY_GUTTER_WIDTH + (hasSecondTz ? SECOND_GUTTER_WIDTH : 0);
            const stripW = Math.max(120, sheetSize.width - totalGutter - 18);
            const colWidth = stripW / visibleDays.length;
            const colLeft = totalGutter + dayIndex * colWidth;

            if (targetIsAllDay) {
              effectiveAnchor = {
                left: colLeft,
                top: Math.max(0, headerBottomPx - 28),
                width: colWidth,
                height: 28,
              };
            } else {
              const scrollEl = sheetRef.current?.querySelector<HTMLElement>(
                '[data-testid="time-grid-scroll"]'
              );
              const defaultHour =
                typeof preferences.dayStartsHour === 'number' && preferences.dayStartsHour > 0
                  ? Math.min(Math.floor(preferences.dayStartsHour), 8)
                  : 7;
              const scrollTop = scrollEl ? scrollEl.scrollTop : defaultHour * HOUR_HEIGHT;
              const startHour = startDate.getHours() + startDate.getMinutes() / 60;
              const endMs = targetEndIso ? Date.parse(targetEndIso) : startDate.getTime() + 3_600_000;
              const durationHours = Math.max(
                0.5,
                (Number.isFinite(endMs) ? endMs - startDate.getTime() : 3_600_000) / 3_600_000
              );
              const topInSheet = headerBottomPx + 8 + startHour * HOUR_HEIGHT - scrollTop;
              effectiveAnchor = {
                left: colLeft,
                top: Math.max(headerBottomPx + 4, topInSheet),
                width: colWidth,
                height: Math.max(32, durationHours * HOUR_HEIGHT),
              };
            }
          }
        }
      }
    }

    return placeCardBeside(
      effectiveAnchor,
      container,
      { width: EVENT_CARD_WIDTH, height: 420 },
      8,
      12
    );
  }, [
    isCardOpen,
    headerBottomPx,
    sheetSize.width,
    sheetSize.height,
    cardAnchor,
    calendarSpan,
    eventForm,
    activeCardEvent,
    anchorDate,
    preferences.weekStart,
    preferences.showsWeekends,
    preferences.secondTimeZone,
    preferences.dayStartsHour,
  ]);

  // Typography for toolbar title
  const toolbarTitleTypo = resolveRoleTypography(
    ink,
    compact ? 'title' : 'body',
    compact ? 700 : 600,
    'display'
  );
  const showToolbarTitle = compact || calendarSpan !== 'month';
  const showQuickAdd = !compact && sheetSize.width >= 960;
  const showFreeTimesWord = sheetSize.width >= 700;
  const showNewEventWord = sheetSize.width >= 560;
  const gutterPad = compact ? EDGE.gutterCompact : EDGE.gutter;
  const noun = spanNoun(calendarSpan);

  return (
    <div
      ref={rootRef}
      data-testid="calendar-screen"
      style={{
        display: 'flex',
        flexDirection: 'row',
        width: '100%',
        height: '100%',
        minHeight: 0,
        overflow: 'hidden',
        position: 'relative',
      }}
    >
      {/* Left Pane: CalendarSidebar (hidden in compact <760px windows) */}
      {!compact && (
        <>
          <CalendarSidebar
            width={sidebarWidth}
            now={now}
            visibleEvents={visibleEvents}
            onOpenFreeTimes={() => setFreeTimesOpen(true)}
            onAddMailEventSuggestion={handleAddMailSuggestion}
          />
          <PaneResizeHandle
            boundary="calendarColumn"
            current={sidebarWidth}
            min={sidebarRange.min}
            max={sidebarRange.max}
            topOffset={0}
            onResize={(w) => setPaneWidth('calendarColumn', w, false)}
            onResizeEnd={(w) => setPaneWidth('calendarColumn', w, true)}
            onReset={() => resetPaneWidth('calendarColumn')}
          />
        </>
      )}

      {/* Right Pane: Main Calendar Sheet */}
      <main
        ref={sheetRef}
        aria-label="Calendar"
        className="woozy-sheet"
        style={{
          flex: 1,
          minWidth: 0,
          height: `calc(100% - ${ROOT_LAYOUT.sheetGap * 2}px)`,
          marginTop: ROOT_LAYOUT.sheetGap,
          marginRight: ROOT_LAYOUT.sheetGap,
          marginBottom: ROOT_LAYOUT.sheetGap,
          marginLeft: compact ? ROOT_LAYOUT.sheetGap : 0,
          display: 'flex',
          flexDirection: 'column',
          position: 'relative',
          overflow: 'hidden',
        }}
      >
        {/* Main Toolbar (Height.regular = 36px per DESIGN.md:124) */}
        <header
          role="toolbar"
          aria-label="Calendar toolbar"
          onClick={(e) => {
            if (e.target === e.currentTarget && isCardOpen) tryDismissCard();
          }}
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.m,
            minHeight: HEIGHT.regular,
            paddingLeft: gutterPad,
            paddingRight: compact ? SPACE.m : SPACE.l,
            paddingTop: SPACE.l,
            paddingBottom: SPACE.m,
            flexShrink: 0,
          }}
        >
          {/* Period Title & Sync Dot */}
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, minWidth: 0 }}>
            {showToolbarTitle && (
              <h1
                data-testid="calendar-period-title"
                className="woozy-role-display"
                style={{
                  margin: 0,
                  fontFamily: toolbarTitleTypo.fontFamily,
                  fontSize: toolbarTitleTypo.fontSizePx,
                  fontWeight: toolbarTitleTypo.fontWeight,
                  letterSpacing: toolbarTitleTypo.letterSpacingPx,
                  lineHeight: toolbarTitleTypo.lineHeightCss,
                  color: rgbaToCss(ink.primary),
                  whiteSpace: 'nowrap',
                }}
              >
                {periodTitle}
              </h1>
            )}
            {status.calendar.syncing && <ProgressDot label="Fetching your calendar" />}
          </div>

          <div style={{ flex: 1, minWidth: 0 }} />

          {/* Optional Quick-Add BoxField when room permits */}
          {showQuickAdd && (
            <div style={{ width: 220, flexShrink: 1 }}>
              <BoxField
                label="Quick add an event"
                value={quickAddText}
                onChange={setQuickAddText}
                placeholder="Quick add: lunch fri 1pm"
                typeStyle="note"
                leading={
                  <MailIcon
                    icon="plus"
                    size={ICON_SIZE.control}
                    weight={500}
                    color={rgbaToCss(ink.secondary)}
                  />
                }
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    handleQuickAddSubmit();
                  } else if (e.key === 'Escape') {
                    e.currentTarget.blur();
                  }
                }}
              />
            </div>
          )}

          {/* Today quiet button — hidden when already on today, room preserved! */}
          <div
            data-testid="calendar-today-slot"
            aria-hidden={atToday || undefined}
            style={{
              opacity: atToday ? 0 : 1,
              visibility: atToday ? 'hidden' : 'visible',
              pointerEvents: atToday ? 'none' : 'auto',
              flexShrink: 0,
              transition: 'opacity 120ms ease-out',
            }}
          >
            <TextButton
              title="Today"
              tone="quiet"
              size="regular"
              disabled={atToday}
              help={calendarSpan === 'day' ? 'Today, T' : `This ${noun}, T`}
              onClick={goToCalendarToday}
            />
          </div>

          {/* Prev / Next Period Arrows */}
          <div style={{ display: 'inline-flex', alignItems: 'center', flexShrink: 0 }}>
            <IconButton
              icon="chevron.left"
              label={`Previous ${noun}`}
              help={`Previous ${noun}, K`}
              size="regular"
              onClick={() => stepCalendarPeriod(-1)}
            />
            <IconButton
              icon="chevron.right"
              label={`Next ${noun}`}
              help={`Next ${noun}, J`}
              size="regular"
              onClick={() => stepCalendarPeriod(1)}
            />
          </div>

          {/* Span Switcher Segmented (Day | 3 days | Week | Month) */}
          <Segmented<CalendarSpan>
            label="Calendar view"
            size="regular"
            value={calendarSpan}
            options={[
              { value: 'day', title: 'Day', help: 'Day, D' },
              { value: 'threeDay', title: '3 days', help: '3 days' },
              { value: 'week', title: 'Week', help: 'Week, W' },
              { value: 'month', title: 'Month', help: 'Month, M' },
            ]}
            onChange={setCalendarSpan}
          />

          {/* Share Free Times Button */}
          {showFreeTimesWord ? (
            <TextButton
              title="Share free times"
              tone="quiet"
              size="regular"
              icon="clock"
              help="Pick and share open time slots"
              onClick={() => setFreeTimesOpen(true)}
            />
          ) : (
            <IconButton
              icon="clock"
              label="Share free times"
              help="Share free times"
              size="regular"
              onClick={() => setFreeTimesOpen(true)}
            />
          )}

          {/* Compact-only Refresh Button */}
          {compact && (
            <IconButton
              icon="arrow.clockwise"
              label="Refresh calendar"
              help="Fetch your calendar again, Ctrl+R"
              size="regular"
              onClick={() => void refreshCalendar()}
            />
          )}

          {/* Primary Action: New Event */}
          <MailButton
            title="New event"
            icon="plus"
            role="primary"
            size="regular"
            iconOnly={!showNewEventWord}
            help="New event, N"
            onClick={handleOpenNewDefault}
          />
        </header>

        {/* Calendar Sync Error Banner */}
        {status.calendar.error && (
          <div
            style={{
              paddingLeft: gutterPad + EDGE.hang,
              paddingRight: SPACE.l + EDGE.hang,
              paddingBottom: SPACE.s,
              flexShrink: 0,
            }}
          >
            <Banner
              tone="red"
              text={status.calendar.error}
              actionTitle="Try again"
              onAction={() => void refreshCalendar()}
            />
          </div>
        )}

        {/* Active Grid (MonthGridView or TimeGridView) */}
        {calendarSpan === 'month' ? (
          <MonthGridView
            anchorDate={anchorDate}
            now={now}
            calendars={calendars}
            events={visibleEvents}
            preferences={preferences}
            selectedEventId={selectedEventId}
            sheetRef={sheetRef}
            onHeaderBottomChange={setHeaderBottomPx}
            onShowDay={(day) => {
              setCalendarAnchorDate(formatIsoDate(day));
              setCalendarSpan('day');
            }}
            onCreateOnDay={handleCreateOnMonthDay}
            onEventClick={(ev, rect) => handleOpenEvent(ev, rect)}
            onEventContextMenu={(ev, x, y) => setContextMenu({ event: ev, x, y })}
            onOpenNewDefault={handleOpenNewDefault}
          />
        ) : (
          <TimeGridView
            span={calendarSpan}
            anchorDate={anchorDate}
            now={now}
            calendars={calendars}
            events={visibleEvents}
            preferences={preferences}
            selectedEventId={selectedEventId}
            eventForm={eventForm}
            sheetRef={sheetRef}
            onHeaderBottomChange={setHeaderBottomPx}
            onDayHeaderClick={(day) => {
              setCalendarAnchorDate(formatIsoDate(day));
              setCalendarSpan('day');
            }}
            onEmptySlotClick={handleEmptySlotClick}
            onAllDayClick={handleAllDayClick}
            onEventClick={(ev, rect) => handleOpenEvent(ev, rect)}
            onEventContextMenu={(ev, x, y) => setContextMenu({ event: ev, x, y })}
            onResizeEventEnd={handleResizeEventEnd}
            onTaskDrop={handleTaskDrop}
            onOpenNewDefault={handleOpenNewDefault}
            onBackgroundClick={tryDismissCard}
          />
        )}

        {/* Floating EventFormCard Layer (never covers day headers!) */}
        {isCardOpen && cardPlacement && (
          <>
            {/* Transparent scrim when form is dirty (shakes on outside click) or clean (dismisses) */}
            <div
              aria-hidden="true"
              data-testid="event-card-scrim"
              onClick={tryDismissCard}
              style={{
                position: 'absolute',
                inset: 0,
                zIndex: 40,
              }}
            />
            <div
              data-testid="event-card-layer"
              style={{
                position: 'absolute',
                left: cardPlacement.x,
                top: cardPlacement.y,
                zIndex: 45,
              }}
            >
              <EventFormCard
                form={eventForm}
                event={activeCardEvent}
                now={now}
                maxHeight={cardPlacement.maxHeight}
                shakeKey={shakeKey}
                onDirtyChange={setFormDirty}
                onClose={closeActiveCard}
              />
            </div>
          </>
        )}
      </main>

      {/* Event Context Menu (Duplicate / Delete with recurring scope confirmation — UX-037) */}
      {contextMenu && (
        <EventContextMenuPopover
          x={contextMenu.x}
          y={contextMenu.y}
          event={contextMenu.event}
          canDelete={canEditEvent(contextMenu.event, calendars)}
          onDuplicate={() => handleDuplicateEvent(contextMenu.event)}
          onDelete={(scope) => {
            const target = contextMenu.event;
            setContextMenu(null);
            void deleteEvent(target.id, scope);
          }}
        />
      )}

      {/* Interactive Share Free Times Modal */}
      <FreeTimesModal
        open={freeTimesOpen}
        now={now}
        visibleEvents={visibleEvents}
        onClose={() => setFreeTimesOpen(false)}
      />
    </div>
  );
}

// MARK: - Event Right-Click Context Menu

interface EventContextMenuPopoverProps {
  readonly x: number;
  readonly y: number;
  readonly event: CalendarEvent;
  readonly canDelete: boolean;
  readonly onDuplicate: () => void;
  readonly onDelete: (scope: SeriesScope) => void;
}

function EventContextMenuPopover({
  x,
  y,
  event,
  canDelete,
  onDuplicate,
  onDelete,
}: EventContextMenuPopoverProps): React.ReactElement {
  const ink = useInk();
  const [hovered, setHovered] = useState<string | null>(null);
  const [confirmingSeriesDelete, setConfirmingSeriesDelete] = useState(false);
  const edgeColor = boxEdge(ink, ink.isDark || ink.increaseContrast ? ink.rule : ink.rim);
  const edgeW = boxEdgeWidth(ink, STROKE.edge(ink));
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 600, 'label');

  const safeLeft =
    typeof window !== 'undefined' ? Math.min(x, Math.max(8, window.innerWidth - 210)) : x;
  const safeTop =
    typeof window !== 'undefined' ? Math.min(y, Math.max(8, window.innerHeight - 160)) : y;

  return (
    <div
      role="menu"
      aria-label="Event actions"
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: 'fixed',
        left: safeLeft,
        top: safeTop,
        minWidth: confirmingSeriesDelete ? 196 : 160,
        padding: SPACE.xs,
        backgroundColor: rgbaToCss(ink.raised),
        borderRadius: ink.radius.box,
        border: `${edgeW}px solid ${rgbaToCss(edgeColor)}`,
        boxShadow: shadowsToCss(ink.floatingShadows),
        zIndex: 115,
        display: 'flex',
        flexDirection: 'column',
        gap: 2,
      }}
    >
      {confirmingSeriesDelete ? (
        <>
          <div
            style={{
              padding: `${SPACE.xs}px ${SPACE.s}px`,
              fontFamily: smallTypo.fontFamily,
              fontSize: smallTypo.fontSizePx,
              fontWeight: 600,
              color: rgbaToCss(ink.secondary),
            }}
          >
            Delete recurring event
          </div>
          {(
            [
              ['single', 'Only this event'],
              ['future', 'This and following'],
              ['all', 'All events'],
            ] as const
          ).map(([scope, label]) => (
            <button
              key={scope}
              type="button"
              role="menuitem"
              onClick={() => onDelete(scope)}
              onMouseEnter={() => setHovered(scope)}
              onMouseLeave={() => setHovered(null)}
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'center',
                minHeight: HEIGHT.compact,
                padding: `0 ${SPACE.s}px`,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: hovered === scope ? rgbaToCss(ink.hover) : 'transparent',
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.red),
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              {label}
            </button>
          ))}
          <button
            type="button"
            role="menuitem"
            onClick={() => setConfirmingSeriesDelete(false)}
            onMouseEnter={() => setHovered('back')}
            onMouseLeave={() => setHovered(null)}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'center',
              minHeight: HEIGHT.compact,
              padding: `0 ${SPACE.s}px`,
              border: 'none',
              borderRadius: ink.radius.compact,
              backgroundColor: hovered === 'back' ? rgbaToCss(ink.hover) : 'transparent',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.secondary),
              cursor: 'pointer',
              textAlign: 'left',
            }}
          >
            Back
          </button>
        </>
      ) : (
        <>
          <button
            type="button"
            role="menuitem"
            onClick={onDuplicate}
            onMouseEnter={() => setHovered('dup')}
            onMouseLeave={() => setHovered(null)}
            className="woozy-focusable"
            style={{
              display: 'flex',
              alignItems: 'center',
              minHeight: HEIGHT.compact,
              padding: `0 ${SPACE.s}px`,
              border: 'none',
              borderRadius: ink.radius.compact,
              backgroundColor: hovered === 'dup' ? rgbaToCss(ink.hover) : 'transparent',
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              color: rgbaToCss(ink.primary),
              cursor: 'pointer',
              textAlign: 'left',
            }}
          >
            Duplicate
          </button>
          {canDelete && (
            <button
              type="button"
              role="menuitem"
              onClick={() => {
                if (event.isRecurring) {
                  setConfirmingSeriesDelete(true);
                } else {
                  onDelete('single');
                }
              }}
              onMouseEnter={() => setHovered('del')}
              onMouseLeave={() => setHovered(null)}
              className="woozy-focusable"
              style={{
                display: 'flex',
                alignItems: 'center',
                minHeight: HEIGHT.compact,
                padding: `0 ${SPACE.s}px`,
                border: 'none',
                borderRadius: ink.radius.compact,
                backgroundColor: hovered === 'del' ? rgbaToCss(ink.hover) : 'transparent',
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.red),
                cursor: 'pointer',
                textAlign: 'left',
              }}
            >
              Delete
            </button>
          )}
        </>
      )}
    </div>
  );
}
