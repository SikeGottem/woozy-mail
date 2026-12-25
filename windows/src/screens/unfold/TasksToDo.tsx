// "4 tasks to do" under today's name in the calendar: opens the list, where they can be ticked off or dragged onto the day.
import React, { useLayoutEffect, useRef, useState } from 'react';
import { pileLineWords } from '../../components/tasks/pile';
import { useApp } from '../../state/AppContext';
import { rgbaToCss } from '../../theme/contrast';
import { useInk } from '../../theme/ThemeProvider';
import { CalendarTasks } from '../calendar/CalendarTasks';
import { anchorOf, type MenuAnchor } from './UnfoldMenu';
import { UnfoldPopover } from './UnfoldPopover';
import { wordsStyle } from './unfoldStyle';

const LEAST = 120;
const MOST = 420;

/** How many of today's tasks are open, or 0 when tasks are off. */
function useTasksToDo(): number {
  const { preferences, todayTasks } = useApp();
  return preferences.showsTasks ? todayTasks.filter((task) => task.status !== 'done').length : 0;
}

/** The word under today's name: what is on today, or with nothing on it the pile there is to clear. Null when there is neither. */
export function useTasksWord(): string | null {
  const { preferences, taskPile } = useApp();
  const count = useTasksToDo();
  if (count > 0) return count === 1 ? '1 task to do' : `${count} tasks to do`;
  return preferences.showsTasks && taskPile.length > 0 ? pileLineWords(taskPile.length) : null;
}

export function TasksToDo({ now }: { readonly now: Date }): React.ReactElement | null {
  const ink = useInk();
  const title = useTasksWord();
  const word = useRef<HTMLButtonElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const [anchor, setAnchor] = useState<MenuAnchor | null>(null);
  const [tall, setTall] = useState(240);

  useLayoutEffect(() => {
    const el = list.current;
    if (!anchor || !el) return undefined;
    const measure = (): void => {
      if (el.offsetHeight > 0) setTall(el.offsetHeight + 2);
    };
    measure();
    if (typeof ResizeObserver === 'undefined') return undefined;
    const watch = new ResizeObserver(measure);
    watch.observe(el);
    return () => watch.disconnect();
  }, [anchor]);

  if (title === null && !anchor) return null;
  return (
    <>
      <button
        ref={word}
        type="button"
        title="See today's tasks"
        aria-haspopup="dialog"
        aria-expanded={anchor !== null}
        data-testid="tasks-to-do"
        onClick={() => setAnchor((open) => (open ? null : anchorOf(word.current)))}
        className="unfold-tasks woozy-focusable unfold-inset"
        style={{ ...wordsStyle(ink, 13), color: rgbaToCss(ink.primary) }}
      >
        {title ?? 'No tasks to do'}
      </button>
      {anchor && (
        <UnfoldPopover
          label="Today's tasks"
          anchor={anchor}
          width={310}
          // As tall as its tasks, up to a point.
          height={Math.min(Math.max(tall, LEAST), MOST)}
          onClose={() => setAnchor(null)}
          data-testid="tasks-popover"
        >
          <div style={{ height: '100%', overflowY: 'auto' }}>
            <div ref={list} style={{ padding: '0 12px 16px' }}>
              <CalendarTasks now={now} inset={22} />
            </div>
          </div>
        </UnfoldPopover>
      )}
    </>
  );
}
