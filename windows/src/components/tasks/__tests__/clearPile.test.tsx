// Tests for "Clear the pile": one task at a time, each choice's own write and Undo, a drop Woozy Todo holds for a yes, a refusal that comes back, and that nothing moves without a click.
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient, createBridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme';
import { formatIsoDate } from '../../../utils/dateParser';
import { ClearPile } from '../ClearPile';
import { pileMovedWords, untouchedWords } from '../pile';

function demoClient(): BridgeClient {
  return createBridgeClient({ preferredMode: 'demo' });
}

/** The app's notes, as plain text and buttons. */
function Notes(): React.ReactElement {
  const { visibleToasts, triggerToastAction } = useApp();
  return (
    <>
      {visibleToasts.map((note) => (
        <div key={note.id}>
          <p>{note.text}</p>
          {note.action && <button onClick={() => triggerToastAction(note.id)}>{note.action}</button>}
        </div>
      ))}
    </>
  );
}

async function show(client: BridgeClient): Promise<HTMLElement> {
  render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <ClearPile margin={32} />
        <Notes />
      </AppProvider>
    </ThemeProvider>
  );
  return screen.findByTestId('pile-line');
}

function press(name: string): void {
  fireEvent.click(within(screen.getByTestId('pile-pass')).getByRole('button', { name }));
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('Clear the pile', () => {
  it('goes through the pile one at a time, longest untouched first, and writes only on a click', async () => {
    const client = demoClient();
    const update = vi.spyOn(client.tasks, 'update');
    const drop = vi.spyOn(client.tasks, 'softArchive');
    const line = await show(client);
    expect(line.textContent).toContain('3 in the pile');
    fireEvent.click(line);
    expect(screen.getByTestId('pile-pass').textContent).toContain('Idle 2 weeks');
    expect(screen.getByText('Write the brand guide')).toBeTruthy();
    expect(update).not.toHaveBeenCalled();
    expect(drop).not.toHaveBeenCalled();

    press('Today');
    expect(update).toHaveBeenCalledWith({ taskId: 34, dueDate: formatIsoDate(new Date()) });
    expect(screen.getByText('Measure what it should lift')).toBeTruthy();

    press('Ideas');
    expect(update).toHaveBeenLastCalledWith({ taskId: 9, isIdea: true });
    expect(screen.getByText('Write the inverse kinematics')).toBeTruthy();

    press('Drop');
    expect(drop).toHaveBeenCalledWith(5);
    await screen.findByText('Dropped: Write the inverse kinematics');
    await waitFor(() => expect(screen.queryByTestId('pile-pass')).toBeNull());
    await waitFor(() => expect(screen.queryByTestId('pile-line')).toBeNull());
  });

  it('moves to a picked day only once Move is pressed, and Undo puts the task back in the pass', async () => {
    const client = demoClient();
    const update = vi.spyOn(client.tasks, 'update');
    fireEvent.click(await show(client));
    press('Pick a day');
    fireEvent.change(screen.getByLabelText('Day'), { target: { value: '2099-12-24' } });
    expect(update).not.toHaveBeenCalled();
    press('Move');
    expect(update).toHaveBeenCalledWith({ taskId: 34, dueDate: '2099-12-24' });
    fireEvent.click(await screen.findByRole('button', { name: /Undo/ }));
    await waitFor(() =>
      expect(within(screen.getByTestId('pile-pass')).getByText('Write the brand guide')).toBeTruthy()
    );
  });

  it('says a drop is waiting for a yes in Woozy Todo and does not ask about it again', async () => {
    const client = demoClient();
    vi.spyOn(client.tasks, 'softArchive').mockResolvedValue({
      deleted: false,
      archived: false,
      mode: 'waitsForYes',
      taskId: 34,
      changeId: null,
    });
    fireEvent.click(await show(client));
    press('Drop');
    await screen.findByText('Not dropped yet. Confirm it in Woozy Todo: Write the brand guide');
    expect(screen.queryByRole('button', { name: /Undo/ })).toBeNull();
    press('Close clear the pile');
    expect((await screen.findByTestId('pile-line')).textContent).toContain('2 in the pile');
  });

  it('brings a task back when the list refuses, and leaves a skipped one where it is', async () => {
    const client = demoClient();
    vi.spyOn(client.tasks, 'softArchive').mockRejectedValue(new Error('Task 34 is not open.'));
    fireEvent.click(await show(client));
    press('Drop');
    await screen.findByText("Couldn't drop it. Task 34 is not open.");
    expect(within(screen.getByTestId('pile-pass')).getByText('Write the brand guide')).toBeTruthy();
    press('Skip for now');
    press('Skip for now');
    press('Skip for now');
    expect((await screen.findByTestId('pile-line')).textContent).toContain('3 in the pile');
  });

  it('keeps its words honest', () => {
    expect(untouchedWords(1)).toBe('Idle 1 day');
    expect(untouchedWords(13)).toBe('Idle 13 days');
    expect(untouchedWords(23)).toBe('Idle 3 weeks');
    expect(untouchedWords(null)).toBe('No date');
    expect(pileMovedWords('2026-12-24', 'Print', new Date(2026, 11, 20))).toMatch(/^Thu 24 Dec: Print$/);
  });
});
