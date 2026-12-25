// Compact right-side TodayStrip sheet beside Mail (today's upcoming events 24h timeline + suggested email event slot) and unified TasksList (28px tick circles, instant strike-through + Undo toast, inline add LineField).
import React, { useEffect, useMemo, useRef, useState } from 'react';
import { Maximize2, PanelRightClose } from 'lucide-react';
import {
  IconButton,
  LineField,
  MailIcon,
  ProgressDot,
  SectionHeader,
  Tick,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { ClearPile } from '../../components/tasks/ClearPile';
import {
  parseHex,
  rgbaToCss,
  withAlpha,
} from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, SPACE } from '../../theme/types';
import type { BriefEvent, CalendarEvent, TodoTask } from '../../types/models';
import { computeDayEventLayout } from '../../utils/calendarLayout';
import { resolveEventFaceStyle } from '../calendar/calendarHelpers';
import {
  addLocalDays,
  diffCivilDays,
  formatClock24ToLabel,
  formatIsoDate,
  parseIsoDate,
  parseTaskQuickAdd,
  startOfLocalDay,
} from '../../utils/dateParser';
import {
  briefEventToRange,
  formatDayMonth,
  formatHourLabel,
  formatTimeOfDay,
  getFreshBrief,
  is24HourClock,
} from './mailHelpers';

