// Today's tasks in the calendar: tick one off, add one, drag one onto a day to give it a time, and move what is left from earlier days.
import React, { useMemo, useState } from 'react';
import { LineField, MailIcon, SectionHeader, TextButton, Tick } from '../../components/ui';
import { ClearPile } from '../../components/tasks/ClearPile';
import { useApp } from '../../state/AppContext';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, SPACE } from '../../theme/types';
import type { TodoTask } from '../../types/models';
import {
  addLocalDays,
  formatClock24ToLabel,
  formatIsoDate,
  parseIsoDate,
  startOfLocalDay,
} from '../../utils/dateParser';
import { CALENDAR_TASK_DND_MIME, LONG_WEEKDAYS, setActiveTaskDrag, type TaskDragPayload } from './calendarHelpers';

export interface CalendarTasksProps {
  readonly now: Date;
  /** Where the rows' words start: the ticks sit in this margin. */
  readonly inset: number;
}

export function CalendarTasks({ now, inset: rowMargin }: CalendarTasksProps): React.ReactElement {
  const {
    bridge,
    todayTasks,
    allTasks,
    addTask,
    completeTask,
    updateTask,
    refreshTasksAndProjects,
    preferences,
    pushToast,
  } = useApp();
  const ink = useInk();
  const [taskDraft, setTaskDraft] = useState('');
  const [tickedIds, setTickedIds] = useState<Set<number>>(() => new Set());
  const [catchUpOpen, setCatchUpOpen] = useState(false);
  const [reschedulingTaskId, setReschedulingTaskId] = useState<number | null>(null);
  const [hoveredTaskId, setHoveredTaskId] = useState<number | null>(null);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemibold = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const today = useMemo(() => startOfLocalDay(now), [now]);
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

  return (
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
  );
}
