// Unit and integration tests for TodoBarApp: Compact Pill state, Alt+Space & click expand, Smart Capture live date/repeat chips, Today & Later lanes, 1-click tick with Undo, 1-level subtask drag-drop nesting, and Daily Sticky Journal with date navigation & auto-save.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import {
  appendingStickyLine,
  looksLikeTask,
  parseSmartCaptureExtended,
  removingStickyLine,
  resolvePillContent,
  routeKey,
  routeStickyKey,
  titlesAreNearDuplicates,
  TodoBarApp,
} from '../index';
import {
  applyBoundsWithDpiVerification,
  CursorSidestepController,
  resolveTargetDisplay,
  snapPositionToNearestAnchor,
} from '../../../../electron/todoBarWindow';

function makeDataTransfer() {
  const store: Record<string, string> = {};
  return {
    effectAllowed: 'none',
    dropEffect: 'none',
    setData: (type: string, val: string) => {
      store[type] = val;
    },
    getData: (type: string) => store[type] ?? '',
  };
}

function renderTodoBar(initialExpanded = false) {
  const client = new BridgeClient({ preferredMode: 'demo' });
  const utils = render(<TodoBarApp client={client} initialExpanded={initialExpanded} />);
  return { ...utils, client };
}

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  vi.restoreAllMocks();
});