export interface TodayStripProps {
  /** Called when the user clicks the collapse button in the header. */
  readonly onCollapse?: () => void;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

const HOUR_HEIGHT = 44;
const GUTTER_WIDTH = 44;
const WEEKDAY_SHORT = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'] as const;

function wallHoursOnDay(date: Date, dayStart: Date): number {
  return (date.getTime() - dayStart.getTime()) / 3_600_000;
}

export function TodayStrip({
  onCollapse,
  className,
  style,
}: TodayStripProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const {
    calendars,
    calendarEvents,
    hiddenCalendarIds,
    openThreadKey,
    openThreadDetail,
    mailRows,
    openEventInCalendar,
    setActivePlace,
    setCalendarAnchorDate,
    createEvent,
    openNewEventForm,
    preferences,
  } = app;

  const is24 = is24HourClock(preferences);
  const [now, setNow] = useState<Date>(() => new Date());
  const [gridWidth, setGridWidth] = useState(212);
  const [addingSuggestion, setAddingSuggestion] = useState(false);
  const [addedSuggestionKey, setAddedSuggestionKey] = useState<string | null>(null);
  const scrollRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const id = setInterval(() => setNow(new Date()), 60_000);
    return () => clearInterval(id);
  }, []);

  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    const measure = (): void => {
      if (el.clientWidth > 0) setGridWidth(el.clientWidth);
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return;
    const obs = new ResizeObserver(() => measure());
    obs.observe(el);
    return () => obs.disconnect();
  }, []);

  // Inspect open email for an un-added event suggestion
  const openRow = useMemo(() => {
    if (!openThreadKey) return null;
    return (
      mailRows.find((r) => r.id === openThreadKey) ??
      (openThreadDetail?.row.id === openThreadKey ? openThreadDetail.row : null)
    );
  }, [openThreadKey, mailRows, openThreadDetail]);

  const suggestedEvent: BriefEvent | null = useMemo(() => {
    if (!openRow || openRow.event || addedSuggestionKey === openRow.id) return null;
    return getFreshBrief(openRow)?.event ?? null;
  }, [openRow, addedSuggestionKey]);

  const suggestedRange = useMemo(
    () => briefEventToRange(suggestedEvent),
    [suggestedEvent]
  );

  // Strip displays today, or the day of the open email's suggested event
  const activeDay = useMemo(() => {
    if (suggestedRange) return startOfLocalDay(suggestedRange.start);
    return startOfLocalDay(now);
  }, [suggestedRange, now]);

  const activeDayIso = formatIsoDate(activeDay);
  const todayIso = formatIsoDate(now);
  const isShowingToday = activeDayIso === todayIso;

  const hiddenSet = useMemo(() => new Set(hiddenCalendarIds), [hiddenCalendarIds]);
  const calendarById = useMemo(
    () => new Map(calendars.map((c) => [c.id, c])),
    [calendars]
  );

  const visibleEvents = useMemo(
    () => calendarEvents.filter((ev) => !hiddenSet.has(ev.calendarId)),
    [calendarEvents, hiddenSet]
  );

  const dayStartMs = activeDay.getTime();
  const dayEndMs = addLocalDays(activeDay, 1).getTime();

  const allDayEvents = useMemo(
    () =>
      visibleEvents.filter((ev) => {
        if (!ev.isAllDay) return false;
        const s = Date.parse(ev.start);
        const e = Date.parse(ev.end);
        return Number.isFinite(s) && Number.isFinite(e) && s < dayEndMs && e > dayStartMs;
      }),
    [visibleEvents, dayStartMs, dayEndMs]
  );

  // Reserve 14px scrollbar gutter + 6px breathing margin so event borders and Now line never collide with the scrollbar.
  const laneWidth = Math.max(gridWidth - GUTTER_WIDTH - 22, 60);
  const positionedEvents = useMemo(
    () =>
      computeDayEventLayout(visibleEvents, activeDay, laneWidth, {
        hourHeight: HOUR_HEIGHT,
        inset: 0,
      }),
    [visibleEvents, activeDay, laneWidth]
  );

  // Auto-scroll timeline to suggested event, current hour, or first event
  useEffect(() => {
    const el = scrollRef.current;
    if (!el) return;
    let targetHour = 8;
    if (suggestedRange && !suggestedRange.isAllDay) {
      targetHour = Math.max(0, wallHoursOnDay(suggestedRange.start, activeDay) - 1.5);
    } else if (isShowingToday) {
      targetHour = Math.max(0, now.getHours() + now.getMinutes() / 60 - 1.5);
    } else if (positionedEvents.length > 0) {
      targetHour = Math.max(0, (positionedEvents[0].startMs - dayStartMs) / 3_600_000 - 1);
    }
    el.scrollTop = Math.round(targetHour * HOUR_HEIGHT);
  }, [activeDayIso, suggestedEvent?.title]); // eslint-disable-line react-hooks/exhaustive-deps

  const handleOpenCalendarDay = (): void => {
    setCalendarAnchorDate(activeDayIso);
    setActivePlace('calendar');
  };

  const handleAddSuggestion = async (event: React.MouseEvent): Promise<void> => {
    if (!suggestedEvent || !suggestedRange || !openRow) return;
    if (event.altKey) {
      setCalendarAnchorDate(formatIsoDate(suggestedRange.start));
      openNewEventForm({
        title: suggestedEvent.title,
        start: suggestedRange.start.toISOString(),
        end: suggestedRange.end.toISOString(),
        isAllDay: suggestedRange.isAllDay,
        location: suggestedEvent.place ?? '',
      });
      setActivePlace('calendar');
      return;
    }
    const targetCal =
      calendars.find((c) => c.canEdit && c.isPrimary) ??
      calendars.find((c) => c.canEdit) ??
      calendars[0];
    if (!targetCal) return;
    setAddingSuggestion(true);
    try {
      const created = await createEvent(targetCal.id, targetCal.accountEmail, {
        title: suggestedEvent.title,
        start: suggestedRange.start.toISOString(),
        end: suggestedRange.end.toISOString(),
        isAllDay: suggestedRange.isAllDay,
        location: suggestedEvent.place ?? '',
        notes: `From email: “${suggestedEvent.quote}”`,
        repeatRule: null,
        reminder: 'tenMinutes',
        withMeet: false,
        showAsFree: false,
      });
      if (created) setAddedSuggestionKey(openRow.id);
    } finally {
      setAddingSuggestion(false);
    }
  };

  const titleTypo = resolveRoleTypography(ink, 'title', 700, 'display');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 500, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');

  const headerTitle = isShowingToday
    ? 'Today'
    : `${WEEKDAY_SHORT[activeDay.getDay()]} ${formatDayMonth(activeDay, now)}`;

  const nowY = isShowingToday ? wallHoursOnDay(now, activeDay) * HOUR_HEIGHT : null;

  return (
    <aside
      aria-label="Today strip"
      data-testid="today-strip"
      className={className ? `woozy-sheet ${className}` : 'woozy-sheet'}
      style={{
        display: 'flex',
        flexDirection: 'column',
        height: '100%',
        minWidth: 0,
        overflow: 'hidden',
        ...style,
      }}
    >
      {/* Header */}
      <div
        style={{
          flexShrink: 0,
          display: 'flex',
          alignItems: 'flex-start',
          gap: SPACE.xs,
          paddingLeft: SPACE.m + SPACE.hair,
          paddingRight: SPACE.s,
          paddingTop: SPACE.l,
          paddingBottom: SPACE.s,
        }}
      >
        <div
          onClick={handleOpenCalendarDay}
          role="button"
          tabIndex={0}
          onKeyDown={(e) => {
            if (e.key === 'Enter' || e.key === ' ') {
              e.preventDefault();
              handleOpenCalendarDay();
            }
          }}
          className="woozy-focusable"
          style={{
            flex: 1,
            minWidth: 0,
            cursor: 'pointer',
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.hair,
            borderRadius: ink.radius.compact,
          }}
        >
          <h2
            className="woozy-type-title"
            style={{
              margin: 0,
              fontFamily: titleTypo.fontFamily,
              fontSize: titleTypo.fontSizePx,
              fontWeight: titleTypo.fontWeight,
              letterSpacing: titleTypo.letterSpacingPx,
              lineHeight: titleTypo.lineHeightCss,
              color: rgbaToCss(ink.primary),
              whiteSpace: 'nowrap',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
            }}
          >
            {headerTitle}
          </h2>
          {positionedEvents.length === 0 && allDayEvents.length === 0 && (
            <span
              style={{
                fontFamily: noteTypo.fontFamily,
                fontSize: noteTypo.fontSizePx,
                color: rgbaToCss(ink.secondary),
              }}
            >
              Nothing on {isShowingToday ? 'today' : 'this day'}.
            </span>
          )}
        </div>

        <IconButton
          icon={<Maximize2 size={13} strokeWidth={1.75} />}
          label="Open calendar"
          help="Open your calendar, Ctrl+2"
          onClick={handleOpenCalendarDay}
        />
        {onCollapse && (
          <IconButton
            icon={<PanelRightClose size={14} strokeWidth={1.75} />}
            label="Hide Today strip"
            help="Hide Today strip"
            onClick={onCollapse}
          />
        )}
      </div>

      {/* All-day chips + All-day suggested event */}
      {(allDayEvents.length > 0 || (suggestedEvent && suggestedRange?.isAllDay)) && (
        <div
          style={{
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.xs,
            paddingLeft: SPACE.s + SPACE.hair,
            paddingRight: SPACE.s + SPACE.hair,
            paddingBottom: SPACE.s,
          }}
        >
          {allDayEvents.map((ev) => {
            const cal = calendarById.get(ev.calendarId);
            const baseColor = parseHex(cal?.colorHex) ?? ink.accent;
            const face = resolveEventFaceStyle({
              ink,
              event: ev,
              color: baseColor,
              past: false,
              open: false,
              hovering: false,
            });
            return (
              <button
                key={ev.id}
                type="button"
                onClick={() => openEventInCalendar(ev.id)}
                className="woozy-focusable"
                style={{
                  position: 'relative',
                  width: '100%',
                  padding: face.isRuledLeadingBar ? '3px 6px 3px 9px' : '3px 6px',
                  ...face.containerStyle,
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  fontWeight: 500,
                  textAlign: 'left',
                  whiteSpace: 'nowrap',
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  cursor: 'pointer',
                  textDecoration: ev.myResponse === 'declined' ? 'line-through' : 'none',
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
                      width: 2.5,
                      backgroundColor: face.leadingBarColor,
                    }}
                  />
                )}
                {ev.title}
              </button>
            );
          })}

          {suggestedEvent && suggestedRange?.isAllDay && (
            <button
              type="button"
              disabled={addingSuggestion}
              onClick={(e) => void handleAddSuggestion(e)}
              className="woozy-focusable"
              title="Click to add to calendar (Alt-click to edit first)"
              style={{
                width: '100%',
                padding: '4px 8px',
                borderRadius: ink.radius.compact,
                border: `1px dashed ${rgbaToCss(ink.accent)}`,
                backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.16 : 0.08)),
                color: rgbaToCss(ink.accentText),
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                fontWeight: 600,
                textAlign: 'left',
                cursor: 'pointer',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'space-between',
                gap: SPACE.xs,
              }}
            >
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                {suggestedEvent.title}
              </span>
              <span>{addingSuggestion ? '…' : '+ Add'}</span>
            </button>
          )}
        </div>
      )}

      <div style={{ height: 'var(--ink-hairline)', backgroundColor: rgbaToCss(ink.rule), flexShrink: 0 }} />

      {/* Scrollable 24-Hour Mini Events Timeline */}
      <div
        ref={scrollRef}
        data-testid="today-strip-timeline"
        style={{
          flex: 1,
          minHeight: 120,
          overflowY: 'auto',
          scrollbarGutter: 'stable',
          position: 'relative',
        }}
      >
        <div
          style={{
            position: 'relative',
            height: 24 * HOUR_HEIGHT + 20,
            paddingTop: 8,
            paddingBottom: 12,
          }}
        >
          {/* Hour grid lines & labels */}
          {Array.from({ length: 24 }, (_, hour) => (
            <div
              key={hour}
              style={{
                position: 'absolute',
                top: 8 + hour * HOUR_HEIGHT,
                left: 0,
                right: 0,
                pointerEvents: 'none',
              }}
            >
              <div
                style={{
                  marginLeft: GUTTER_WIDTH,
                  marginRight: 16,
                  height: 'var(--ink-hairline)',
                  backgroundColor: rgbaToCss(withAlpha(ink.rule, ink.rule.a * 0.7)),
                }}
              />
              {hour > 0 && (
                <span
                  className="woozy-tabular-nums"
                  style={{
                    position: 'absolute',
                    left: 0,
                    top: -7,
                    width: GUTTER_WIDTH - 6,
                    textAlign: 'right',
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    lineHeight: smallTypo.lineHeightCss,
                    color: rgbaToCss(ink.secondary),
                    whiteSpace: 'nowrap',
                  }}
                >
                  {formatHourLabel(hour, is24)}
                </span>
              )}
            </div>
          ))}

          {/* Positioned calendar event blocks (full theme fidelity across Classic, Noir, Riso, Neubrutal Dark) */}
          {positionedEvents.map((placed) => {
            const ev: CalendarEvent = placed.event;
            const cal = calendarById.get(ev.calendarId);
            const baseColor = parseHex(cal?.colorHex) ?? ink.accent;
            const isPast = placed.endMs < now.getTime();
            const face = resolveEventFaceStyle({
              ink,
              event: ev,
              color: baseColor,
              past: isPast,
              open: false,
              hovering: false,
              cascaded: placed.liesOver,
            });
            const timeRange = `${formatTimeOfDay(new Date(ev.start), is24)}–${formatTimeOfDay(
              new Date(ev.end),
              is24
            )}`;

            return (
              <button
                key={ev.id}
                type="button"
                data-testid={`today-event-${ev.eventId}`}
                title={`${ev.title}, ${timeRange}${ev.location ? `, ${ev.location}` : ''}`}
                onClick={() => openEventInCalendar(ev.id)}
                className="woozy-focusable"
                style={{
                  position: 'absolute',
                  left: GUTTER_WIDTH + placed.x,
                  top: 8 + placed.top,
                  width: Math.max(placed.width, 32),
                  height: Math.max(placed.height, 20),
                  zIndex: placed.layer + 1,
                  padding: face.isRuledLeadingBar ? '3px 6px 3px 9px' : '3px 6px',
                  ...face.containerStyle,
                  borderLeft:
                    !face.isRuledLeadingBar && ink.style.loud === null && ink.style.eventInks === null
                      ? `2.5px solid ${rgbaToCss(baseColor)}`
                      : face.containerStyle.border,
                  textAlign: 'left',
                  overflow: 'hidden',
                  cursor: 'pointer',
                  display: 'flex',
                  flexDirection: 'column',
                  gap: 1,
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
                      width: 2.5,
                      backgroundColor: face.leadingBarColor,
                    }}
                  />
                )}
                <span
                  style={{
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    fontWeight: 500,
                    lineHeight: smallTypo.lineHeightCss,
                    color: face.titleColor,
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: placed.height > 38 ? 'normal' : 'nowrap',
                    display: '-webkit-box',
                    WebkitLineClamp: placed.height > 38 ? 2 : 1,
                    WebkitBoxOrient: 'vertical',
                    textDecoration: ev.myResponse === 'declined' ? 'line-through' : 'none',
                  }}
                >
                  {ev.title}
                </span>
                {placed.height >= 34 && (
                  <span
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
                    {formatTimeOfDay(new Date(ev.start), is24)}
                  </span>
                )}
              </button>
            );
          })}

          {/* Suggested event dashed slot from open email */}
          {suggestedEvent && suggestedRange && !suggestedRange.isAllDay && (
            <button
              type="button"
              disabled={addingSuggestion}
              title="Click to add to calendar (Alt-click to edit first)"
              onClick={(e) => void handleAddSuggestion(e)}
              className="woozy-focusable"
              style={{
                position: 'absolute',
                left: GUTTER_WIDTH,
                top: 8 + wallHoursOnDay(suggestedRange.start, activeDay) * HOUR_HEIGHT,
                width: Math.max(laneWidth - 2, 48),
                height: Math.max(
                  (wallHoursOnDay(suggestedRange.end, activeDay) -
                    wallHoursOnDay(suggestedRange.start, activeDay)) *
                    HOUR_HEIGHT -
                    2,
                  32
                ),
                zIndex: 12,
                padding: '4px 6px',
                borderRadius: ink.radius.compact,
                border: `1.5px dashed ${rgbaToCss(ink.accent)}`,
                backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.1)),
                color: rgbaToCss(ink.accentText),
                textAlign: 'left',
                cursor: 'pointer',
                display: 'flex',
                flexDirection: 'column',
                justifyContent: 'space-between',
                overflow: 'hidden',
              }}
            >
              <span
                style={{
                  fontFamily: smallTypo.fontFamily,
                  fontSize: smallTypo.fontSizePx,
                  fontWeight: 600,
                  overflow: 'hidden',
                  textOverflow: 'ellipsis',
                  whiteSpace: 'nowrap',
                }}
              >
                {suggestedEvent.title}
              </span>
              <span
                style={{
                  fontFamily: tinyTypo.fontFamily,
                  fontSize: tinyTypo.fontSizePx,
                  fontWeight: 600,
                }}
              >
                {addingSuggestion ? 'Adding…' : '+ Add to calendar'}
              </span>
            </button>
          )}

          {/* Live red "now" indicator line */}
          {nowY !== null && (
            <div
              aria-hidden="true"
              style={{
                position: 'absolute',
                left: GUTTER_WIDTH - 3,
                right: 16,
                top: 8 + nowY - 3,
                display: 'flex',
                alignItems: 'center',
                pointerEvents: 'none',
                zIndex: 15,
              }}
            >
              <span
                style={{
                  width: 6,
                  height: 6,
                  borderRadius: '9999px',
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
      </div>

      {/* Unified TasksList pinned at bottom (maxHeight 300px) */}
      <div
        className="woozy-sheet-fill"
        style={{
          flexShrink: 0,
          borderTop: `var(--ink-hairline) solid ${rgbaToCss(ink.rule)}`,
          maxHeight: 300,
          overflowY: 'auto',
          paddingBottom: SPACE.l,
          maskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
          WebkitMaskImage: 'linear-gradient(to bottom, #000 calc(100% - 14px), transparent 100%)',
        }}
      >
        <TasksList
          margin={GUTTER_WIDTH}
          headingInset={SPACE.m + SPACE.hair}
          showsTime={false}
        />
      </div>
    </aside>
  );
}

// MARK: - Unified TasksList (DESIGN.md §Tasks, TasksList.swift)

export interface TasksListProps {
  /** Left margin hosting the 28px tick circles so titles align with the column's text edge. */
  readonly margin?: number;
  /** Left inset for the "Tasks" SectionHeader. Defaults to `margin`. */
  readonly headingInset?: number;
  readonly showsHeading?: boolean;
  readonly showsTime?: boolean;
  readonly className?: string;
  readonly style?: React.CSSProperties;
}

export function TasksList({
  margin = 32,
  headingInset,
  showsHeading = true,
  showsTime = true,
  className,
  style,
}: TasksListProps): React.ReactElement {
  const ink = useInk();
  const { todayTasks, addTask, completeTask, preferences } = useApp();
  const is24 = is24HourClock(preferences);

  const [draft, setDraft] = useState('');
  const [adding, setAdding] = useState(false);
  // Instant strike-through set while completion RPC / Undo toast runs
  const [tickedIds, setTickedIds] = useState<Set<number>>(() => new Set());
  // Keep recently-ticked items visible briefly with strikethrough for tactile confirmation
  const [recentlyTicked, setRecentlyTicked] = useState<TodoTask[]>([]);
  const timersRef = useRef<Map<number, ReturnType<typeof setTimeout>>>(new Map());

  useEffect(() => {
    return () => {
      for (const t of timersRef.current.values()) clearTimeout(t);
      timersRef.current.clear();
    };
  }, []);

  // If Undo restores a task back into `todayTasks`, clear its struck state immediately
  useEffect(() => {
    const liveIds = new Set(todayTasks.map((t) => t.id));
    setTickedIds((prev) => {
      let changed = false;
      const next = new Set(prev);
      for (const id of prev) {
        if (liveIds.has(id)) {
          // Only keep ticked while our short animation timer is still active
          if (!timersRef.current.has(id)) {
            next.delete(id);
            changed = true;
          }
        }
      }
      return changed ? next : prev;
    });
    setRecentlyTicked((prev) => prev.filter((item) => !liveIds.has(item.id)));
  }, [todayTasks]);

  const now = new Date();
  const todayIso = formatIsoDate(now);

  const openTasks = useMemo(() => {
    const live = todayTasks.filter((t) => t.status !== 'done' && t.status !== 'skipped');
    const liveIds = new Set(live.map((t) => t.id));
    const struck = recentlyTicked.filter((t) => !liveIds.has(t.id));
    return [...live, ...struck];
  }, [todayTasks, recentlyTicked]);

  const overdueCount = useMemo(
    () =>
      todayTasks.filter(
        (t) =>
          t.status !== 'done' &&
          t.dueDate &&
          (diffCivilDays(todayIso, t.dueDate) ?? 0) < 0
      ).length,
    [todayTasks, todayIso]
  );

  const parsedPreview = useMemo(() => {
    if (!draft.trim()) return null;
    return parseTaskQuickAdd(draft, now);
  }, [draft, now]);

  const handleTick = (task: TodoTask): void => {
    if (tickedIds.has(task.id)) return;
    setTickedIds((prev) => new Set(prev).add(task.id));
    setRecentlyTicked((prev) => [task, ...prev.filter((x) => x.id !== task.id)]);

    // Fire explicit completion + Undo toast immediately
    void completeTask(task.id);

    const timer = setTimeout(() => {
      timersRef.current.delete(task.id);
      setRecentlyTicked((prev) => prev.filter((x) => x.id !== task.id));
      setTickedIds((prev) => {
        const next = new Set(prev);
        next.delete(task.id);
        return next;
      });
    }, 650);
    timersRef.current.set(task.id, timer);
  };

  const handleAdd = async (): Promise<void> => {
    const raw = draft.trim();
    if (!raw || adding) return;
    const parsed = parseTaskQuickAdd(raw, new Date());
    const cleanTitle = parsed.title.trim() || raw;
    setAdding(true);
    setDraft('');
    try {
      await addTask({
        title: cleanTitle,
        dueDate: parsed.dueDate ?? todayIso,
        dueTime: parsed.dueTime,
        section: 'today',
        recurring: parsed.recurring,
        estimatedMinutes: parsed.estimatedMinutes,
      });
    } finally {
      setAdding(false);
    }
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const openCount = todayTasks.filter((t) => t.status !== 'done' && t.status !== 'skipped').length;

  return (
    <section
      aria-label="Today's tasks"
      data-testid="today-tasks-list"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: 0,
        ...style,
      }}
    >
      {showsHeading && (
        <SectionHeader
          title="Tasks"
          count={openCount > 0 ? openCount : undefined}
          style={{
            paddingLeft: headingInset ?? margin,
            paddingRight: SPACE.m,
            paddingTop: SPACE.m,
            paddingBottom: SPACE.xs,
          }}
        />
      )}

      {overdueCount > 0 && (
        <div
          style={{
            paddingLeft: margin,
            paddingRight: SPACE.m,
            paddingBottom: SPACE.xs,
            fontFamily: smallTypo.fontFamily,
            fontSize: smallTypo.fontSizePx,
            color: rgbaToCss(ink.amber),
          }}
        >
          {overdueCount === 1 ? '1 from earlier' : `${overdueCount} from earlier`}
        </div>
      )}

      <ClearPile margin={margin} />

      {openTasks.length === 0 ? (
        <div
          style={{
            paddingLeft: margin,
            paddingRight: SPACE.m,
            minHeight: HEIGHT.compact,
            display: 'flex',
            alignItems: 'center',
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Nothing left for today.
        </div>
      ) : (
        openTasks.map((task) => {
          const isDone = tickedIds.has(task.id) || task.status === 'done';
          const dueLabel = formatTaskDueBadge(task, todayIso, is24);
          return (
            <div
              key={task.id}
              data-testid={`today-task-row-${task.id}`}
              data-done={isDone ? 'true' : 'false'}
              title={
                !showsTime && dueLabel
                  ? dueLabel.late
                    ? 'Late'
                    : `Due ${dueLabel.words}`
                  : undefined
              }
              style={{
                display: 'flex',
                alignItems: 'flex-start',
                minHeight: HEIGHT.compact,
                paddingRight: SPACE.m,
              }}
            >
              {/* 28px tick circle centered in margin */}
              <div
                style={{
                  width: margin,
                  flexShrink: 0,
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'center',
                }}
              >
                <button
                  type="button"
                  aria-label={isDone ? `${task.title} done` : `Tick off ${task.title}`}
                  title={isDone ? 'Done' : 'Tick it off'}
                  disabled={isDone}
                  onClick={() => handleTick(task)}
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
                    cursor: isDone ? 'default' : 'pointer',
                    borderRadius: ink.radius.compact,
                  }}
                >
                  <Tick done={isDone} started={task.inProgress} size={15} />
                </button>
              </div>

              <span
                style={{
                  flex: 1,
                  minWidth: 0,
                  paddingTop: 4,
                  paddingBottom: 4,
                  fontFamily: noteTypo.fontFamily,
                  fontSize: noteTypo.fontSizePx,
                  lineHeight: noteTypo.lineHeightCss,
                  color: rgbaToCss(isDone ? ink.secondary : ink.primary),
                  textDecoration: isDone ? 'line-through' : 'none',
                  display: '-webkit-box',
                  WebkitLineClamp: 2,
                  WebkitBoxOrient: 'vertical',
                  overflow: 'hidden',
                  transition: 'color 120ms ease-out',
                }}
              >
                {task.title}
              </span>

              {showsTime && !isDone && dueLabel && (
                <span
                  className="woozy-tabular-nums"
                  style={{
                    paddingTop: 4,
                    paddingLeft: SPACE.s,
                    fontFamily: smallTypo.fontFamily,
                    fontSize: smallTypo.fontSizePx,
                    color: rgbaToCss(dueLabel.late ? ink.red : ink.secondary),
                    whiteSpace: 'nowrap',
                    flexShrink: 0,
                  }}
                >
                  {dueLabel.words}
                </span>
              )}
            </div>
          );
        })
      )}

      {/* Inline Add Task LineField */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          minHeight: HEIGHT.compact,
          paddingRight: SPACE.m,
          marginTop: SPACE.xs,
        }}
      >
        <div
          style={{
            width: margin,
            flexShrink: 0,
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'center',
          }}
        >
          {adding ? (
            <ProgressDot decorative />
          ) : (
            <MailIcon icon="plus" size={ICON_SIZE.inline} color={rgbaToCss(ink.secondary)} />
          )}
        </div>
        <div style={{ flex: 1, minWidth: 0 }}>
          <LineField
            label="Add a task"
            value={draft}
            onChange={setDraft}
            placeholder="Add a task"
            typeStyle="note"
            disabled={adding}
            onKeyDown={(e) => {
              if (e.key === 'Enter' && draft.trim()) {
                e.preventDefault();
                void handleAdd();
              } else if (e.key === 'Escape' && draft) {
                e.preventDefault();
                setDraft('');
              }
            }}
          />
        </div>
      </div>

      {parsedPreview && parsedPreview.chips.length > 0 && (
        <div
          style={{
            paddingLeft: margin,
            paddingRight: SPACE.m,
            paddingTop: 2,
            display: 'flex',
            flexWrap: 'wrap',
            gap: SPACE.xs,
          }}
        >
          {parsedPreview.chips.map((chip, idx) => (
            <span
              key={`${chip.kind}-${idx}`}
              style={{
                fontFamily: smallTypo.fontFamily,
                fontSize: 11,
                color: rgbaToCss(ink.accentText),
                backgroundColor: rgbaToCss(withAlpha(ink.accent, 0.1)),
                padding: '1px 6px',
                borderRadius: ink.radius.compact,
              }}
            >
              {chip.label}
            </span>
          ))}
        </div>
      )}
    </section>
  );
}

function formatTaskDueBadge(
  task: TodoTask,
  todayIso: string,
  is24Hour: boolean
): { words: string; late: boolean } | null {
  if (task.minutesLate && task.minutesLate > 0) {
    return { words: 'late', late: true };
  }
  if (task.dueDate) {
    const diff = diffCivilDays(todayIso, task.dueDate);
    if (diff !== null && diff < 0) {
      const parsed = parseIsoDate(task.dueDate);
      return {
        words: parsed ? `From ${WEEKDAY_SHORT[parsed.getDay()]}` : 'Earlier',
        late: false,
      };
    }
    if (diff === 0 && task.dueTime) {
      return { words: formatClock24ToLabel(task.dueTime.slice(0, 5), is24Hour), late: false };
    }
  }
  return null;
}
