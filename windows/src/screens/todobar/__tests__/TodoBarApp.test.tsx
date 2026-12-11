// Unit and integration tests for TodoBarApp: Compact Pill state, Alt+Space & click expand, Smart Capture live date/repeat chips, Today & Later lanes, 1-click tick with Undo, 1-level subtask drag-drop nesting, and Daily Sticky Journal with date navigation & auto-save.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { TodoBarApp } from '../index';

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

    // Attempt 2nd-level nesting: drag task C onto subtask B -> blocked by 1-level rule
    const dt2 = makeDataTransfer();
    const nestedRowB = screen.getByTestId(idB);
    fireEvent.dragStart(screen.getByTestId(idC), { dataTransfer: dt2 });
    fireEvent.dragOver(nestedRowB, { dataTransfer: dt2 });
    fireEvent.drop(nestedRowB, { dataTransfer: dt2 });

    expect(screen.getByTestId(idC).getAttribute('data-subtask')).toBe('false');

    // Un-nest task B via hover Un-nest button
    fireEvent.mouseEnter(nestedRowB);
    fireEvent.click(within(nestedRowB).getByRole('button', { name: 'Un-nest' }));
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
});
