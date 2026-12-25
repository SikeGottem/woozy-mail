// Comprehensive React Testing Library & unit test suite for CalendarScreen, CalendarSidebar, TimeGridView, MonthGridView, EventFormCard, FreeTimesModal, and calendar helpers.
import React, { useEffect } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { resolveInk, ThemeProvider } from '../../../theme';
import { STANDARD_LOOK } from '../../../theme/types';
import type { CalendarEvent, Preferences } from '../../../types/models';
import { computeDayEventLayout } from '../../../utils/calendarLayout';
import { addLocalDays, formatIsoDate, startOfLocalDay } from '../../../utils/dateParser';
import {
  CalendarScreen,
  computeDefaultNewEventTimes,
  computeFreeTimesAccurate,
  formatFreeTimesSlots,
  getEventSupportedScopes,
  getFreeTimesDaysAccurate,
  getSafeExternalUrl,
  isSecondTimeZoneActive,
  parseCalendarQuickAddSafe,
  parseTypedClockInput,
  placeCardBeside,
  resolveCalendarQuickAddSafe,
  resolveEventFaceStyle,
  setLastUsedEventDuration,
  TimeGridView,
} from '../index';
import { UnfoldTopBar } from '../../unfold/UnfoldTopBar';

// Helper component to apply preferences or inspect AppContext state in integration tests
function TestHarness({
  themeId = 'classic',
  prefPatch,
  nowOverride,
  onReady,
}: {
  readonly themeId?: string;
  readonly prefPatch?: Partial<Preferences>;
  readonly nowOverride?: Date;
  readonly onReady?: (api: ReturnType<typeof useApp>) => void;
}): React.ReactElement {
  const client = React.useMemo(() => new BridgeClient({ preferredMode: 'demo' }), []);

  function Inner(): React.ReactElement {
    const app = useApp();
    const appliedRef = React.useRef(false);

    useEffect(() => {
      if (!app.isBootstrapping && !appliedRef.current) {
        appliedRef.current = true;
        app.setActivePlace('calendar');
        if (prefPatch) {
          void app.updatePreferences(prefPatch);
        }
        onReady?.(app);
      }
    }, [app]);

    return (
      <>
        <UnfoldTopBar />
        <CalendarScreen nowOverride={nowOverride} />
        <span data-testid="probe-active-place">{app.activePlace}</span>
        <span data-testid="probe-compose-body">{app.composeDraft.body}</span>
      </>
    );
  }

  return (
    <ThemeProvider initialThemeId={themeId} persist={false}>
      <AppProvider client={client}>
        <Inner />
      </AppProvider>
    </ThemeProvider>
  );
}

afterEach(() => {
  cleanup();
});