describe('TodoBarApp', () => {
  it('renders Compact Pill with active count, headline, cursor step-aside toggle, and expands via click or Alt+Space', async () => {
    renderTodoBar(false);

    const pill = await screen.findByTestId('todobar-pill');
    const countEl = screen.getByTestId('todobar-pill-count');
    const titleEl = screen.getByTestId('todobar-pill-title');

    await waitFor(() => {
      expect(Number(countEl.textContent)).toBeGreaterThan(0);
    });
    expect((titleEl.textContent ?? '').length).toBeGreaterThan(0);

    // Clicking step-aside toggle updates aria-pressed without expanding the pill
    const stepAsideBtn = screen.getByTestId('todobar-step-aside-toggle');
    expect(stepAsideBtn.getAttribute('aria-pressed')).toBe('true');
    fireEvent.click(stepAsideBtn);
    expect(stepAsideBtn.getAttribute('aria-pressed')).toBe('false');
    expect(screen.queryByTestId('todobar-panel')).toBeNull();

    // Clicking pill expands panel
    fireEvent.click(pill);
    expect(await screen.findByTestId('todobar-panel')).toBeTruthy();

    // Esc collapses back to compact pill when unpinned
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(await screen.findByTestId('todobar-pill')).toBeTruthy();

    // Alt+Space expands panel again
    fireEvent.keyDown(window, { key: ' ', code: 'Space', altKey: true });
    expect(await screen.findByTestId('todobar-panel')).toBeTruthy();

    // Pinning prevents Esc from collapsing
    const pinBtn = screen.getByTestId('todobar-pin-toggle');
    fireEvent.click(pinBtn);
    expect(pinBtn.getAttribute('aria-pressed')).toBe('true');
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.getByTestId('todobar-panel')).toBeTruthy();

    // Open Woozy Mail button is available
    expect(screen.getByRole('button', { name: /Open Woozy Mail/i })).toBeTruthy();
  });

  it('shows live parsed date/time/repeat chips in Smart Capture before pressing Enter and adds explicitly', async () => {
    renderTodoBar(true);

    const input = (await screen.findByTestId('todobar-capture-input')) as HTMLInputElement;

    // 1. "essay fri 5pm" -> live parsed date+time chip before pressing Enter
    fireEvent.change(input, { target: { value: 'essay fri 5pm' } });
    const dateChip = screen.getByTestId('capture-chip-date');
    expect(dateChip.textContent).toMatch(/5\s*pm|17:00/i);

    // Toggle "Keep as typed" and back
    fireEvent.click(screen.getByRole('button', { name: 'Keep as typed' }));
    expect(screen.getByText(/No date\. Saving as typed\./i)).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Use parsed date' }));
    expect(screen.getByTestId('capture-chip-date')).toBeTruthy();

    // 2. "gym every mon" -> live repeat chip before pressing Enter
    fireEvent.change(input, { target: { value: 'gym every mon' } });
    expect(screen.getByTestId('capture-chip-repeat')).toBeTruthy();

    // Explicit Enter adds the task to the list and clears input
    fireEvent.keyDown(input, { key: 'Enter' });
    await waitFor(() => {
      expect(input.value).toBe('');
      expect(screen.getByText('gym')).toBeTruthy();
    });

    // Duplicate check prevents accidental duplicate add
    fireEvent.change(input, { target: { value: 'gym' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(await screen.findByText(/Already on your list/i)).toBeTruthy();
  });

  it('supports 1-click tick with inline Undo banner and restores on Undo', async () => {
    renderTodoBar(true);

    // Wait for open demo tasks to render (task 4 is open in_progress on Today)
    const firstRow = await screen.findByTestId('todobar-task-4');
    const tickBtn = within(firstRow).getByRole('button', { name: /^Complete /i });
    fireEvent.click(tickBtn);

    // Inline Undo banner appears immediately
    const banner = await screen.findByTestId('todobar-undo-banner');
    expect(within(banner).getByRole('button', { name: 'Undo' })).toBeTruthy();

    // Clicking Undo restores the task and dismisses banner
    fireEvent.click(within(banner).getByRole('button', { name: 'Undo' }));
    await waitFor(() => {
      expect(screen.queryByTestId('todobar-undo-banner')).toBeNull();
      expect(screen.getByTestId('todobar-task-4')).toBeTruthy();
    });
  });

  it('enforces 1-level subtask drag-and-drop nesting and un-nesting', async () => {
    renderTodoBar(true);

    // Pick 3 open tasks rendered in the panel
    await waitFor(() => {
      expect(screen.getAllByTestId(/^todobar-task-\d+$/).length).toBeGreaterThanOrEqual(3);
    });
    const rows = screen.getAllByTestId(/^todobar-task-\d+$/);
    const idA = rows[0].getAttribute('data-testid')!;
    const idB = rows[1].getAttribute('data-testid')!;
    const idC = rows[2].getAttribute('data-testid')!;

    expect(screen.getByTestId(idB).getAttribute('data-subtask')).toBe('false');

    // Drag task B onto task A -> task B nests under task A
    const dt1 = makeDataTransfer();
    fireEvent.dragStart(screen.getByTestId(idB), { dataTransfer: dt1 });
    fireEvent.dragOver(screen.getByTestId(idA), { dataTransfer: dt1 });
    fireEvent.drop(screen.getByTestId(idA), { dataTransfer: dt1 });

    await waitFor(() => {
      expect(screen.getByTestId(idB).getAttribute('data-subtask')).toBe('true');
    });

    // T-2 (Subtasks.swift:43): dropping task C onto subtask B redirects C to B's parent A (still 1 level deep!)
    const dt2 = makeDataTransfer();
    const nestedRowB = screen.getByTestId(idB);
    fireEvent.dragStart(screen.getByTestId(idC), { dataTransfer: dt2 });
    fireEvent.dragOver(nestedRowB, { dataTransfer: dt2 });
    fireEvent.drop(nestedRowB, { dataTransfer: dt2 });

    await waitFor(() => {
      expect(screen.getByTestId(idC).getAttribute('data-subtask')).toBe('true');
    });

    // Parent A now shows subtask count badge (0/2) and cannot itself be nested under another task
    const numIdA = idA.replace('todobar-task-', '');
    expect(screen.getByTestId(`todobar-subtask-badge-${numIdA}`).textContent).toContain('0/2');

    // Un-nest task B via hover Un-nest button
    fireEvent.mouseEnter(screen.getByTestId(idB));
    fireEvent.click(within(screen.getByTestId(idB)).getByRole('button', { name: 'Un-nest' }));
    await waitFor(() => {
      expect(screen.getByTestId(idB).getAttribute('data-subtask')).toBe('false');
    });
  });

  it('renders Daily Sticky Journal tab with date navigation, read-only past days, and auto-save', async () => {
    renderTodoBar(true);

    await screen.findByTestId('todobar-panel');
    fireEvent.click(screen.getByRole('tab', { name: 'Journal' }));

    const dateLabel = await screen.findByTestId('sticky-date-label');
    expect(dateLabel.textContent).toMatch(/^Today/);

    const textarea = screen.getByRole('textbox', {
      name: /Daily sticky journal/i,
    }) as HTMLTextAreaElement;
    expect(textarea.readOnly).toBe(false);

    // Edit today's note and blur -> triggers immediate save
    fireEvent.change(textarea, { target: { value: 'Ship Windows To-Do Bar\nCall dentist' } });
    fireEvent.blur(textarea);
    await waitFor(() => {
      expect(screen.getByTestId('sticky-save-state').textContent).toBe('Saved');
    });

    // Navigate to Yesterday -> read-only past day + Today jump button appears
    fireEvent.click(screen.getByRole('button', { name: 'Previous day' }));
    await waitFor(() => {
      expect(screen.getByTestId('sticky-date-label').textContent).toMatch(/^Yesterday/);
    });
    expect(textarea.readOnly).toBe(true);
    expect(screen.getByTestId('sticky-save-state').textContent).toBe('Read-only');

    // Click Today button to return to editable today note with persisted content
    fireEvent.click(screen.getByRole('button', { name: 'Today' }));
    await waitFor(() => {
      expect(screen.getByTestId('sticky-date-label').textContent).toMatch(/^Today/);
      expect(textarea.readOnly).toBe(false);
      expect(textarea.value).toContain('Ship Windows To-Do Bar');
    });
  });

  it('focuses main window directly via todoBar.focusMainWindow and collapses on Ctrl+W (HIGH-03, UX-026)', async () => {
    const focusMainWindow = vi.fn().mockResolvedValue(undefined);
    const prevWoozy = window.woozy;
    (window as unknown as { woozy?: unknown }).woozy = {
      todoBar: {
        getState: vi.fn().mockResolvedValue({
          visible: true,
          expanded: true,
          anchor: 'top-center',
          shortcut: 'Alt+Space',
          shortcutRegistered: true,
          shortcutConflict: false,
          bounds: { x: 0, y: 0, width: 440, height: 600 },
        }),
        expand: vi.fn().mockResolvedValue({}),
        collapse: vi.fn().mockResolvedValue({}),
        focusMainWindow,
      },
    };
    try {
      renderTodoBar(true);
      const openBtn = await screen.findByRole('button', { name: /Open Woozy Mail/i });
      fireEvent.click(openBtn);
      expect(focusMainWindow).toHaveBeenCalledTimes(1);

      // Ctrl+W collapses back to pill
      fireEvent.keyDown(window, { key: 'w', ctrlKey: true });
      expect(await screen.findByTestId('todobar-pill')).toBeTruthy();
    } finally {
      (window as unknown as { woozy?: unknown }).woozy = prevWoozy;
    }
  });

  it('CONTRACT.md T-1: moving a task between Today and Later NEVER mutates dueDate', async () => {
    const { client } = renderTodoBar(true);
    const rpcSpy = vi.spyOn(client, 'rpc');
    const row = await screen.findByTestId('todobar-task-4');

    fireEvent.mouseEnter(row);
    fireEvent.click(within(row).getByRole('button', { name: 'Later' }));

    await waitFor(() => {
      expect(rpcSpy).toHaveBeenCalled();
    });

    for (const [, params] of rpcSpy.mock.calls) {
      if (params && typeof params === 'object') {
        expect('dueDate' in (params as Record<string, unknown>)).toBe(false);
      }
    }
  });

  it('verifies KeyRouting, StickyHelpers, SmartCapture (#project, !priority, Levenshtein), and 8-tier Pill Content engine (T-5, T-6, T-8, T-9)', () => {
    // T-5: KeyRouting ArrowDown -> focusRow, ArrowUp at index 0 -> focusCapture, Ctrl+Z with empty capture -> undo
    const baseState = {
      expanded: true,
      pinned: false,
      activeTab: 'tasks' as const,
      captureFocused: true,
      captureText: '',
      inOtherInput: false,
      focusedTaskId: null as number | null,
      focusedTaskLane: null as 'today' | 'later' | null,
      visibleTaskIds: [10, 20],
      hasUndo: true,
      configuredShortcut: 'Alt+Space',
    };
    expect(routeKey({ key: 'ArrowDown' }, baseState)).toEqual({ kind: 'focusRow', taskId: 10 });
    expect(
      routeKey({ key: 'ArrowUp' }, { ...baseState, captureFocused: false, focusedTaskId: 10 })
    ).toEqual({ kind: 'focusCapture' });
    expect(
      routeKey({ key: 'Enter' }, { ...baseState, captureFocused: false, focusedTaskId: 10, focusedTaskLane: 'today' })
    ).toEqual({ kind: 'completeFocusedRow', taskId: 10 });
    expect(
      routeKey({ key: 'Enter' }, { ...baseState, captureFocused: false, focusedTaskId: 20, focusedTaskLane: 'later' })
    ).toEqual({ kind: 'moveFocusedRowToToday', taskId: 20 });
    expect(routeKey({ key: 'z', ctrlKey: true }, baseState)).toEqual({ kind: 'undo' });
    // Disabled shortcut ignores Alt+Space
    expect(
      routeKey({ key: ' ', code: 'Space', altKey: true }, { ...baseState, configuredShortcut: '' })
    ).toEqual({ kind: 'none' });
    expect(routeStickyKey({ key: 'Escape' }, { isToday: true, canPromote: true })).toEqual({
      kind: 'returnToCapture',
    });

    // T-6: StickyHelpers verbatim append (no "- ") & looksLikeTask + removingStickyLine
    expect(appendingStickyLine('First line', 'Buy milk')).toBe('First line\nBuy milk');
    expect(looksLikeTask('# Meeting Notes')).toBe(false);
    expect(looksLikeTask('[x] Already done')).toBe(false);
    expect(looksLikeTask('Call Alex about invoice')).toBe(true);
    expect(
      removingStickyLine('Line one\nCall Alex\nLine three', { lineIndex: 1 })
    ).toBe('Line one\nLine three');

    // T-9: SmartCapture #project, !priority & Levenshtein near-duplicate
    const parsed = parseSmartCaptureExtended(
      'Ship demo !high #robot',
      [
        {
          id: 7,
          name: 'Robot arm',
          icon: null,
          color: '#0070E0',
          status: 'active',
          openCount: 3,
          doneCount: 1,
          nowTitle: null,
          canStartCount: 1,
        },
      ],
      new Date(2026, 11, 9, 10, 0, 0),
      false
    );
    expect(parsed.projectId).toBe(7);
    expect(parsed.priority).toBe('high');
    expect(titlesAreNearDuplicates('Submit lab report', 'Submit lab repor')).toBe(true);
    expect(titlesAreNearDuplicates('Buy apples', 'Deploy server')).toBe(false);

    // T-8: 8-tier Pill Content Engine priority order
    const now = new Date(2026, 11, 9, 10, 0, 0);
    const liveEv = {
      id: 'ev1',
      eventId: 'ev1',
      calendarId: 'primary',
      accountEmail: 'a@b.com',
      title: 'Design sync',
      start: new Date(2026, 11, 9, 9, 45, 0).toISOString(),
      end: new Date(2026, 11, 9, 10, 30, 0).toISOString(),
      isAllDay: false,
      location: null,
      notes: null,
      webUrl: null,
      isRecurring: false,
      originalStart: null,
      isFree: false,
      guestCount: 2,
      myResponse: 'accepted' as const,
      meetingUrl: null,
      alertMinutes: 10,
      iCalUid: null,
      recurringEventId: null,
      canChange: true,
    };
    const pillLive = resolvePillContent({
      now,
      todayTasks: [],
      doneTodayCount: 0,
      calendarEvents: [liveEv],
    });
    expect(pillLive.tier).toBe('liveEvent');
    expect(pillLive.needsAttention).toBe(true);
    expect(pillLive.headline).toContain('Design sync');

    const pillQuiet = resolvePillContent({
      now: new Date(2026, 11, 9, 22, 30, 0),
      todayTasks: [],
      doneTodayCount: 0,
      calendarEvents: [],
    });
    expect(pillQuiet.tier).toBe('lateNight');
  });

  it('verifies multi-monitor display targeting, DPI bounds verification, snap anchor, and CursorSidestepController (W-1, W-3)', () => {
    const primary = { id: 1, workArea: { x: 0, y: 0, width: 1920, height: 1040 } };
    const secondary = { id: 2, workArea: { x: 1920, y: 0, width: 2560, height: 1400 } };

    // W-1: Persisted displayId selects secondary monitor, falls back to primary if disconnected
    expect(resolveTargetDisplay([primary, secondary], primary, 2).id).toBe(2);
    expect(resolveTargetDisplay([primary], primary, 2).id).toBe(1);

    // W-1: Snap dropped window position to nearest corner/top-center anchor
    expect(
      snapPositionToNearestAnchor({ x: 1580, y: 18, width: 320, height: 48 }, primary.workArea)
    ).toBe('top-right');
    expect(
      snapPositionToNearestAnchor({ x: 24, y: 970, width: 320, height: 48 }, primary.workArea)
    ).toBe('bottom-left');

    // W-1: Mixed-DPI bounds drift triggers second setBounds correction
    let current = { x: 0, y: 0, width: 320, height: 48 };
    let callCount = 0;
    const mockWin = {
      setResizable: vi.fn(),
      setBounds: vi.fn((r: { x: number; y: number; width: number; height: number }) => {
        callCount += 1;
        // First call simulates Windows mixed-DPI scaling drift; second settles accurately
        current = callCount === 1 ? { ...r, width: Math.round(r.width * 1.25) } : { ...r };
      }),
      getBounds: vi.fn(() => current),
    };
    const finalRect = applyBoundsWithDpiVerification(mockWin, {
      x: 2000,
      y: 12,
      width: 320,
      height: 48,
    });
    expect(mockWin.setBounds).toHaveBeenCalledTimes(2);
    expect(finalRect.width).toBe(320);

    // W-3: CursorSidestepController dodges fast passing cursor and returns home once clear
    const ctrl = new CursorSidestepController();
    const homeRect = { x: 800, y: 12, width: 320, height: 48 };
    ctrl.step({
      cursor: { x: 750, y: 80 },
      homeRect,
      workArea: primary.workArea,
      anchor: 'top-center',
      nowMs: 1000,
      enabled: true,
    });
    const dodge = ctrl.step({
      cursor: { x: 860, y: 20 },
      homeRect,
      workArea: primary.workArea,
      anchor: 'top-center',
      nowMs: 1050,
      enabled: true,
    });
    expect(dodge?.sidestepped).toBe(true);
    expect(dodge?.target.x).not.toBe(homeRect.x);

    // Pausing via needsAttention immediately returns home
    const returned = ctrl.step({
      cursor: { x: 860, y: 20 },
      homeRect,
      workArea: primary.workArea,
      anchor: 'top-center',
      nowMs: 1100,
      enabled: true,
      needsAttention: true,
    });
    expect(returned?.sidestepped).toBe(false);
    expect(returned?.target).toEqual({ x: homeRect.x, y: homeRect.y });
  });
});
