// Counts how many events the week grid and the month draw again when one event opens, a minute passes, the same events come back from a refresh, or an event is dragged.
import React from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { ThemeProvider } from '../../../theme';
import { DEFAULT_PREFERENCES, type CalendarEvent, type CalendarItem } from '../../../types/models';

const drawn: string[] = [];
const looked: string[] = [];

// Every block works out its face once each time it is drawn, so counting those calls counts the drawing.
vi.mock('../calendarHelpers', async (original) => {
  const real = await original<typeof import('../calendarHelpers')>();
  return {
    ...real,
    // A month's timed events have no face; each works out its look once instead.
    computeEventLook: (...params: Parameters<typeof real.computeEventLook>) => {
      looked.push(params[0].id);
      return real.computeEventLook(...params);
    },
    resolveEventFaceStyle: (params: Parameters<typeof real.resolveEventFaceStyle>[0]) => {
      drawn.push(params.event.id);
      return real.resolveEventFaceStyle(params);
    },
  };
});

// The day's "4 tasks to do" reads the whole app; it is not part of what is counted here.
vi.mock('../../unfold/TasksToDo', () => ({ TasksToDo: () => null, useTasksWord: () => null }));

const { TimeGridView } = await import('../TimeGridView');
const { MonthGridView } = await import('../MonthGridView');

const monday = new Date(2026, 10, 23, 10, 0);
const calendars: CalendarItem[] = [
  { id: 'primary', accountEmail: 'alex@example.com', title: 'Personal', colorHex: '#3b82f6', canEdit: true, isPrimary: true, isSelected: true },
];

function week(): CalendarEvent[] {
  return Array.from({ length: 84 }, (_, index) => {
    const start = new Date(2026, 10, 23 + (index % 7), 7 + Math.floor(index / 7), 0);
    return {
      id: `primary/e${index}`,
      eventId: `e${index}`,
      calendarId: 'primary',
      accountEmail: 'alex@example.com',
      title: `Event ${index}`,
      start: start.toISOString(),
      end: new Date(start.getTime() + 45 * 60_000).toISOString(),
      isAllDay: false,
      location: null,
      notes: null,
      webUrl: null,
      isRecurring: false,
      originalStart: null,
      isFree: false,
      guestCount: 0,
      myResponse: null,
      meetingUrl: null,
      alertMinutes: null,
      iCalUid: null,
      recurringEventId: null,
      canChange: true,
    };
  });
}

function grid(changes: Partial<React.ComponentProps<typeof TimeGridView>> = {}): React.ReactElement {
  return (
    <ThemeProvider initialThemeId="classic" persist={false}>
      <TimeGridView
        span="week"
        anchorDate={new Date(2026, 10, 23)}
        now={monday}
        calendars={calendars}
        events={events}
        preferences={DEFAULT_PREFERENCES}
        selectedEventId={null}
        eventForm={null}
        sheetRef={sheetRef}
        // New functions on every draw, as the screen passes them.
        onHeaderBottomChange={onHeaderBottomChange}
        onDayHeaderClick={() => {}}
        onEmptySlotClick={() => {}}
        onAllDayClick={() => {}}
        onEventClick={() => {}}
        onEventContextMenu={() => {}}
        onResizeEventEnd={() => {}}
        onTaskDrop={() => {}}
        onOpenNewDefault={() => {}}
        onBackgroundClick={() => {}}
        {...changes}
      />
    </ThemeProvider>
  );
}

let events: CalendarEvent[] = [];
const sheetRef = React.createRef<HTMLDivElement>();
const onHeaderBottomChange = (): void => {};

beforeEach(() => {
  events = week();
  drawn.length = 0;
  looked.length = 0;
});
afterEach(cleanup);

