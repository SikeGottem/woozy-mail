// Left Calendar sidebar column: interactive Mini Month, Calendar Sets switcher, calendar toggles, Today's TasksList, Needs you quick list, and mail event suggestions.
import React, { useEffect, useMemo, useState } from 'react';
import {
  Chip,
  Dot,
  IconButton,
  LineField,
  MailIcon,
  ProgressDot,
  SectionHeader,
  TextButton,
  Tick,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { ClearPile } from '../../components/tasks/ClearPile';
import {
  calendarMark,
  eventEdge,
  isSquareMark,
  loudFill,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { FloodPane, useInk } from '../../theme/ThemeProvider';
import { EDGE, HEIGHT, ICON_SIZE, SPACE, STROKE } from '../../theme/types';
import type { CalendarEvent, CalendarItem, InboxRow, TodoTask } from '../../types/models';
import { firstDayOfWeek } from '../../utils/calendarLayout';
import {
  addLocalDays,
  formatClock24ToLabel,
  formatIsoDate,
  parseIsoDate,
  startOfLocalDay,
} from '../../utils/dateParser';
import {
  CALENDAR_TASK_DND_MIME,
  eventOccursOnDay,
  formatMonthHeading,
  getCalendarColorRgba,
  getVisibleSpanDays,
  getWeekdayInitials,
  isSameLocalDay,
  LONG_WEEKDAYS,
  setActiveTaskDrag,
  SHORT_MONTHS,
  type TaskDragPayload,
} from './calendarHelpers';

export interface CalendarSidebarProps {
  readonly width: number;
  readonly now: Date;
  readonly visibleEvents: readonly CalendarEvent[];
  readonly onOpenFreeTimes: () => void;
  readonly onAddMailEventSuggestion?: (row: InboxRow) => void;
}

export function CalendarSidebar({
  width,
  now,
  visibleEvents,
  onOpenFreeTimes,
  onAddMailEventSuggestion,
}: CalendarSidebarProps): React.ReactElement {
  const {
    bridge,
    bridgeMode,
    calendars,
    calendarSpan,
    calendarAnchorDate,
    setCalendarAnchorDate,
    hiddenCalendarIds,
    toggleCalendarVisibility,
    showAllCalendars,
    calendarSets,
    activeCalendarSetId,
    applyCalendarSet,
    saveCalendarSet,
    deleteCalendarSet,
    refreshCalendar,
    status,
    todayTasks,
    allTasks,
    addTask,
    completeTask,
    updateTask,
    refreshTasksAndProjects,
    mailRows,
    openThreadInMail,
    setActivePlace,
    preferences,
    pushToast,
  } = useApp();

  const ink = useInk();
  const anchorDate = useMemo(
    () => parseIsoDate(calendarAnchorDate) ?? startOfLocalDay(now),
    [calendarAnchorDate, now]
  );

  // Mini-month tracks its own displayed month so prev/next arrows browse freely,
  // syncing automatically when the main anchor date changes months.
  const [miniMonthDate, setMiniMonthDate] = useState<Date>(
    () => new Date(anchorDate.getFullYear(), anchorDate.getMonth(), 1)
  );
  useEffect(() => {
    setMiniMonthDate(new Date(anchorDate.getFullYear(), anchorDate.getMonth(), 1));
  }, [anchorDate]);

  const [savingSet, setSavingSet] = useState(false);
  const [newSetName, setNewSetName] = useState('');
  const [bridgeSets, setBridgeSets] = useState<Array<{ id: string; name: string; shownIds: string[] }> | null>(null);
  const [activeBridgeSetId, setActiveBridgeSetId] = useState<string | null>(null);
  const [taskDraft, setTaskDraft] = useState('');
  const [tickedIds, setTickedIds] = useState<Set<number>>(() => new Set());
  const [catchUpOpen, setCatchUpOpen] = useState(false);
  const [reschedulingTaskId, setReschedulingTaskId] = useState<number | null>(null);
  const [hoveredTaskId, setHoveredTaskId] = useState<number | null>(null);
  const [hoveredNeedId, setHoveredNeedId] = useState<string | null>(null);

  // Sync persisted Calendar Sets from the native Electron Bridge when live (use AppContext sets in demo mode).
  useEffect(() => {
    if (bridgeMode !== 'electron') {
      setBridgeSets(null);
      return;
    }
    let cancelled = false;
    void bridge
      .rpc<{ sets?: Array<{ id: string; name: string; shownIds?: string[]; calendarIds?: string[] }> }>('calendar.sets.list')
      .then((res) => {
        if (cancelled || !Array.isArray(res?.sets)) return;
        setBridgeSets(
          res.sets.map((s) => ({
            id: s.id,
            name: s.name,
            shownIds: Array.isArray(s.shownIds) ? s.shownIds : Array.isArray(s.calendarIds) ? s.calendarIds : [],
          }))
        );
      })
      .catch(() => {
        // Older bridge — keep AppContext local sets.
      });
    return () => {
      cancelled = true;
    };
  }, [bridge, bridgeMode]);

  const effectiveSets = bridgeSets ?? calendarSets;
  const effectiveActiveSetId = bridgeSets ? activeBridgeSetId : activeCalendarSetId;

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemibold = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyMedTypo = resolveRoleTypography(ink, 'tiny', 500, 'label');

  const today = useMemo(() => startOfLocalDay(now), [now]);
  const hiddenSet = useMemo(() => new Set(hiddenCalendarIds), [hiddenCalendarIds]);
  const allVisible = hiddenCalendarIds.length === 0;

  // Compute 6-week mini-month grid (42 days)
  const miniGridDays = useMemo(() => {
    const first = new Date(miniMonthDate.getFullYear(), miniMonthDate.getMonth(), 1);
    const gridStart = firstDayOfWeek(first, preferences.weekStart);
    return Array.from({ length: 42 }, (_, i) => addLocalDays(gridStart, i));
  }, [miniMonthDate, preferences.weekStart]);

  // Active span days highlighted in mini-month
  const activeSpanDayKeys = useMemo(() => {
    const days = getVisibleSpanDays(anchorDate, calendarSpan, {
      weekStart: preferences.weekStart,
      showsWeekends: preferences.showsWeekends,
    });
    return new Set(days.map((d) => formatIsoDate(d)));
  }, [anchorDate, calendarSpan, preferences.weekStart, preferences.showsWeekends]);

  const alignedWeekStartKey = useMemo(() => {
    if (calendarSpan !== 'week') return null;
    return formatIsoDate(firstDayOfWeek(anchorDate, preferences.weekStart));
  }, [anchorDate, calendarSpan, preferences.weekStart]);

  // Days in the mini-month that have at least one visible event (for subtle density dot)
  const eventDayKeys = useMemo(() => {
    const keys = new Set<string>();
    for (const day of miniGridDays) {
      if (visibleEvents.some((ev) => eventOccursOnDay(ev, day))) {
        keys.add(formatIsoDate(day));
      }
    }
    return keys;
  }, [miniGridDays, visibleEvents]);

  const weekdayInitials = useMemo(
    () => getWeekdayInitials(preferences.weekStart),
    [preferences.weekStart]
  );

  // Needs you rows (unreplied, unhandled, non-bulk)
  const needsYouRows = useMemo(() => {
    return mailRows.filter(
      (r) =>
        !r.thread.isBulk &&
        !r.isHandled &&
        !r.thread.isReplied &&
        r.brief?.kind === 'needsYou'
    );
  }, [mailRows]);

  // Mail-detected event suggestions not yet linked
  const mailEventSuggestions = useMemo(() => {
    return mailRows
      .filter((r) => r.brief?.event !== null && r.brief?.event !== undefined && r.event === null)
      .slice(0, 3);
  }, [mailRows]);

  const todayIso = useMemo(() => formatIsoDate(today), [today]);

  const openTasks = useMemo(
    () => todayTasks.filter((t) => t.status !== 'done'),
    [todayTasks]
  );

  // Overdue open tasks from earlier days for the Catch-Up Pass ("N from earlier" — P-11)
  const earlierTasks = useMemo(() => {
    const source = allTasks.length > 0 ? allTasks : todayTasks;
    const seen = new Set<number>();
    const list: TodoTask[] = [];
    for (const t of source) {
      if (t.status === 'done' || seen.has(t.id)) continue;
      if (t.dueDate && t.dueDate < todayIso) {
        seen.add(t.id);
        list.push(t);
      }
    }
    return list;
  }, [allTasks, todayTasks, todayIso]);

  const handleRescheduleEarlierTask = async (
    task: TodoTask,
    dueDate: string | null,
    label: string
  ): Promise<void> => {
    if (reschedulingTaskId === task.id) return;
    setReschedulingTaskId(task.id);
    try {
      let rpcHandled = false;
      try {
        await bridge.rpc('tasks.reschedule', { taskId: task.id, dueDate });
        rpcHandled = true;
      } catch {
        // Fallback to standard updateTask when bridge does not expose tasks.reschedule
      }
      if (rpcHandled) {
        await refreshTasksAndProjects();
      } else {
        await updateTask({ taskId: task.id, dueDate });
      }
      pushToast({ text: `Moved "${task.title}" to ${label}`, tone: 'done' });
    } finally {
      setReschedulingTaskId((cur) => (cur === task.id ? null : cur));
    }
  };

  const handleStepMiniMonth = (delta: -1 | 1): void => {
    setMiniMonthDate((prev) => new Date(prev.getFullYear(), prev.getMonth() + delta, 1));
  };

  const handlePickMiniDay = (day: Date): void => {
    setCalendarAnchorDate(formatIsoDate(day));
  };

  const handleApplyEffectiveSet = async (setId: string): Promise<void> => {
    if (!bridgeSets) {
      await applyCalendarSet(setId);
      return;
    }
    const target = bridgeSets.find((s) => s.id === setId);
    if (!target) return;
    const keep = new Set(target.shownIds);
    const nextHidden = calendars.filter((c) => !keep.has(c.id)).map((c) => c.id);
    const curHidden = new Set(hiddenCalendarIds);
    const targetHidden = new Set(nextHidden);
    for (const cal of calendars) {
      const shouldHide = targetHidden.has(cal.id);
      if (curHidden.has(cal.id) !== shouldHide) {
        await toggleCalendarVisibility(cal.id);
      }
    }
    setActiveBridgeSetId(setId);
  };

  const handleCommitCalendarSet = (): void => {
    const trimmed = newSetName.trim();
    if (!trimmed) return;
    const visibleIds = calendars
      .filter((c) => !hiddenSet.has(c.id))
      .map((c) => c.id);
    if (bridgeSets) {
      void bridge
        .rpc<{ set?: { id: string; name: string; shownIds: string[] }; sets?: Array<{ id: string; name: string; shownIds: string[] }> }>(
          'calendar.sets.save',
          { name: trimmed, shownIds: visibleIds }
        )
        .then((res) => {
          if (Array.isArray(res?.sets)) {
            setBridgeSets(res.sets);
          } else if (res?.set) {
            setBridgeSets((prev) => [...(prev ?? []).filter((s) => s.id !== res.set!.id), res.set!]);
          }
          pushToast({ text: `Saved set "${trimmed}"`, tone: 'done' });
          setSavingSet(false);
          setNewSetName('');
        })
        .catch(() => {
          const saved = saveCalendarSet(trimmed);
          if (saved) {
            pushToast({ text: `Saved set "${saved.name}"`, tone: 'done' });
            setSavingSet(false);
            setNewSetName('');
          }
        });
      return;
    }
    const saved = saveCalendarSet(trimmed);
    if (saved) {
      pushToast({ text: `Saved set "${saved.name}"`, tone: 'done' });
      setSavingSet(false);
      setNewSetName('');
    }
  };

  const handleDeleteSetById = (setId: string, setName: string): void => {
    if (bridgeSets) {
      void bridge
        .rpc('calendar.sets.delete', { id: setId, setId })
        .then(() => {
          setBridgeSets((prev) => (prev ? prev.filter((s) => s.id !== setId) : prev));
          setActiveBridgeSetId((cur) => (cur === setId ? null : cur));
          pushToast({ text: `Removed set "${setName}"`, tone: 'done' });
        })
        .catch(() => {
          deleteCalendarSet(setId);
        });
      return;
    }
    deleteCalendarSet(setId);
    pushToast({ text: `Removed set "${setName}"`, tone: 'done' });
  };

  const handleAddTask = async (): Promise<void> => {
    const clean = taskDraft.trim();
    if (!clean) return;
    setTaskDraft('');
    await addTask({
      title: clean,
      dueDate: formatIsoDate(today),
      section: 'today',
    });
  };

  const handleTickTask = (task: TodoTask): void => {
    if (tickedIds.has(task.id)) return;
    setTickedIds((prev) => new Set(prev).add(task.id));
    void completeTask(task.id).finally(() => {
      setTickedIds((prev) => {
        const next = new Set(prev);
        next.delete(task.id);
        return next;
      });
    });
  };

  const handleTaskDragStart = (event: React.DragEvent, task: TodoTask): void => {
    const payload: TaskDragPayload = {
      taskId: task.id,
      title: task.title,
      estimatedMinutes: task.estimatedMinutes,
    };
    setActiveTaskDrag(payload);
    event.dataTransfer.setData(CALENDAR_TASK_DND_MIME, JSON.stringify(payload));
    event.dataTransfer.setData('text/plain', task.title);
    event.dataTransfer.effectAllowed = 'copy';
  };

  const formatTaskDue = (task: TodoTask): { text: string; late: boolean } | null => {
    if (task.minutesLate !== null && task.minutesLate > 0) {
      return { text: 'late', late: true };
    }
    if (task.dueTime && task.dueDate === formatIsoDate(today)) {
      return {
        text: formatClock24ToLabel(task.dueTime.slice(0, 5), preferences.clock === 'twentyFourHour'),
        late: false,
      };
    }
    if (task.dueDate && task.dueDate < formatIsoDate(today)) {
      const parsed = parseIsoDate(task.dueDate);
      if (parsed) {
        return { text: `From ${LONG_WEEKDAYS[parsed.getDay()].slice(0, 3)}`, late: false };
      }
    }
    return null;
  };

  const squareMarks = isSquareMark(ink);
  const rowMargin = EDGE.text - EDGE.box; // 22px

  return (
    <FloodPane
      style={{
        width,
        minWidth: width,
        maxWidth: width,
        height: '100%',
        display: 'flex',
        flexDirection: 'column',
        overflow: 'hidden',
        flexShrink: 0,
      }}
    >
      <aside
        aria-label="Calendar sidebar"
        style={{
          display: 'flex',
          flexDirection: 'column',
          height: '100%',
          overflow: 'hidden',
        }}
      >
        {/* Top Month Header */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.hair,
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
            paddingTop: SPACE.s,
            flexShrink: 0,
          }}
        >
          <h2
            className="woozy-role-display"
            style={{
              margin: 0,
              flex: 1,
              minWidth: 0,
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
            }}
          >
            {formatMonthHeading(miniMonthDate, now)}
          </h2>
          <IconButton
            icon="chevron.left"
            label="Previous month"
            help="Previous month"
            size="compact"
            onClick={() => handleStepMiniMonth(-1)}
          />
          <IconButton
            icon="chevron.right"
            label="Next month"
            help="Next month"
            size="compact"
            onClick={() => handleStepMiniMonth(1)}
          />
          {status.calendar.syncing ? (
            <div
              style={{
                width: HEIGHT.compact,
                height: HEIGHT.compact,
                display: 'inline-flex',
                alignItems: 'center',
                justifyContent: 'center',
              }}
            >
              <ProgressDot label="Fetching your calendar" />
            </div>
          ) : (
            <IconButton
              icon="arrow.clockwise"
              label="Refresh calendar"
              help="Fetch your calendar again, Ctrl+R"
              size="compact"
              onClick={() => void refreshCalendar()}
            />
          )}
        </div>

        {/* Interactive 6-week Mini Month Grid */}
        <div
          role="grid"
          aria-label={`Mini calendar for ${formatMonthHeading(miniMonthDate, now)}`}
          style={{
            paddingLeft: EDGE.text - 9,
            paddingRight: EDGE.text - 9,
            paddingTop: SPACE.m,
            flexShrink: 0,
          }}
        >
          {/* Weekday initials */}
          <div
            aria-hidden="true"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(7, minmax(0, 1fr))',
              marginBottom: SPACE.hair,
            }}
          >
            {weekdayInitials.map((letter, idx) => (
              <span
                key={`${letter}-${idx}`}
                style={{
                  textAlign: 'center',
                  fontFamily: tinyMedTypo.fontFamily,
                  fontSize: tinyMedTypo.fontSizePx,
                  fontWeight: tinyMedTypo.fontWeight,
                  lineHeight: tinyMedTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                {letter}
              </span>
            ))}
          </div>

          {/* 6 Week Rows */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 1 }}>
            {Array.from({ length: 6 }, (_, weekIdx) => {
              const rowDays = miniGridDays.slice(weekIdx * 7, weekIdx * 7 + 7);
              const isRowHighlighted =
                alignedWeekStartKey !== null &&
                formatIsoDate(rowDays[0]) === alignedWeekStartKey;

              return (
                <div
                  key={weekIdx}
                  role="row"
                  style={{
                    display: 'grid',
                    gridTemplateColumns: 'repeat(7, minmax(0, 1fr))',
                    borderRadius: ink.radius.control,
                    backgroundColor: isRowHighlighted ? rgbaToCss(ink.wash) : 'transparent',
                  }}
                >
                  {rowDays.map((day) => {
                    const iso = formatIsoDate(day);
                    const isToday = isSameLocalDay(day, today);
                    const inMonth = day.getMonth() === miniMonthDate.getMonth();
                    const isSelectedDay = isSameLocalDay(day, anchorDate);
                    const washed =
                      !isToday &&
                      ((calendarSpan !== 'month' &&
                        !isRowHighlighted &&
                        activeSpanDayKeys.has(iso)) ||
                        (calendarSpan === 'month' && isSelectedDay));
                    const hasEvents = eventDayKeys.has(iso);

                    return (
                      <MiniMonthDayCell
                        key={iso}
                        day={day}
                        isToday={isToday}
                        inMonth={inMonth}
                        washed={washed}
                        hasEvents={hasEvents}
                        squareMarks={squareMarks}
                        onPick={() => handlePickMiniDay(day)}
                      />
                    );
                  })}
                </div>
              );
            })}
          </div>
        </div>

        {/* Dot-and-name Calendar Visibility Toggles directly under Mini Month (no heading per DESIGN.md:132) */}
        {calendars.length > 0 && (
          <div
            role="group"
            aria-label="Calendars"
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              columnGap: SPACE.m,
              rowGap: SPACE.xs,
              paddingLeft: EDGE.text,
              paddingRight: EDGE.box + SPACE.xs,
              paddingTop: SPACE.s,
              flexShrink: 0,
            }}
          >
            {calendars.map((cal) => (
              <CalendarWordButton
                key={cal.id}
                calendar={cal}
                hidden={hiddenSet.has(cal.id)}
                onToggle={() => void toggleCalendarVisibility(cal.id)}
              />
            ))}
          </div>
        )}

        {/* Calendar Sets Quick Switcher + Free times (Free times always reachable even with <=1 calendar — C-9) */}
        <div
          style={{
            paddingLeft: EDGE.text,
            paddingRight: EDGE.box + SPACE.xs,
            paddingTop: SPACE.s,
            flexShrink: 0,
          }}
        >
          <div
            role="group"
            aria-label="Calendar sets"
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              columnGap: SPACE.s,
              rowGap: SPACE.xs,
            }}
          >
            {calendars.length > 1 && (
              <>
                <Chip
                  kind="choice"
                  title="All"
                  on={allVisible}
                  help="Show all calendars"
                  onClick={() => {
                    setActiveBridgeSetId(null);
                    void showAllCalendars();
                  }}
                />
                {effectiveSets.map((set) => {
                  const isActive = effectiveActiveSetId === set.id && !allVisible;
                  return (
                    <span
                      key={set.id}
                      style={{ display: 'inline-flex', alignItems: 'center', gap: 2 }}
                    >
                      <Chip
                        kind="choice"
                        title={set.name}
                        on={isActive}
                        help={`Show ${set.name} calendars`}
                        onClick={() => void handleApplyEffectiveSet(set.id)}
                      />
                      <button
                        type="button"
                        aria-label={`Remove ${set.name} set`}
                        title={`Remove ${set.name}`}
                        onClick={(e) => {
                          e.stopPropagation();
                          handleDeleteSetById(set.id, set.name);
                        }}
                        className="woozy-focusable"
                        style={{
                          width: 16,
                          height: 16,
                          padding: 0,
                          border: 'none',
                          borderRadius: '9999px',
                          background: 'transparent',
                          color: rgbaToCss(ink.secondary),
                          fontSize: 11,
                          lineHeight: 1,
                          cursor: 'pointer',
                          display: 'inline-flex',
                          alignItems: 'center',
                          justifyContent: 'center',
                        }}
                      >
                        ×
                      </button>
                    </span>
                  );
                })}
                <TextButton
                  title={savingSet ? 'Cancel' : '+ Set'}
                  tone="quiet"
                  help="Save visible calendars as a set"
                  onClick={() => {
                    setSavingSet((v) => !v);
                    setNewSetName('');
                  }}
                />
              </>
            )}
            <TextButton
              title="Free times"
              tone="quiet"
              help="Share open slots from visible calendars"
              onClick={onOpenFreeTimes}
            />
          </div>

          {savingSet && calendars.length > 1 && (
            <div
              style={{
                display: 'flex',
                alignItems: 'center',
                gap: SPACE.s,
                marginTop: SPACE.xs,
              }}
            >
              <LineField
                label="Calendar set name"
                value={newSetName}
                onChange={setNewSetName}
                placeholder="Set name (e.g. Work)"
                typeStyle="note"
                autoFocus
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    handleCommitCalendarSet();
                  } else if (e.key === 'Escape') {
                    e.preventDefault();
                    setSavingSet(false);
                  }
                }}
              />
              <TextButton
                title="Save"
                tone="accent"
                disabled={newSetName.trim().length === 0}
                onClick={handleCommitCalendarSet}
              />
            </div>
          )}
        </div>

        {/* Scrollable Lower Lists: Today's TasksList, Needs you, In your mail */}
        <div
          style={{
            flex: 1,
            minHeight: 0,
            overflowY: 'auto',
            paddingLeft: EDGE.box,
            paddingRight: EDGE.box,
            paddingBottom: SPACE.xl,
            maskImage: 'linear-gradient(to bottom, #000 calc(100% - 16px), transparent 100%)',
            WebkitMaskImage: 'linear-gradient(to bottom, #000 calc(100% - 16px), transparent 100%)',
          }}
        >
          {/* Today's TasksList + Catch-Up Pass ("N from earlier" — P-11) */}
          {preferences.showsTasks && (
            <section aria-label="Today's tasks">
              <SectionHeader
                title="Tasks"
                count={openTasks.length > 0 ? openTasks.length : undefined}
                style={{ paddingLeft: rowMargin, paddingRight: SPACE.m }}
              />
              {earlierTasks.length > 0 && (
                <div
                  data-testid="calendar-catchup-pass"
                  style={{
                    marginLeft: rowMargin - 4,
                    marginRight: SPACE.s,
                    marginBottom: SPACE.xs,
                    padding: `${SPACE.xs}px ${SPACE.s}px`,
                    borderRadius: ink.radius.control,
                    backgroundColor: rgbaToCss(ink.wash),
                  }}
                >
                  <button
                    type="button"
                    aria-expanded={catchUpOpen}
                    onClick={() => setCatchUpOpen((v) => !v)}
                    className="woozy-focusable"
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      justifyContent: 'space-between',
                      width: '100%',
                      padding: 0,
                      border: 'none',
                      background: 'transparent',
                      cursor: 'pointer',
                      fontFamily: noteSemibold.fontFamily,
                      fontSize: smallTypo.fontSizePx,
                      fontWeight: 600,
                      color: rgbaToCss(ink.accent),
                    }}
                  >
                    <span>
                      {earlierTasks.length} from earlier
                    </span>
                    <span style={{ color: rgbaToCss(ink.secondary), fontWeight: 400 }}>
                      {catchUpOpen ? 'Hide' : 'Catch up'}
                    </span>
                  </button>
                  {catchUpOpen && (
                    <div
                      style={{
                        display: 'flex',
                        flexDirection: 'column',
                        gap: SPACE.s,
                        marginTop: SPACE.s,
                      }}
                    >
                      {earlierTasks.slice(0, 5).map((task) => {
                        const busy = reschedulingTaskId === task.id;
                        return (
                          <div
                            key={task.id}
                            style={{
                              display: 'flex',
                              flexDirection: 'column',
                              gap: 4,
                            }}
                          >
                            <span
                              style={{
                                fontFamily: noteTypo.fontFamily,
                                fontSize: smallTypo.fontSizePx,
                                color: rgbaToCss(ink.primary),
                                overflow: 'hidden',
                                textOverflow: 'ellipsis',
                                whiteSpace: 'nowrap',
                              }}
                            >
                              {task.title}
                            </span>
                            <div style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.s }}>
                              <TextButton
                                title="Today"
                                tone="accent"
                                disabled={busy}
                                onClick={() =>
                                  void handleRescheduleEarlierTask(task, todayIso, 'Today')
                                }
                              />
                              <TextButton
                                title="Tomorrow"
                                tone="quiet"
                                disabled={busy}
                                onClick={() =>
                                  void handleRescheduleEarlierTask(
                                    task,
                                    formatIsoDate(addLocalDays(today, 1)),
                                    'Tomorrow'
                                  )
                                }
                              />
                              <TextButton
                                title="Next week"
                                tone="quiet"
                                disabled={busy}
                                onClick={() =>
                                  void handleRescheduleEarlierTask(
                                    task,
                                    formatIsoDate(addLocalDays(today, 7)),
                                    'Next week'
                                  )
                                }
                              />
                              <TextButton
                                title="Drop date"
                                tone="quiet"
                                disabled={busy}
                                onClick={() =>
                                  void handleRescheduleEarlierTask(task, null, 'Later')
                                }
                              />
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  )}
                </div>
              )}
              <ClearPile margin={rowMargin} />
              {openTasks.length === 0 ? (
                <div
                  style={{
                    paddingLeft: rowMargin,
                    minHeight: HEIGHT.compact,
                    display: 'flex',
                    alignItems: 'center',
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    lineHeight: noteTypo.lineHeightCss,
                    color: rgbaToCss(ink.secondary),
                  }}
                >
                  Nothing left for today.
                </div>
              ) : (
                <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                  {openTasks.map((task) => {
                    const done = tickedIds.has(task.id);
                    const due = !done ? formatTaskDue(task) : null;
                    const hovering = hoveredTaskId === task.id;
                    return (
                      <div
                        key={task.id}
                        draggable={!done}
                        onDragStart={(e) => handleTaskDragStart(e, task)}
                        onDragEnd={() => setActiveTaskDrag(null)}
                        onMouseEnter={() => setHoveredTaskId(task.id)}
                        onMouseLeave={() =>
                          setHoveredTaskId((cur) => (cur === task.id ? null : cur))
                        }
                        title={`${task.title}${due ? ` · ${due.text}` : ''} (Drag onto the grid to schedule)`}
                        style={{
                          display: 'flex',
                          alignItems: 'flex-start',
                          gap: SPACE.xs,
                          minHeight: HEIGHT.compact,
                          paddingRight: SPACE.m,
                          borderRadius: ink.radius.compact,
                          backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
                          cursor: done ? 'default' : 'grab',
                          transition: 'background-color 120ms ease-out',
                        }}
                      >
                        <div
                          style={{
                            width: rowMargin + 2,
                            display: 'inline-flex',
                            justifyContent: 'center',
                            flexShrink: 0,
                          }}
                        >
                          <button
                            type="button"
                            aria-label={done ? 'Done' : `Tick off ${task.title}`}
                            title={done ? 'Done' : 'Tick it off'}
                            disabled={done}
                            onClick={() => handleTickTask(task)}
                            className="woozy-focusable woozy-pressable"
                            style={{
                              width: HEIGHT.compact,
                              height: HEIGHT.compact,
                              padding: 0,
                              border: 'none',
                              background: 'transparent',
                              display: 'inline-flex',
                              alignItems: 'center',
                              justifyContent: 'center',
                              cursor: done ? 'default' : 'pointer',
                              borderRadius: ink.radius.compact,
                            }}
                          >
                            <Tick done={done} started={task.inProgress} size={15} />
                          </button>
                        </div>
                        <span
                          style={{
                            flex: 1,
                            minWidth: 0,
                            paddingTop: SPACE.xs + 1,
                            paddingBottom: SPACE.xs + 1,
                            fontFamily: noteTypo.fontFamily,
                            fontSize: noteTypo.fontSizePx,
                            fontWeight: noteTypo.fontWeight,
                            lineHeight: noteTypo.lineHeightCss,
                            color: rgbaToCss(done ? ink.secondary : ink.primary),
                            textDecoration: done ? 'line-through' : 'none',
                            display: '-webkit-box',
                            WebkitLineClamp: 2,
                            WebkitBoxOrient: 'vertical',
                            overflow: 'hidden',
                          }}
                        >
                          {task.title}
                        </span>
                        {due && (
                          <span
                            className="woozy-tabular-nums"
                            style={{
                              flexShrink: 0,
                              paddingTop: SPACE.xs + 1,
                              paddingLeft: SPACE.s,
                              fontFamily: noteTypo.fontFamily,
                              fontSize: noteTypo.fontSizePx,
                              lineHeight: noteTypo.lineHeightCss,
                              color: rgbaToCss(due.late ? ink.red : ink.secondary),
                              whiteSpace: 'nowrap',
                            }}
                          >
                            {due.text}
                          </span>
                        )}
                      </div>
                    );
                  })}
                </div>
              )}

              {/* Inline Add a task row */}
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.xs,
                  minHeight: HEIGHT.compact,
                  paddingRight: SPACE.m,
                  marginTop: SPACE.xs,
                }}
              >
                <span
                  aria-hidden="true"
                  style={{
                    width: rowMargin + 2,
                    display: 'inline-flex',
                    justifyContent: 'center',
                    flexShrink: 0,
                  }}
                >
                  <MailIcon
                    icon="plus"
                    size={ICON_SIZE.inline}
                    weight={500}
                    color={rgbaToCss(ink.secondary)}
                  />
                </span>
                <LineField
                  label="Add a task"
                  value={taskDraft}
                  onChange={setTaskDraft}
                  placeholder="Add a task"
                  typeStyle="note"
                  onKeyDown={(e) => {
                    if (e.key === 'Enter') {
                      e.preventDefault();
                      void handleAddTask();
                    }
                  }}
                />
              </div>
            </section>
          )}

          {/* Compact Needs you quick list (name alone, ask in tooltip per DESIGN.md:132) */}
          {needsYouRows.length > 0 && (
            <section aria-label="Needs you">
              <SectionHeader
                title="Needs you"
                count={needsYouRows.length}
                style={{ paddingLeft: rowMargin, paddingRight: SPACE.m }}
              />
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.hair }}>
                {needsYouRows.slice(0, 4).map((row) => {
                  const sender =
                    row.thread.messages[row.thread.messages.length - 1]?.from.displayName ??
                    row.thread.messages[0]?.from.displayName ??
                    'Unknown';
                  const askTooltip = row.brief?.ask || row.thread.subject;
                  const unread = row.thread.isUnread;
                  const hovering = hoveredNeedId === row.id;

                  return (
                    <button
                      key={row.id}
                      type="button"
                      title={askTooltip}
                      aria-label={`${sender}${unread ? ', unread' : ''}. ${askTooltip}`}
                      onClick={() => void openThreadInMail(row.id)}
                      onMouseEnter={() => setHoveredNeedId(row.id)}
                      onMouseLeave={() =>
                        setHoveredNeedId((cur) => (cur === row.id ? null : cur))
                      }
                      className="woozy-focusable"
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        width: '100%',
                        minHeight: HEIGHT.compact + 4,
                        padding: `${SPACE.xs}px ${SPACE.m}px ${SPACE.xs}px 0`,
                        border: 'none',
                        borderRadius: ink.radius.control,
                        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
                        cursor: 'pointer',
                        textAlign: 'left',
                        transition: 'background-color 120ms ease-out',
                      }}
                    >
                      <span
                        style={{
                          width: rowMargin,
                          display: 'inline-flex',
                          justifyContent: 'center',
                          alignItems: 'center',
                          flexShrink: 0,
                        }}
                      >
                        {unread && <Dot color={ink.accent} size={8} />}
                      </span>
                      <span
                        style={{
                          flex: 1,
                          minWidth: 0,
                          overflow: 'hidden',
                          textOverflow: 'ellipsis',
                          whiteSpace: 'nowrap',
                          fontFamily: (unread ? noteSemibold : noteTypo).fontFamily,
                          fontSize: (unread ? noteSemibold : noteTypo).fontSizePx,
                          fontWeight: (unread ? noteSemibold : noteTypo).fontWeight,
                          lineHeight: noteTypo.lineHeightCss,
                          color: rgbaToCss(ink.primary),
                        }}
                      >
                        {sender}
                      </span>
                    </button>
                  );
                })}
              </div>
              {needsYouRows.length > 4 && (
                <div style={{ paddingLeft: rowMargin, marginTop: SPACE.xs }}>
                  <TextButton
                    title={`${needsYouRows.length - 4} more in mail`}
                    tone="accent"
                    onClick={() => setActivePlace('mail')}
                  />
                </div>
              )}
            </section>
          )}

          {/* In your mail: detected event suggestions (explicit user click only!) */}
          {mailEventSuggestions.length > 0 && onAddMailEventSuggestion && (
            <section aria-label="In your mail">
              <SectionHeader
                title="In your mail"
                style={{ paddingLeft: rowMargin, paddingRight: SPACE.m }}
              />
              <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.xs }}>
                {mailEventSuggestions.map((row) => {
                  const ev = row.brief?.event;
                  if (!ev) return null;
                  const sender = row.thread.messages[0]?.from.displayName ?? '';
                  const whenParts = [ev.date];
                  if (ev.time) {
                    whenParts.push(
                      formatClock24ToLabel(ev.time, preferences.clock === 'twentyFourHour')
                    );
                  }
                  return (
                    <div
                      key={row.id}
                      style={{
                        display: 'flex',
                        alignItems: 'flex-start',
                        gap: SPACE.s,
                        paddingLeft: rowMargin,
                        paddingRight: SPACE.m,
                        paddingTop: SPACE.xs,
                        paddingBottom: SPACE.xs,
                      }}
                    >
                      <button
                        type="button"
                        onClick={() => void openThreadInMail(row.id)}
                        title="Open the email"
                        className="woozy-focusable"
                        style={{
                          flex: 1,
                          minWidth: 0,
                          border: 'none',
                          background: 'transparent',
                          padding: 0,
                          textAlign: 'left',
                          cursor: 'pointer',
                        }}
                      >
                        <div
                          style={{
                            fontFamily: noteSemibold.fontFamily,
                            fontSize: noteSemibold.fontSizePx,
                            fontWeight: 500,
                            lineHeight: noteTypo.lineHeightCss,
                            color: rgbaToCss(ink.primary),
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                            whiteSpace: 'nowrap',
                          }}
                        >
                          {ev.title}
                        </div>
                        <div
                          style={{
                            fontFamily: smallTypo.fontFamily,
                            fontSize: smallTypo.fontSizePx,
                            lineHeight: smallTypo.lineHeightCss,
                            color: rgbaToCss(ink.secondary),
                            overflow: 'hidden',
                            textOverflow: 'ellipsis',
                            whiteSpace: 'nowrap',
                          }}
                        >
                          {whenParts.join(', ')}
                          {sender ? ` · ${sender}` : ''}
                        </div>
                      </button>
                      <TextButton
                        title="Add"
                        tone="accent"
                        help={`Review and add "${ev.title}" to your calendar`}
                        onClick={() => onAddMailEventSuggestion(row)}
                      />
                    </div>
                  );
                })}
              </div>
            </section>
          )}
        </div>

        {/* Quiet Footer (only drawn when in demo mode) */}
        {status.mode === 'demo' && (
          <div
            style={{
              paddingLeft: EDGE.text,
              paddingRight: EDGE.box + SPACE.m,
              paddingTop: SPACE.s,
              paddingBottom: SPACE.m,
              borderTop: `var(--ink-hairline) solid ${rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.65))}`,
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
              flexShrink: 0,
            }}
          >
            Sample data
          </div>
        )}
      </aside>
    </FloodPane>
  );
}

