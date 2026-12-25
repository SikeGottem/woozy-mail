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
  parseIsoDate,
  startOfLocalDay,
} from '../../utils/dateParser';
import { useUnchanged } from '../../utils/keepUnchanged';
import { isImeComposing, isTypingTarget } from '../../utils/shortcuts';
import {
  canEditEvent,
  computeDefaultNewEventTimes,
  EVENT_CARD_WIDTH,
  eventOccursOnDay,
  formatPeriodTitle,
  getEventSupportedScopes,
  getVisibleSpanDays,
  HOUR_HEIGHT,
  isAnchorShowingToday,
  isSameLocalDay,
  isSecondTimeZoneActive,
  parseCalendarQuickAddSafe,
  placeCardBeside,
  PRIMARY_GUTTER_WIDTH,
  resolveCalendarQuickAddSafe,
  resolveEventDurationMinutes,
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
    bridge,
    calendars: latestCalendars,
    calendarEvents,
    calendarSpan,
    setCalendarSpan,
    calendarAnchorDate,
    setCalendarAnchorDate,
    stepCalendarPeriod,
    goToCalendarToday,
    hiddenCalendarIds,
    showAllCalendars,
    selectedEventId,
    selectEvent,
    eventForm,
    openNewEventForm,
    openEditEventForm,
    updateEventFormDraft,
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
    ftueOpen,
    linkWarning,
    pushToast,
  } = useApp();

  // A refresh brings every calendar and event back as a new object; the ones that say the same stay as they were.
  const calendars = useUnchanged(latestCalendars);

  const ink = useInk();
  const rootRef = useRef<HTMLDivElement | null>(null);
  const sheetRef = useRef<HTMLDivElement | null>(null);
  const mountedRef = useRef(true);
  const prevCompactRef = useRef(false);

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
  const [initialConfirmMode, setInitialConfirmMode] = useState<'delete' | 'seriesDelete' | null>(null);
  const [freeTimesOpen, setFreeTimesOpen] = useState<boolean>(false);
  const [quickAddText, setQuickAddText] = useState<string>('');
  const [contextMenu, setContextMenu] = useState<{
    event: CalendarEvent;
    x: number;
    y: number;
  } | null>(null);

  // C-1: Track dynamically loaded calendar range + extra fetched events outside the default snapshot
  const [loadedRange, setLoadedRange] = useState<{ from: string; to: string }>(() => {
    const base = startOfLocalDay(nowOverride ?? new Date());
    return {
      from: formatIsoDate(addLocalDays(base, -14)),
      to: formatIsoDate(addLocalDays(base, 42)),
    };
  });
  const [extraRangeEvents, setExtraRangeEvents] = useState<CalendarEvent[]>([]);
  const fetchingRangeKeyRef = useRef<string | null>(null);

  // C-3: 5-second delete grace timers (optimistically hide deleted event, cancel before network on Undo)
  const [pendingDeleteIds, setPendingDeleteIds] = useState<Set<string>>(() => new Set());
  const pendingDeleteTimersRef = useRef<Map<string, ReturnType<typeof setTimeout>>>(new Map());

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
    };
  }, []);

  // Sync live clock every 30s unless overridden by prop
  useEffect(() => {
    if (nowOverride) {
      setNow(nowOverride);
      return undefined;
    }
    const id = setInterval(() => setNow(new Date()), 30_000);
    return () => clearInterval(id);
  }, [nowOverride]);

  // C-1: 10-minute background calendar refresh timer (skipped during deterministic tests with nowOverride)
  useEffect(() => {
    if (nowOverride) return undefined;
    const id = setInterval(() => {
      void refreshCalendar();
    }, 10 * 60 * 1000);
    return () => clearInterval(id);
  }, [nowOverride, refreshCalendar]);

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
          setSheetSize((prev) =>
            prev.width === rect.width && prev.height === rect.height
              ? prev
              : { width: rect.width, height: rect.height }
          );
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

  // C-1: Dynamic range expansion when browsing beyond loaded dates or requested by FreeTimesModal
  const ensureRangeLoaded = useCallback(
    async (fromIso: string, toIso: string): Promise<boolean> => {
      if (fromIso >= loadedRange.from && toIso <= loadedRange.to) return true;
      const expandedFrom = fromIso < loadedRange.from ? fromIso : loadedRange.from;
      const expandedTo = toIso > loadedRange.to ? toIso : loadedRange.to;
      const key = `${expandedFrom}:${expandedTo}`;
      if (fetchingRangeKeyRef.current === key) return true;
      fetchingRangeKeyRef.current = key;
      try {
        const snap = await bridge.calendar.refresh({ from: expandedFrom, to: expandedTo });
        if (!mountedRef.current) return false;
        const fetchedEvents = snap?.events;
        if (Array.isArray(fetchedEvents)) {
          setExtraRangeEvents((prev) => {
            const byId = new Map<string, CalendarEvent>();
            for (const ev of prev) byId.set(ev.id, ev);
            for (const ev of fetchedEvents) byId.set(ev.id, ev);
            return Array.from(byId.values());
          });
        }
        setLoadedRange({
          from: snap?.from ? snap.from.slice(0, 10) : expandedFrom,
          to: snap?.to ? snap.to.slice(0, 10) : expandedTo,
        });
        return true;
      } catch {
        return false;
      } finally {
        if (fetchingRangeKeyRef.current === key) {
          fetchingRangeKeyRef.current = null;
        }
      }
    },
    [bridge, loadedRange.from, loadedRange.to]
  );

  useEffect(() => {
    const spanDays = getVisibleSpanDays(anchorDate, calendarSpan, {
      weekStart: preferences.weekStart,
      showsWeekends: preferences.showsWeekends,
    });
    if (spanDays.length === 0) return;
    const first = spanDays[0];
    const last = spanDays[spanDays.length - 1];
    const firstIso = formatIsoDate(first);
    const lastIso = formatIsoDate(last);
    if (firstIso < loadedRange.from || lastIso > loadedRange.to) {
      const paddedFrom = formatIsoDate(addLocalDays(first, -7));
      const paddedTo = formatIsoDate(addLocalDays(last, 21));
      void ensureRangeLoaded(paddedFrom, paddedTo);
    }
  }, [
    anchorDate,
    calendarSpan,
    preferences.weekStart,
    preferences.showsWeekends,
    loadedRange.from,
    loadedRange.to,
    ensureRangeLoaded,
  ]);

  // Merge AppContext events (authoritative for optimistic mutations) + dynamically loaded range events, excluding pending 5s-grace deletes
  const mergedEvents = useMemo(() => {
    const byId = new Map<string, CalendarEvent>();
    for (const ev of extraRangeEvents) {
      if (!pendingDeleteIds.has(ev.id)) byId.set(ev.id, ev);
    }
    for (const ev of calendarEvents) {
      if (!pendingDeleteIds.has(ev.id)) byId.set(ev.id, ev);
    }
    return Array.from(byId.values());
  }, [calendarEvents, extraRangeEvents, pendingDeleteIds]);

  const hiddenSet = useMemo(() => new Set(hiddenCalendarIds), [hiddenCalendarIds]);
  const shownEvents = useMemo(
    () => mergedEvents.filter((ev) => !hiddenSet.has(ev.calendarId)),
    [mergedEvents, hiddenSet]
  );
  const visibleEvents = useUnchanged(shownEvents);

  // C-17: Detect whether current visible span has events on hidden calendars
  const hasHiddenEventsInSpan = useMemo(() => {
    if (hiddenCalendarIds.length === 0) return false;
    const spanDays = getVisibleSpanDays(anchorDate, calendarSpan, {
      weekStart: preferences.weekStart,
      showsWeekends: preferences.showsWeekends,
    });
    return mergedEvents.some(
      (ev) => hiddenSet.has(ev.calendarId) && spanDays.some((d) => eventOccursOnDay(ev, d))
    );
  }, [
    hiddenCalendarIds.length,
    anchorDate,
    calendarSpan,
    preferences.weekStart,
    preferences.showsWeekends,
    mergedEvents,
    hiddenSet,
  ]);

  const compact = rootWidth < ROOT_LAYOUT.compactBreakpoint;

  // C-15: Auto-switch Week -> 3 days when window shrinks below compact breakpoint
  useEffect(() => {
    if (compact && !prevCompactRef.current && calendarSpan === 'week') {
      setCalendarSpan('threeDay');
    }
    prevCompactRef.current = compact;
  }, [compact, calendarSpan, setCalendarSpan]);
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
    () => (selectedEventId ? mergedEvents.find((e) => e.id === selectedEventId) ?? null : null),
    [selectedEventId, mergedEvents]
  );

  const activeCardEvent = useMemo(() => {
    if (eventForm?.mode === 'edit' && eventForm.eventId) {
      return mergedEvents.find((e) => e.id === eventForm.eventId) ?? selectedEvent;
    }
    if (eventForm?.mode === 'create') return null;
    return selectedEvent;
  }, [eventForm, mergedEvents, selectedEvent]);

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
    setInitialConfirmMode(null);
  }, [closeEventForm, selectEvent]);

  // C-10: 6-second Undo toast when Escape discards a dirty event form
  const handleDiscardDirty = useCallback(
    (snapshot: {
      calendarId: string;
      draft: import('../../types/models').EventDraft;
      mode?: 'create' | 'edit';
      eventId?: string;
    }): void => {
      const mode = snapshot.mode ?? eventForm?.mode ?? 'create';
      const eventId = snapshot.eventId ?? eventForm?.eventId;
      pushToast({
        text: mode === 'create' ? 'Discarded new event' : 'Discarded edits',
        tone: 'note',
        action: 'Undo',
        durationMs: 6000,
        onAction: () => {
          if (mode === 'edit' && eventId) {
            const existing = mergedEvents.find((e) => e.id === eventId);
            if (existing) {
              openEditEventForm(existing);
              updateEventFormDraft(snapshot.draft);
              return;
            }
          }
          openNewEventForm({ ...snapshot.draft, calendarId: snapshot.calendarId });
          if (snapshot.draft.reminder === null) {
            updateEventFormDraft({ reminder: null });
          }
        },
      });
    },
    [
      eventForm?.mode,
      eventForm?.eventId,
      pushToast,
      mergedEvents,
      openEditEventForm,
      updateEventFormDraft,
      openNewEventForm,
    ]
  );

  // C-3: 5-second delete grace timer — hides event optimistically and cancels before network call on Undo
  const handleDeleteWithGrace = useCallback(
    (event: CalendarEvent, scope: SeriesScope): void => {
      const existingTimer = pendingDeleteTimersRef.current.get(event.id);
      if (existingTimer) clearTimeout(existingTimer);

      setPendingDeleteIds((prev) => {
        const next = new Set(prev);
        next.add(event.id);
        return next;
      });
      closeActiveCard();

      const timer = setTimeout(() => {
        pendingDeleteTimersRef.current.delete(event.id);
        void deleteEvent(event.id, scope, { silent: true })
          .then(() => {
            if (scope !== 'single') {
              void refreshCalendar();
            }
          })
          .finally(() => {
            if (!mountedRef.current) return;
            setExtraRangeEvents((prev) => prev.filter((e) => e.id !== event.id));
            setPendingDeleteIds((prev) => {
              if (!prev.has(event.id)) return prev;
              const next = new Set(prev);
              next.delete(event.id);
              return next;
            });
          });
      }, 5000);

      pendingDeleteTimersRef.current.set(event.id, timer);

      pushToast({
        text: `Deleted "${event.title}"`,
        tone: 'done',
        action: 'Undo',
        durationMs: 5000,
        countdown: true,
        onAction: () => {
          const pending = pendingDeleteTimersRef.current.get(event.id);
          if (pending) {
            clearTimeout(pending);
            pendingDeleteTimersRef.current.delete(event.id);
          }
          if (mountedRef.current) {
            setPendingDeleteIds((prev) => {
              if (!prev.has(event.id)) return prev;
              const next = new Set(prev);
              next.delete(event.id);
              return next;
            });
          }
        },
      });
    },
    [closeActiveCard, deleteEvent, refreshCalendar, pushToast]
  );

  // Helper to open a brand-new event with macOS-accurate reminder: null default (C-11)
  const openNewWithDefaults = useCallback(
    (prefill?: Partial<import('../../types/models').EventDraft> & { calendarId?: string }): void => {
      setInitialConfirmMode(null);
      openNewEventForm(prefill);
      if (prefill?.reminder === undefined || prefill.reminder === null) {
        updateEventFormDraft({ reminder: null });
      }
    },
    [openNewEventForm, updateEventFormDraft]
  );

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
      // C-13: Clicking the already-open event toggles its card closed
      if (activeCardEvent?.id === event.id) {
        closeActiveCard();
        return;
      }
      setContextMenu(null);
      setInitialConfirmMode(null);
      setCardAnchor(anchor);
      if (canEditEvent(event, calendars)) {
        openEditEventForm(event);
      } else {
        closeEventForm();
        selectEvent(event.id);
      }
    },
    [
      eventForm?.open,
      formDirty,
      activeCardEvent?.id,
      closeActiveCard,
      calendars,
      openEditEventForm,
      closeEventForm,
      selectEvent,
    ]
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
      openNewWithDefaults({
        start: start.toISOString(),
        end: end.toISOString(),
        isAllDay: false,
      });
    },
    [eventForm?.open, tryDismissCard, selectedEvent, selectEvent, setCalendarAnchorDate, openNewWithDefaults]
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
      openNewWithDefaults({
        start: dayStart.toISOString(),
        end: addLocalDays(dayStart, 1).toISOString(),
        isAllDay: true,
      });
    },
    [eventForm?.open, formDirty, setCalendarAnchorDate, openNewWithDefaults]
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
      const { start, end } = computeDefaultNewEventTimes(day, now, preferences);
      setCalendarAnchorDate(formatIsoDate(day));
      setCardAnchor(anchor);
      openNewWithDefaults({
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
      now,
      preferences,
      setCalendarAnchorDate,
      openNewWithDefaults,
    ]
  );

  const handleOpenNewDefault = useCallback((): void => {
    setContextMenu(null);
    setCardAnchor(null);
    selectEvent(null);
    const { start, end } = computeDefaultNewEventTimes(anchorDate, now, preferences);
    openNewWithDefaults({
      start: start.toISOString(),
      end: end.toISOString(),
      isAllDay: false,
    });
  }, [selectEvent, anchorDate, now, preferences, openNewWithDefaults]);

  const handleDuplicateEvent = useCallback(
    (event: CalendarEvent): void => {
      setContextMenu(null);
      setCardAnchor(null);
      openNewWithDefaults({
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
    [openNewWithDefaults]
  );

  const buildEventPatchDraft = useCallback(
    (event: CalendarEvent, startIso: string, endIso: string): import('../../types/models').EventDraft => ({
      title: event.title,
      start: startIso,
      end: endIso,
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
    }),
    []
  );

  // C-8: Move event (TimeGrid drag-to-move or MonthGrid drag-to-day) with 6s Undo toast
  const handleMoveEvent = useCallback(
    (event: CalendarEvent, nextStart: Date, nextEnd: Date): void => {
      if (nextEnd.getTime() <= nextStart.getTime()) return;
      const origStart = event.start;
      const origEnd = event.end;
      const nextStartIso = nextStart.toISOString();
      const nextEndIso = nextEnd.toISOString();
      if (origStart === nextStartIso && origEnd === nextEndIso) return;
      void updateEvent(
        event.id,
        buildEventPatchDraft(event, nextStartIso, nextEndIso),
        'single'
      ).then((updated) => {
        if (!updated) return;
        pushToast({
          text: `Moved "${event.title}"`,
          tone: 'done',
          action: 'Undo',
          durationMs: 6000,
          onAction: () => {
            void updateEvent(
              event.id,
              buildEventPatchDraft(event, origStart, origEnd),
              'single'
            );
          },
        });
      });
    },
    [updateEvent, buildEventPatchDraft, pushToast]
  );

  const handleResizeEventEnd = useCallback(
    (event: CalendarEvent, nextEnd: Date): void => {
      if (nextEnd.getTime() <= Date.parse(event.start)) return;
      const origStart = event.start;
      const origEnd = event.end;
      void updateEvent(
        event.id,
        buildEventPatchDraft(event, event.start, nextEnd.toISOString()),
        'single'
      ).then((updated) => {
        if (!updated) return;
        pushToast({
          text: `Resized "${event.title}"`,
          tone: 'done',
          action: 'Undo',
          durationMs: 6000,
          onAction: () => {
            void updateEvent(
              event.id,
              buildEventPatchDraft(event, origStart, origEnd),
              'single'
            );
          },
        });
      });
    },
    [updateEvent, buildEventPatchDraft, pushToast]
  );

  const handleTaskDrop = useCallback(
    (payload: TaskDragPayload, day: Date, start: Date, anchor: RectBox): void => {
      const lenMin = payload.estimatedMinutes ?? resolveEventDurationMinutes(preferences.eventLength);
      const end = new Date(start.getTime() + lenMin * 60_000);
      setCalendarAnchorDate(formatIsoDate(day));
      setCardAnchor(anchor);
      openNewWithDefaults({
        title: payload.title,
        start: start.toISOString(),
        end: end.toISOString(),
        isAllDay: false,
      });
    },
    [preferences, setCalendarAnchorDate, openNewWithDefaults]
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
        openNewWithDefaults({
          title: ev.title,
          start: start.toISOString(),
          end: end.toISOString(),
          isAllDay: false,
          location: ev.place ?? '',
        });
      } else {
        openNewWithDefaults({
          title: ev.title,
          start: baseDay.toISOString(),
          end: addLocalDays(baseDay, 1).toISOString(),
          isAllDay: true,
          location: ev.place ?? '',
        });
      }
    },
    [now, setCalendarAnchorDate, openNewWithDefaults]
  );

  // C-13: Safe natural-language Quick Add preview + submit
  const quickAddPreview = useMemo(() => {
    const raw = quickAddText.trim();
    if (!raw) return null;
    const parsed = parseCalendarQuickAddSafe(raw, now, preferences.clock === 'twentyFourHour');
    return resolveCalendarQuickAddSafe(parsed, {
      now,
      fallbackDay: anchorDate,
      defaultStartHour: preferences.newEventHour || 9,
      defaultLengthMinutes: resolveEventDurationMinutes(preferences.eventLength),
      is24Hour: preferences.clock === 'twentyFourHour',
    });
  }, [quickAddText, now, anchorDate, preferences]);

  const handleQuickAddSubmit = (): void => {
    const raw = quickAddText.trim();
    if (!raw) return;
    const parsed = parseCalendarQuickAddSafe(raw, now, preferences.clock === 'twentyFourHour');
    const resolved = resolveCalendarQuickAddSafe(parsed, {
      now,
      fallbackDay: anchorDate,
      defaultStartHour: preferences.newEventHour || 9,
      defaultLengthMinutes: resolveEventDurationMinutes(preferences.eventLength),
      is24Hour: preferences.clock === 'twentyFourHour',
    });
    const endDate = resolved.isAllDay ? addLocalDays(resolved.end, 1) : resolved.end;
    setCalendarAnchorDate(formatIsoDate(resolved.start));
    setCardAnchor(null);
    openNewWithDefaults({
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
        ftueOpen ||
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
          if (eventForm?.open && formDirty) {
            handleDiscardDirty({
              draft: eventForm.draft,
              calendarId: eventForm.calendarId,
              mode: eventForm.mode,
              eventId: eventForm.eventId,
            });
          }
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
      } else if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
        e.preventDefault();
        const dir = e.key === 'ArrowRight' ? 1 : -1;
        let nextDay = addLocalDays(anchorDate, dir);
        // C-13: Skip hidden weekend days in work-week view
        if (calendarSpan === 'week' && !preferences.showsWeekends) {
          while (nextDay.getDay() === 0 || nextDay.getDay() === 6) {
            nextDay = addLocalDays(nextDay, dir);
          }
        }
        setCalendarAnchorDate(formatIsoDate(nextDay));
      } else if (e.key === 'ArrowUp' || e.key === 'ArrowDown') {
        const delta = e.key === 'ArrowDown' ? 1 : -1;
        if (calendarSpan === 'month') {
          e.preventDefault();
          setCalendarAnchorDate(formatIsoDate(addLocalDays(anchorDate, delta * 7)));
        } else if (!eventForm?.open) {
          // C-13: Cycle only events on the current anchorDate's agenda
          const dayAgenda = visibleEvents
            .filter((ev) => eventOccursOnDay(ev, anchorDate))
            .sort((a, b) => Date.parse(a.start) - Date.parse(b.start));
          if (dayAgenda.length > 0) {
            e.preventDefault();
            const curIdx = activeCardEvent
              ? dayAgenda.findIndex((ev) => ev.id === activeCardEvent.id)
              : -1;
            const nextIdx =
              curIdx === -1
                ? delta > 0
                  ? 0
                  : dayAgenda.length - 1
                : (curIdx + delta + dayAgenda.length) % dayAgenda.length;
            const targetEv = dayAgenda[nextIdx];
            if (targetEv) {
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
          if (activeCardEvent.isRecurring) {
            // C-2: Prompt for recurring scope instead of silently deleting single
            setInitialConfirmMode('seriesDelete');
            if (!eventForm?.open) {
              openEditEventForm(activeCardEvent);
            }
          } else {
            handleDeleteWithGrace(activeCardEvent, 'single');
          }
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
    ftueOpen,
    linkWarning,
    contextMenu,
    freeTimesOpen,
    isCardOpen,
    eventForm,
    formDirty,
    handleDiscardDirty,
    closeActiveCard,
    stepCalendarPeriod,
    activeCardEvent,
    handleDuplicateEvent,
    anchorDate,
    calendarSpan,
    preferences.showsWeekends,
    visibleEvents,
    selectEvent,
    openEditEventForm,
    setCalendarAnchorDate,
    goToCalendarToday,
    setCalendarSpan,
    handleOpenNewDefault,
    calendars,
    handleDeleteWithGrace,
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
            const hasSecondTz = isSecondTimeZoneActive(preferences.secondTimeZone);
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
  const showToolbarTitle = true;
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

          {/* Optional Quick-Add BoxField when room permits (with live parsed preview — C-13) */}
          {showQuickAdd && (
            <div style={{ width: 220, flexShrink: 1, position: 'relative' }}>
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
                    setQuickAddText('');
                    e.currentTarget.blur();
                  }
                }}
              />
              {quickAddPreview && (
                <div
                  data-testid="calendar-quickadd-preview"
                  style={{
                    position: 'absolute',
                    left: 0,
                    right: 0,
                    top: 'calc(100% + 4px)',
                    zIndex: 55,
                    padding: '4px 8px',
                    borderRadius: ink.radius.compact,
                    backgroundColor: rgbaToCss(ink.raised),
                    border: `1px solid ${rgbaToCss(ink.rule)}`,
                    boxShadow: shadowsToCss(ink.floatingShadows),
                    fontSize: 11,
                    lineHeight: '15px',
                    color: rgbaToCss(ink.secondary),
                    whiteSpace: 'nowrap',
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    pointerEvents: 'none',
                  }}
                >
                  <strong style={{ color: rgbaToCss(ink.primary), fontWeight: 600 }}>
                    {quickAddPreview.title || quickAddText.trim()}
                  </strong>
                  {' · '}
                  {quickAddPreview.previewLine}
                </div>
              )}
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
            hasHiddenEventsInSpan={hasHiddenEventsInSpan}
            onShowAllCalendars={() => void showAllCalendars()}
            onHeaderBottomChange={setHeaderBottomPx}
            onShowDay={(day) => {
              setCalendarAnchorDate(formatIsoDate(day));
              setCalendarSpan('day');
            }}
            onCreateOnDay={handleCreateOnMonthDay}
            onEventClick={(ev, rect) => handleOpenEvent(ev, rect)}
            onEventContextMenu={(ev, x, y) => setContextMenu({ event: ev, x, y })}
            onMoveEvent={handleMoveEvent}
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
            hasHiddenEventsInSpan={hasHiddenEventsInSpan}
            onShowAllCalendars={() => void showAllCalendars()}
            onStepDays={(delta) =>
              setCalendarAnchorDate(formatIsoDate(addLocalDays(anchorDate, delta)))
            }
            onHeaderBottomChange={setHeaderBottomPx}
            onDayHeaderClick={(day) => {
              setCalendarAnchorDate(formatIsoDate(day));
              setCalendarSpan('day');
            }}
            onEmptySlotClick={handleEmptySlotClick}
            onAllDayClick={handleAllDayClick}
            onEventClick={(ev, rect) => handleOpenEvent(ev, rect)}
            onEventContextMenu={(ev, x, y) => setContextMenu({ event: ev, x, y })}
            onMoveEvent={handleMoveEvent}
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
                initialConfirmMode={initialConfirmMode}
                onDirtyChange={setFormDirty}
                onDiscardDirty={handleDiscardDirty}
                onDeleteEvent={handleDeleteWithGrace}
                onSeriesMutated={() => void refreshCalendar()}
                onClose={closeActiveCard}
              />
            </div>
          </>
        )}
      </main>

      {/* Event Context Menu (Duplicate / Delete with recurring scope confirmation — C-2, C-3) */}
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
            handleDeleteWithGrace(target, scope);
          }}
        />
      )}

      {/* Interactive Share Free Times Modal (honest staleness + auto-range loading — C-1, C-5, C-6) */}
      <FreeTimesModal
        open={freeTimesOpen}
        now={now}
        visibleEvents={visibleEvents}
        loadedRange={loadedRange}
        onEnsureRangeLoaded={ensureRangeLoaded}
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
          )
            .filter(([scope]) => getEventSupportedScopes(event).includes(scope))
            .map(([scope, label]) => (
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