describe('the week grid draws only what changed', () => {
  it('draws the opened event and no other', () => {
    const { rerender } = render(grid());
    expect(new Set(drawn).size).toBe(84);
    drawn.length = 0;
    rerender(grid({ selectedEventId: 'primary/e3' }));
    expect(drawn).toEqual(['primary/e3']);
  });

  it('draws only the event a passing minute ended', () => {
    const { rerender } = render(grid());
    drawn.length = 0;
    rerender(grid({ now: new Date(2026, 10, 23, 10, 1) }));
    expect(drawn).toEqual([]);
    rerender(grid({ now: new Date(2026, 10, 23, 10, 46) }));
    expect(drawn).toEqual(['primary/e21']);
  });

  it('draws nothing when a refresh brings the same events back', () => {
    const { rerender } = render(grid());
    drawn.length = 0;
    rerender(grid({ events: week(), calendars: calendars.map((calendar) => ({ ...calendar })), anchorDate: new Date(2026, 10, 23) }));
    expect(drawn).toEqual([]);
  });

  it('draws an event whose title changed', () => {
    const { rerender } = render(grid());
    drawn.length = 0;
    rerender(grid({ events: week().map((event) => (event.eventId === 'e5' ? { ...event, title: 'Moved' } : event)) }));
    expect(drawn).toEqual(['primary/e5']);
    expect(screen.getByText('Moved')).toBeTruthy();
  });

  it('draws only the dragged event while it moves', () => {
    render(grid());
    const block = screen.getByTestId('event-block-primary/e0');
    drawn.length = 0;
    // jsdom's pointer events carry no coordinates; a mouse event under the pointer's name does.
    const pointer = (type: string, clientY: number): void => {
      fireEvent(block, new MouseEvent(type, { bubbles: true, button: 0, clientX: 100, clientY }));
    };
    pointer('pointerdown', 100);
    for (let step = 1; step <= 30; step += 1) pointer('pointermove', 100 + step * 10);
    expect(screen.getByTestId('calendar-move-ghost')).toBeTruthy();
    expect(drawn).toEqual(['primary/e0']);
  });
});

function month(changes: Partial<React.ComponentProps<typeof MonthGridView>> = {}): React.ReactElement {
  return (
    <ThemeProvider initialThemeId="classic" persist={false}>
      <MonthGridView
        anchorDate={new Date(2026, 10, 23)}
        now={monday}
        calendars={calendars}
        events={events}
        preferences={DEFAULT_PREFERENCES}
        selectedEventId={null}
        sheetRef={sheetRef}
        onHeaderBottomChange={onHeaderBottomChange}
        onShowDay={() => {}}
        onCreateOnDay={() => {}}
        onEventClick={() => {}}
        onEventContextMenu={() => {}}
        onMoveEvent={() => {}}
        onOpenNewDefault={() => {}}
        {...changes}
      />
    </ThemeProvider>
  );
}

describe('the month draws only what changed', () => {
  it('draws nothing for a passing minute or a refresh with nothing new', () => {
    const { rerender } = render(month());
    expect(looked.length).toBeGreaterThan(0);
    looked.length = 0;
    rerender(month({ now: new Date(2026, 10, 23, 10, 1) }));
    rerender(month({ events: week(), calendars }));
    expect(looked).toEqual([]);
  });

  it('draws only the day whose event opened', () => {
    const { rerender } = render(month());
    looked.length = 0;
    rerender(month({ selectedEventId: 'primary/e0' }));
    expect(new Set(looked.map((id) => Number(id.replace('primary/e', '')) % 7))).toEqual(new Set([0]));
  });

  it('draws only the day whose event changed', () => {
    const { rerender } = render(month());
    looked.length = 0;
    rerender(month({ events: week().map((event) => (event.eventId === 'e1' ? { ...event, title: 'Moved' } : event)) }));
    expect(new Set(looked.map((id) => Number(id.replace('primary/e', '')) % 7))).toEqual(new Set([1]));
    expect(screen.getByText('Moved')).toBeTruthy();
  });

  it('still opens the day it belongs to', () => {
    const onShowDay = vi.fn();
    const { rerender } = render(month());
    rerender(month({ onShowDay }));
    fireEvent.click(screen.getByLabelText(/^Wednesday 25 /));
    expect(onShowDay.mock.calls[0][0].getDate()).toBe(25);
  });
});