// MARK: - Sub-components

interface MiniMonthDayCellProps {
  readonly day: Date;
  readonly isToday: boolean;
  readonly inMonth: boolean;
  readonly washed: boolean;
  readonly hasEvents: boolean;
  readonly squareMarks: boolean;
  readonly onPick: () => void;
}

function MiniMonthDayCell({
  day,
  isToday,
  inMonth,
  washed,
  hasEvents,
  squareMarks,
  onPick,
}: MiniMonthDayCellProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const typo = resolveRoleTypography(ink, 'small', isToday ? 600 : 400, 'body');

  const textColor = isToday
    ? rgbaToCss(ink.onAccent)
    : !inMonth
      ? rgbaToCss(withAlpha(ink.secondary, ink.secondary.a * 0.55))
      : rgbaToCss(ink.primary);

  const bg = isToday
    ? rgbaToCss(ink.accent)
    : washed
      ? rgbaToCss(ink.wash)
      : hovering
        ? rgbaToCss(ink.hover)
        : 'transparent';

  const outline = ink.style.outline;
  const loudTodayBorder =
    isToday && ink.style.loud !== null && outline
      ? `${Math.min(outline.width, 1.5)}px solid ${rgbaToCss(outline.colour)}`
      : 'none';

  const ariaLabel = `${LONG_WEEKDAYS[day.getDay()]} ${day.getDate()} ${SHORT_MONTHS[day.getMonth()]}${isToday ? ', today' : ''}`;

  return (
    <button
      type="button"
      role="gridcell"
      aria-label={ariaLabel}
      aria-current={isToday ? 'date' : undefined}
      onClick={onPick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable woozy-tabular-nums"
      style={{
        position: 'relative',
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        height: 32,
        padding: 0,
        paddingBottom: 4,
        border: 'none',
        background: 'transparent',
        cursor: 'pointer',
      }}
    >
      <span
        style={{
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: 22,
          height: 22,
          borderRadius: squareMarks ? 0 : '9999px',
          backgroundColor: bg,
          border: loudTodayBorder,
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: 1,
          color: textColor,
          transition: 'background-color 120ms ease-out',
        }}
      >
        {day.getDate()}
      </span>
      {hasEvents && !isToday && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            bottom: 2,
            width: 3,
            height: 3,
            borderRadius: squareMarks ? 0 : '9999px',
            backgroundColor: rgbaToCss(inMonth ? ink.secondary : withAlpha(ink.secondary, 0.45)),
          }}
        />
      )}
    </button>
  );
}