describe('calendarHelpers pure utilities', () => {
  it('places floating card beside target and never covers the day header container top', () => {
    const container = { left: 0, top: 110, width: 900, height: 600 };
    // Even if an all-day target sits above container.top, the card is clamped >= container.top + 12
    const allDayTarget = { left: 100, top: 64, width: 120, height: 22 };
    const placed = placeCardBeside(allDayTarget, container, { width: 344, height: 360 });
    expect(placed.y).toBeGreaterThanOrEqual(container.top + 12);
    expect(placed.x).toBeGreaterThanOrEqual(allDayTarget.left + allDayTarget.width + 8);
  });

  it('parses human typed clock inputs accurately', () => {
    expect(parseTypedClockInput('3pm')).toEqual({ hour: 15, minute: 0 });
    expect(parseTypedClockInput('15:30')).toEqual({ hour: 15, minute: 30 });
    expect(parseTypedClockInput('noon')).toEqual({ hour: 12, minute: 0 });
    expect(parseTypedClockInput('midnight')).toEqual({ hour: 0, minute: 0 });
    expect(parseTypedClockInput('9')).toEqual({ hour: 9, minute: 0 });
    expect(parseTypedClockInput('4', { hour: 15, minute: 0 })).toEqual({ hour: 16, minute: 0 });
    expect(parseTypedClockInput('not-a-time')).toBeNull();
  });

  it('enforces safe external URLs only (rejects javascript:, data:, file:)', () => {
    expect(getSafeExternalUrl('https://meet.google.com/abc-defg-hij', true)).toBe(
      'https://meet.google.com/abc-defg-hij'
    );
    expect(getSafeExternalUrl('http://calendar.example/1', true)).toBeNull();
    expect(getSafeExternalUrl('javascript:alert(1)', false)).toBeNull();
    expect(getSafeExternalUrl('file:///C:/Windows/System32/calc.exe', false)).toBeNull();
  });

  it('produces exact theme faces for Noir (2px leading rule), Riso (duotone inks), and Neubrutal (loud + dashed unanswered)', () => {
    const baseEvent: CalendarEvent = {
      id: 'primary/ev-1',
      eventId: 'ev-1',
      calendarId: 'primary',
      accountEmail: 'alex@example.com',
      title: 'Design critique',
      start: '2026-12-11T10:00:00.000Z',
      end: '2026-12-11T11:00:00.000Z',
      isAllDay: false,
      location: null,
      notes: null,
      webUrl: null,
      isRecurring: false,
      originalStart: null,
      isFree: false,
      guestCount: 2,
      myResponse: 'needsAction',
      meetingUrl: null,
      alertMinutes: 10,
      iCalUid: null,
      recurringEventId: null,
      canChange: false,
    };

    const blue = { r: 0.23, g: 0.51, b: 0.96, a: 1 };

    const noirInk = resolveInk('noir', STANDARD_LOOK);
    const noirFace = resolveEventFaceStyle({
      ink: noirInk,
      event: baseEvent,
      color: blue,
      past: false,
      open: false,
      hovering: false,
    });
    expect(noirFace.isRuledLeadingBar).toBe(true);

    const risoInk = resolveInk('riso', STANDARD_LOOK);
    const risoFace = resolveEventFaceStyle({
      ink: risoInk,
      event: { ...baseEvent, myResponse: 'accepted' },
      color: blue,
      past: false,
      open: false,
      hovering: false,
    });
    expect(risoFace.isRuledLeadingBar).toBe(false);
    expect(risoFace.containerStyle.background).toBeTruthy();

    const neuInk = resolveInk('neubrutal', STANDARD_LOOK);
    const neuUnanswered = resolveEventFaceStyle({
      ink: neuInk,
      event: baseEvent,
      color: blue,
      past: false,
      open: false,
      hovering: false,
    });
    expect(neuUnanswered.look.dashed).toBe(true);
    expect(String(neuUnanswered.containerStyle.border)).toContain('dashed');
  });
});

/** Opens the Calendars menu once the calendars are in. */
async function openCalendars(): Promise<HTMLElement> {
  fireEvent.click(await screen.findByTestId('calendars-menu'));
  await screen.findByRole('button', { name: /Personal, shown/i });
  return screen.getByTestId('calendars-popover');
}