interface CalendarWordButtonProps {
  readonly calendar: CalendarItem;
  readonly hidden: boolean;
  readonly onToggle: () => void;
}

function CalendarWordButton({
  calendar,
  hidden,
  onToggle,
}: CalendarWordButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const typo = resolveRoleTypography(ink, 'note', 400, 'body');

  const rawRgba = getCalendarColorRgba(calendar.id, [calendar], calendar.colorHex);
  const markedColor = calendarMark(ink, rawRgba);
  const isLoud = ink.style.loud !== null;
  const square = ink.style.dots === 'ink' || ink.style.loud?.squareMarks === true;
  const dotFill = hidden
    ? 'transparent'
    : rgbaToCss(isLoud ? loudFill(ink, markedColor) : markedColor);
  const dotBorder = rgbaToCss(isLoud ? eventEdge(ink, markedColor) : markedColor);

  const help = `${hidden ? 'Show this calendar' : 'Hide this calendar'}${calendar.canEdit ? '' : '. View only'}`;

  return (
    <button
      type="button"
      aria-pressed={!hidden}
      aria-label={`${calendar.title}, ${hidden ? 'hidden' : 'shown'}${calendar.canEdit ? '' : ', view only'}`}
      title={help}
      onClick={onToggle}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 6,
        minHeight: HEIGHT.compact,
        paddingLeft: EDGE.word,
        paddingRight: EDGE.word,
        marginLeft: -EDGE.word,
        marginRight: -EDGE.word,
        border: 'none',
        borderRadius: ink.radius.compact,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        cursor: 'pointer',
        transition: 'background-color 120ms ease-out',
      }}
    >
      <span
        aria-hidden="true"
        style={{
          width: 10,
          height: 10,
          borderRadius: square ? 0 : '9999px',
          backgroundColor: dotFill,
          border: `${STROKE.focus}px solid ${dotBorder}`,
          flexShrink: 0,
        }}
      />
      <span
        style={{
          fontFamily: typo.fontFamily,
          fontSize: typo.fontSizePx,
          fontWeight: typo.fontWeight,
          lineHeight: typo.lineHeightCss,
          color: rgbaToCss(hidden ? ink.secondary : ink.primary),
          whiteSpace: 'nowrap',
        }}
      >
        {calendar.title}
      </span>
    </button>
  );
}