describe('CalendarScreen full interactive experience', () => {
  it('renders the free headline, Back, Today and Next, the spans, and the Calendars menu with sets, calendars and Needs you', async () => {
    const morning = startOfLocalDay(new Date());
    morning.setHours(8);
    render(<TestHarness nowOverride={morning} />);
    await openCalendars();

    // The header: a sentence about when you are free, then the words that move and change the calendar
    const header = screen.getByLabelText('Calendar header');
    expect(within(header).getByRole('heading', { level: 1 }).textContent).toMatch(/free/i);
    for (const word of ['Previous week', 'Next week', 'Today', 'Day', 'Week', 'Month']) {
      expect(within(header).getByRole('button', { name: word })).toBeTruthy();
    }
    expect(within(header).getByRole('button', { name: 'Week' }).getAttribute('aria-pressed')).toBe('true');
    expect(screen.getByRole('button', { name: 'New event' })).toBeTruthy();

    // A set shows only its calendars, and All brings them back
    const menu = screen.getByTestId('calendars-popover');
    fireEvent.click(within(menu).getByRole('button', { name: 'Studio' }));
    await waitFor(() => {
      expect(within(menu).getByRole('button', { name: /Personal, hidden/i })).toBeTruthy();
      expect(within(menu).getByRole('button', { name: /Freelance Studio, shown/i })).toBeTruthy();
    });
    fireEvent.click(within(menu).getByRole('button', { name: 'All' }));
    await waitFor(() => {
      expect(within(menu).getByRole('button', { name: /Personal, shown/i })).toBeTruthy();
    });
    expect(within(menu).getByLabelText('Needs you')).toBeTruthy();
  });

  it('names the period in the headline once it is not this one, and Today comes back to it', async () => {
    render(<TestHarness />);
    await screen.findByText('Draft Juniper posts');
    const headline = (): string => screen.getByTestId('calendar-period-title').textContent ?? '';
    const free = headline();
    fireEvent.click(screen.getByRole('button', { name: 'Next week' }));
    expect(headline()).not.toBe(free);
    expect(headline()).toMatch(/\d/);
    fireEvent.click(screen.getByRole('button', { name: 'Today' }));
    expect(headline()).toBe(free);
  });

  it("lists today's tasks behind the tasks word, and adds one typed there", async () => {
    render(<TestHarness />);
    const word = await screen.findByTestId('tasks-to-do');
    expect(word.textContent).toMatch(/\d+ tasks? to do/);
    fireEvent.click(word);
    const popover = await screen.findByTestId('tasks-popover');
    const addTaskInput = within(popover).getByRole('textbox', { name: 'Add a task' });
    fireEvent.change(addTaskInput, { target: { value: 'Pack tripod for Friday' } });
    fireEvent.keyDown(addTaskInput, { key: 'Enter' });
    await waitFor(() => expect(within(popover).getByText('Pack tripod for Friday')).toBeTruthy());
  });

  it('supports Day, Week (honoring showsWeekends), Second Time Zone ruler, and All-day creation', async () => {
    const today = startOfLocalDay(new Date());
    const todayIso = formatIsoDate(today);

    render(
      <TestHarness
        themeId="noir"
        prefPatch={{
          showsWeekends: false,
          secondTimeZone: 'America/New_York',
        }}
      />
    );

    // Wait for events & second timezone preference update
    await waitFor(() => {
      expect(screen.getByTestId('second-tz-ruler')).toBeTruthy();
    });
    expect(screen.getByTestId('second-tz-header').textContent).toBe('NYC');

    // Week view with showsWeekends=false renders 5 columns (Mon-Fri)
    const weekColumns = screen.getAllByTestId(/^day-column-/);
    expect(weekColumns.length).toBe(5);

    // Noir theme renders 2px leading color rule on event blocks
    const ruledBlocks = document.querySelectorAll('[data-event-ruled="true"]');
    expect(ruledBlocks.length).toBeGreaterThan(0);

    // Switch to Day -> 1 column
    fireEvent.click(screen.getByRole('button', { name: 'Day' }));
    expect(screen.getAllByTestId(/^day-column-/).length).toBe(1);
    expect(screen.getByTestId('calendar-now-line')).toBeTruthy();

    // Click All-day row creates an all-day event form prefilled for today!
    fireEvent.click(screen.getByTestId(`all-day-add-${todayIso}`));
    const dialog = screen.getByRole('dialog', { name: 'New event' });
    expect(dialog).toBeTruthy();
    expect(
      within(dialog).getByRole('radio', { name: 'All day' }).getAttribute('aria-checked')
    ).toBe('true');
  });

  it('cascades overlapping events >=30m apart with 1px paper border and renders Neubrutal dashed unanswered outline', () => {
    const today = startOfLocalDay(new Date(2026, 11, 11));
    const at = (h: number, m = 0): string =>
      new Date(today.getFullYear(), today.getMonth(), today.getDate(), h, m).toISOString();

    const events: CalendarEvent[] = [
      {
        id: 'primary/a',
        eventId: 'a',
        calendarId: 'primary',
        accountEmail: 'alex@example.com',
        title: 'First meeting',
        start: at(10, 0),
        end: at(11, 0),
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
        alertMinutes: 10,
        iCalUid: null,
        recurringEventId: null,
        canChange: true,
      },
      {
        id: 'primary/b',
        eventId: 'b',
        calendarId: 'primary',
        accountEmail: 'alex@example.com',
        title: 'Cascaded invite',
        start: at(10, 30),
        end: at(11, 30),
        isAllDay: false,
        location: null,
        notes: null,
        webUrl: null,
        isRecurring: false,
        originalStart: null,
        isFree: false,
        guestCount: 1,
        myResponse: 'needsAction',
        meetingUrl: null,
        alertMinutes: 10,
        iCalUid: null,
        recurringEventId: null,
        canChange: false,
      },
    ];

    // Verify exact cascade math in narrow column (96px -> 2 lanes would be < 56px -> cascades by 16px!)
    const layout = computeDayEventLayout(events, today, 96);
    const second = layout.find((e) => e.id === 'primary/b')!;
    expect(second.liesOver).toBe(true);
    expect(second.x).toBe(18); // inset 2 + 16px cascade step

    const sheetRef = React.createRef<HTMLDivElement>();
    const defaultPrefs: Preferences = {
      opensOn: 'calendar',
      dockBadge: 'needsYou',
      clock: 'twelveHour',
      checksForUpdates: true,
      showsCalendar: true,
      showsTasks: true,
      railProjects: true,
      notifications: 'needsYou',
      quietHours: false,
      quietFrom: 22,
      quietTo: 7,
      eventAlerts: true,
      eventAlertMinutes: 10,
      allDayMorning: false,
      allDayHour: 8,
      taskReminders: true,
      undoSendSeconds: 8,
      undoSeconds: 7,
      afterArchive: 'automatic',
      marksReadOnOpen: true,
      replyDefault: 'replyAll',
      remoteImages: 'load',
      blockTrackers: true,
      plainTextFirst: false,
      refreshSeconds: 30,
      openingFilter: 'lastUsed',
      receiptsStartOpen: 'lastUsed',
      snoozeMorningHour: 8,
      snoozeWeekendHour: 9,
      snoozeLaterHours: 3,
      todayBesideMail: true,
      secondLine: true,
      newMailFrom: 'lastUsed',
      draftsAhead: true,
      draftWriter: 'claudeWhenAvailable',
      weekStart: 'monday',
      calendarOpensOn: 'week',
      eventLength: '60',
      newEventHour: 9,
      dayStartsHour: 7,
      showsWeekends: true,
      newEventCalendar: 'lastUsed',
      secondTimeZone: 'off',
      tasksOpenOn: 'tree',
      treeDirection: 'lastUsed',
      tableSort: 'treeOrder',
      appearance: 'light',
      font: 'theme',
      textSize: 'standard',
      corners: 'theme',
      surface: 'theme',
      selection: 'theme',
      depth: 'theme',
      dividers: 'theme',
      increaseContrast: false,
    };

    render(
      <ThemeProvider initialThemeId="neubrutal" persist={false}>
        <AppProvider client={new BridgeClient({ preferredMode: 'demo' })}>
        <div ref={sheetRef}>
          <TimeGridView
            span="week"
            anchorDate={today}
            now={today}
            calendars={[
              {
                id: 'primary',
                accountEmail: 'alex@example.com',
                title: 'Personal',
                colorHex: '#3b82f6',
                canEdit: true,
                isPrimary: true,
                isSelected: true,
              },
            ]}
            events={events}
            preferences={defaultPrefs}
            selectedEventId={null}
            eventForm={null}
            sheetRef={sheetRef}
            onHeaderBottomChange={() => {}}
            onDayHeaderClick={() => {}}
            onEmptySlotClick={() => {}}
            onAllDayClick={() => {}}
            onEventClick={() => {}}
            onEventContextMenu={() => {}}
            onResizeEventEnd={() => {}}
            onTaskDrop={() => {}}
            onOpenNewDefault={() => {}}
            onBackgroundClick={() => {}}
          />
        </div>
        </AppProvider>
      </ThemeProvider>
    );

    // Week view with default 680px strip -> 7 columns -> ~97px per column -> cascades!
    const cascadedBlock = screen.getByTestId('event-block-primary/b');
    expect(cascadedBlock.getAttribute('data-cascaded')).toBe('true');
    expect(cascadedBlock.getAttribute('data-event-dashed')).toBe('true');
    expect(cascadedBlock.style.border).toContain('dashed');
  });

  it('exercises EventFormCard 3-group creation, detail chips, edit/delete, and Read-Only guest mode', async () => {
    render(<TestHarness />);

    await waitFor(() => {
      expect(screen.getByText('Fernhill rebrand check-in')).toBeTruthy();
    });

    // 1. Clicking a guest event ("Fernhill rebrand check-in", 2 guests) opens READ-ONLY card with RSVP & Join!
    fireEvent.click(screen.getByText('Fernhill rebrand check-in'));
    const readOnlyDialog = screen.getByRole('dialog', { name: 'Event details' });
    expect(readOnlyDialog).toBeTruthy();
    expect(within(readOnlyDialog).getByText('Going?')).toBeTruthy();
    expect(within(readOnlyDialog).getByRole('button', { name: 'Accept' })).toBeTruthy();
    expect(within(readOnlyDialog).getByRole('button', { name: 'Join call' })).toBeTruthy();
    expect(
      within(readOnlyDialog).getByRole('button', { name: 'Change in Google Calendar' })
    ).toBeTruthy();
    // Must NOT show Delete button on guest event
    expect(within(readOnlyDialog).queryByRole('button', { name: /Delete/i })).toBeNull();
    fireEvent.click(within(readOnlyDialog).getByRole('button', { name: 'Close' }));

    // 2. Create a new event using 3-group EventFormCard + detail chips + SwitchToggle
    fireEvent.click(screen.getByRole('button', { name: 'New event' }));
    const createDialog = screen.getByRole('dialog', { name: 'New event' });

    const titleField = within(createDialog).getByRole('textbox', { name: 'Title' });
    fireEvent.change(titleField, { target: { value: 'Coffee with Priya' } });

    // Pick 30 min preset
    fireEvent.click(within(createDialog).getByRole('radio', { name: '30 min' }));

    // Add Place detail chip -> adds "At" row
    fireEvent.click(within(createDialog).getByRole('button', { name: 'Add place' }));
    const placeField = within(createDialog).getByRole('textbox', { name: 'Place' });
    fireEvent.change(placeField, { target: { value: 'Surry Hills' } });

    // Toggle Meet link switch
    fireEvent.click(within(createDialog).getByRole('switch', { name: 'Meet link' }));

    // Click Add
    fireEvent.click(within(createDialog).getByRole('button', { name: 'Add' }));
    await waitFor(() => {
      expect(screen.getByText('Coffee with Priya')).toBeTruthy();
    });

    // 3. Click editable event ("Draft Juniper posts") -> opens Edit form -> inline Delete confirm
    fireEvent.click(screen.getByText('Draft Juniper posts'));
    const editDialog = screen.getByRole('dialog', { name: 'Change event' });
    expect(within(editDialog).getByRole('button', { name: 'Done' })).toBeTruthy();

    fireEvent.click(within(editDialog).getByRole('button', { name: 'Delete' }));
    expect(within(editDialog).getByText('Delete this event?')).toBeTruthy();
    fireEvent.click(within(editDialog).getByRole('button', { name: 'Delete' }));

    await waitFor(() => {
      expect(screen.queryByText('Draft Juniper posts')).toBeNull();
    });
  });

  it('renders MonthGridView with +N more overflow popover and switches to Day view on day click', async () => {
    const today = startOfLocalDay(new Date());
    const todayIso = formatIsoDate(today);
    const extraEventsToCreate = ['Alpha sync', 'Beta review', 'Gamma retro', 'Delta demo'];

    let appApi: ReturnType<typeof useApp> | null = null;
    render(<TestHarness onReady={(api) => (appApi = api)} />);

    await waitFor(() => {
      expect(appApi).not.toBeNull();
      expect(screen.getByText('Draft Juniper posts')).toBeTruthy();
    });

    // Add 4 extra events on today so today definitely overflows Month cell row limit
    await act(async () => {
      for (let i = 0; i < extraEventsToCreate.length; i += 1) {
        const s = new Date(today.getFullYear(), today.getMonth(), today.getDate(), 16 + i, 0);
        const e = new Date(s.getTime() + 45 * 60_000);
        await appApi!.createEvent('primary', 'alex@example.com', {
          title: extraEventsToCreate[i],
          start: s.toISOString(),
          end: e.toISOString(),
          isAllDay: false,
          location: '',
          notes: '',
          repeatRule: null,
          reminder: null,
          withMeet: false,
          showAsFree: false,
        });
      }
    });

    // Switch to Month view
    fireEvent.click(screen.getByRole('button', { name: 'Month' }));
    await waitFor(() => {
      expect(screen.getByRole('grid', { name: 'Month calendar' })).toBeTruthy();
    });

    // Open "+N more" overflow popover on today
    const moreBtn = screen.getByTestId(`month-more-${todayIso}`);
    fireEvent.click(moreBtn);
    expect(screen.getByText('Delta demo')).toBeTruthy();

    // Clicking "Show day" switches back to Day view!
    fireEvent.click(screen.getByRole('button', { name: 'Show day' }));
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Day' }).getAttribute('aria-pressed')).toBe('true');
    });
  });

  it('computes interactive open slots in FreeTimesModal, toggles checkboxes, copies, and inserts into reply', async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    Object.defineProperty(navigator, 'clipboard', {
      value: { writeText },
      configurable: true,
    });

    // Use a morning timestamp so today has open working hours remaining
    const baseMorning = addLocalDays(startOfLocalDay(new Date()), 0);
    baseMorning.setHours(8, 0, 0, 0);

    render(<TestHarness nowOverride={baseMorning} />);

    const menu = await openCalendars();
    fireEvent.click(within(menu).getByRole('button', { name: /free times/i }));
    const modal = screen.getByRole('dialog', { name: 'Share free times' });
    expect(modal).toBeTruthy();

    // Switch to Next week so there are definitely multiple open slots regardless of day-of-week
    fireEvent.click(within(modal).getByRole('radio', { name: 'Next week' }));

    const preview = within(modal).getByTestId('free-times-preview');
    expect(preview.textContent).toMatch(/\w{3} \d{1,2} \w{3}:/);

    // Unchecking the first slot checkbox reduces checked count and updates preview
    const checkboxes = within(modal).getAllByRole('checkbox');
    expect(checkboxes.length).toBeGreaterThan(0);
    fireEvent.click(checkboxes[0]);
    expect(checkboxes[0].getAttribute('aria-checked')).toBe('false');

    // Click Copy -> writes human-readable formatted availability text to clipboard
    fireEvent.click(within(modal).getByRole('button', { name: 'Copy' }));
    await waitFor(() => {
      expect(writeText).toHaveBeenCalledTimes(1);
    });
    expect(writeText.mock.calls[0][0]).toContain(':');

    // Click Insert into reply -> switches to mail and populates compose body
    fireEvent.click(within(modal).getByRole('button', { name: 'Insert into reply' }));
    await waitFor(() => {
      expect(screen.getByTestId('probe-active-place').textContent).toBe('mail');
      expect(screen.getByTestId('probe-compose-body').textContent).toContain(
        'Here are a few times that work on my end:'
      );
    });
  });

  it('validates Second Time Zone, Free Times Sunday-start + dual-TZ header, Quick Add safe duration, and recurring scopes (C-2, C-4, C-5, C-6, C-11, C-13)', () => {
    // C-4: Reject empty, 'off', invalid IANA, and same-as-local timezones
    expect(isSecondTimeZoneActive('off', 'UTC')).toBe(false);
    expect(isSecondTimeZoneActive('', 'UTC')).toBe(false);
    expect(isSecondTimeZoneActive('Not/A_Zone', 'UTC')).toBe(false);
    expect(isSecondTimeZoneActive('UTC', 'UTC')).toBe(false);
    expect(isSecondTimeZoneActive('America/New_York', 'UTC')).toBe(true);

    // C-5: Sunday-start week must include Friday (Mon..Fri = 5 weekdays, never drops Friday!)
    const wed = new Date(2026, 11, 9, 9, 0, 0); // Wed Dec 9 2026
    const days = getFreeTimesDaysAccurate('nextWeek', wed, {
      weekStart: 'sunday',
      includeWeekends: false,
    });
    expect(days.map((d) => d.getDay())).toEqual([1, 2, 3, 4, 5]);

    // C-6: Dual-TZ Free Times header includes both zones
    const result = computeFreeTimesAccurate([], {
      range: 'nextWeek',
      now: wed,
      workStartHour: 9,
      workEndHour: 17,
      workEndMinute: 30,
      minimumMinutes: 30,
      weekStart: 'sunday',
      localTimeZone: 'Australia/Sydney',
      secondTimeZone: 'America/New_York',
      clock: 'twelveHour',
    });
    expect(result.slots.length).toBeGreaterThan(0);
    const formatted = formatFreeTimesSlots(result.slots, {
      clock: 'twelveHour',
      localTimeZone: 'Australia/Sydney',
      secondTimeZone: 'America/New_York',
    });
    expect(formatted).toMatch(/^I'm free \(.+ \/ .+\):/);

    // C-13: Quick Add preserves standalone "5m" in "Buy 5m USB cable" without eating title
    const cable = parseCalendarQuickAddSafe('Buy 5m USB cable', wed);
    expect(cable.title).toBe('Buy 5m USB cable');
    expect(cable.durationMinutes).toBeNull();
    const call = parseCalendarQuickAddSafe('Call Alex for 30m', wed);
    expect(call.durationMinutes).toBe(30);
    const resolvedAllDay = resolveCalendarQuickAddSafe(
      parseCalendarQuickAddSafe('Standup every weekday', wed),
      { now: wed, fallbackDay: wed, defaultStartHour: 9, defaultLengthMinutes: 30, is24Hour: true }
    );
    expect(resolvedAllDay.repeatRule).toBe('weekdays');

    // C-2: Recurring scopes default safely to ['single', 'all'] unless wire explicitly lists 'future'
    const baseRecurring = { isRecurring: true } as CalendarEvent;
    expect(getEventSupportedScopes(baseRecurring)).toEqual(['single', 'all']);
    expect(
      getEventSupportedScopes({
        ...baseRecurring,
        supportedScopes: ['single', 'future', 'all'],
      } as CalendarEvent)
    ).toEqual(['single', 'future', 'all']);

    // C-11: New event default uses nextHalfHour on today and honors lastUsed duration
    setLastUsedEventDuration(45);
    const tenTen = new Date(2026, 11, 9, 10, 10, 0);
    const times = computeDefaultNewEventTimes(tenTen, tenTen, {
      eventLength: 'lastUsed',
      newEventHour: 9,
    });
    expect(times.start.getHours()).toBe(10);
    expect(times.start.getMinutes()).toBe(30);
    expect(Math.round((times.end.getTime() - times.start.getTime()) / 60_000)).toBe(45);
  });

  it('cancels 5-second delete grace timer on Undo without calling bridge deleteEvent (C-3)', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    let capturedBridge: BridgeClient | null = null;
    function UndoProbeHarness(): React.ReactElement {
      const client = React.useMemo(() => new BridgeClient({ preferredMode: 'demo' }), []);
      capturedBridge = client;
      function Inner(): React.ReactElement {
        const app = useApp();
        return (
          <>
            <CalendarScreen />
            <button
              type="button"
              data-testid="probe-undo-toast"
              onClick={() => app.undoNewestToast()}
            >
              Trigger Undo
            </button>
          </>
        );
      }
      return (
        <ThemeProvider initialThemeId="classic" persist={false}>
          <AppProvider client={client}>
            <Inner />
          </AppProvider>
        </ThemeProvider>
      );
    }

    try {
      render(<UndoProbeHarness />);
      await waitFor(() => {
        expect(screen.getByText('Draft Juniper posts')).toBeTruthy();
      });
      const deleteSpy = vi.spyOn(capturedBridge!.calendar, 'deleteEvent');

      // Open Draft Juniper posts and confirm delete
      fireEvent.click(screen.getByText('Draft Juniper posts'));
      const editDialog = screen.getByRole('dialog', { name: 'Change event' });
      fireEvent.click(within(editDialog).getByRole('button', { name: 'Delete' }));
      fireEvent.click(within(editDialog).getByRole('button', { name: 'Delete' }));

      // Optimistically hidden right away while network delete is still deferred
      await waitFor(() => {
        expect(screen.queryByText('Draft Juniper posts')).toBeNull();
      });
      expect(deleteSpy).not.toHaveBeenCalled();

      // Trigger Undo toast before 5s elapse -> cancels timer & restores event
      fireEvent.click(screen.getByTestId('probe-undo-toast'));
      await waitFor(() => {
        expect(screen.getByText('Draft Juniper posts')).toBeTruthy();
      });

      act(() => {
        vi.advanceTimersByTime(6000);
      });
      expect(deleteSpy).not.toHaveBeenCalled();
    } finally {
      vi.useRealTimers();
    }
  });
});
