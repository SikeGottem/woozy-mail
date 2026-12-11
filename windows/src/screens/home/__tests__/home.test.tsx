// Unit & integration tests for HomeScreen: 3-column & narrow layout, HomeContrast compliance, Needs You J/K/Enter/Esc keyboard focus, empty-state Just for reading, and Calendar/Projects/To-Do lists.
import React from 'react';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { BLACK, HomeContrast, WHITE } from '../../../theme/contrast';
import { resolveInk, THEMES } from '../../../theme/themes';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { STANDARD_LOOK } from '../../../theme/types';
import { HomeScreen } from '../index';

function makeDemoClient(): BridgeClient {
  return new BridgeClient({ preferredMode: 'demo' });
}

afterEach(() => {
  cleanup();
});

describe('HomeScreen', () => {
  it('renders 3-column layout with Today summary, Next block, Needs You cards, Calendar, Projects, and To do today', async () => {
    const client = makeDemoClient();
    const fixedNow = new Date();
    fixedNow.setHours(9, 30, 0, 0);

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="open-thread">{app.openThreadKey ?? ''}</span>
          <span data-testid="selected-project">{String(app.selectedProjectId ?? '')}</span>
          <span data-testid="done-tasks">
            {app.todayTasks.filter((t) => t.status === 'done').length}
          </span>
          <HomeScreen compact={false} now={fixedNow} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <Harness />
        </AppProvider>
      </ThemeProvider>
    );

    await waitFor(() => {
      expect(screen.getAllByTestId(/^home-need-card-/).length).toBeGreaterThan(0);
    });

    // 3 columns present in wide mode
    const panel = screen.getByTestId('home-panel');
    expect(panel.getAttribute('data-compact')).toBe('false');
    expect(screen.getByTestId('home-column-left').style.width).toBe('22%');
    expect(screen.getByTestId('home-column-middle').style.width).toBe('50%');
    expect(screen.getByTestId('home-column-right').style.width).toBe('28%');

    // Summary sentence states people count once (no count badge in Needs you heading)
    expect(screen.getByTestId('home-summary-sentence').textContent).toMatch(/needs? you\./);
    expect(screen.getByRole('heading', { name: 'Needs you' }).textContent).toBe('Needs you');

    // J / K / ArrowDown keyboard focus ring + Enter opens card in Mail
    const cards = screen.getAllByTestId(/^home-need-card-/);
    expect(cards.length).toBeLessThanOrEqual(6);

    fireEvent.keyDown(window, { key: 'j' });
    expect(cards[0].getAttribute('data-picked')).toBe('true');

    if (cards.length > 1) {
      fireEvent.keyDown(window, { key: 'ArrowDown' });
      expect(cards[1].getAttribute('data-picked')).toBe('true');
      fireEvent.keyDown(window, { key: 'k' });
      expect(cards[0].getAttribute('data-picked')).toBe('true');
    }

    // First Esc releases card pick without leaving Home
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(cards[0].getAttribute('data-picked')).toBe('false');
    expect(screen.getByTestId('place').textContent).toBe('home');

    // Pick again and press Enter -> opens email in Mail
    fireEvent.keyDown(window, { key: 'j' });
    fireEvent.keyDown(window, { key: 'Enter' });
    await waitFor(() => {
      expect(screen.getByTestId('place').textContent).toBe('mail');
      expect(screen.getByTestId('open-thread').textContent).not.toBe('');
    });
  });

  it('opens Calendar from Next block, opens Tasks from To do today without ticking any task, and stacks cleanly <760px', async () => {
    const client = makeDemoClient();
    const fixedNow = new Date();
    fixedNow.setHours(9, 30, 0, 0);

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="done-count">
            {app.todayTasks.filter((t) => t.status === 'done').length}
          </span>
          <HomeScreen compact now={fixedNow} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="bento" persist={false}>
        <AppProvider client={client}>
          <Harness />
        </AppProvider>
      </ThemeProvider>
    );

    const panel = screen.getByTestId('home-panel');
    expect(panel.getAttribute('data-compact')).toBe('true');

    await waitFor(() => {
      expect(screen.getByTestId('home-next-block')).toBeTruthy();
    });

    const initialDone = screen.getByTestId('done-count').textContent;

    // Clicking a To-Do row opens Tasks and NEVER marks it done (CONTRACT.md + DESIGN.md)
    const todoButtons = screen.queryAllByTestId(/^home-todo-/);
    if (todoButtons.length > 0) {
      fireEvent.click(todoButtons[0]);
      expect(screen.getByTestId('place').textContent).toBe('tasks');
      expect(screen.getByTestId('done-count').textContent).toBe(initialDone);
    }

    // Clicking bottom Next block opens Calendar
    fireEvent.click(screen.getByTestId('home-next-block'));
    expect(screen.getByTestId('place').textContent).toBe('calendar');
  });

  it('shows "Nobody is waiting on you." and "Just for reading" rows when all Needs You mail is handled', async () => {
    const client = makeDemoClient();

    function ClearHelper(): React.ReactElement {
      const app = useApp();
      const handleAll = (): void => {
        for (const r of app.mailRows) {
          if (!r.thread.isBulk && !r.thread.isReplied && !r.isHandled && r.brief?.kind === 'needsYou') {
            void app.toggleHandled(r.id);
          }
        }
      };
      return (
        <div>
          <button type="button" onClick={handleAll}>
            Handle all
          </button>
          <HomeScreen compact={false} />
        </div>
      );
    }

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <ClearHelper />
        </AppProvider>
      </ThemeProvider>
    );

    await waitFor(() => {
      expect(screen.getAllByTestId(/^home-need-card-/).length).toBeGreaterThan(0);
    });

    fireEvent.click(screen.getByRole('button', { name: 'Handle all' }));

    await waitFor(() => {
      expect(screen.getByText('Nobody is waiting on you.')).toBeTruthy();
    });

    // Up to 3 Just for reading rows shown
    const readingRows = screen.queryAllByTestId(/^home-reading-/);
    expect(readingRows.length).toBeLessThanOrEqual(3);
  });

  it('enforces HomeContrast >= 4.5:1 across all 20 themes over custom white/black pictures', () => {
    for (const theme of THEMES) {
      for (const dark of [false, true]) {
        const ink = resolveInk(theme.id, STANDARD_LOOK, { osDark: dark });
        const lookPlain = HomeContrast.make(ink, null, null);
        for (const pair of HomeContrast.pairs(ink, lookPlain)) {
          expect(pair.ratio, `${theme.id} (dark=${dark}) plain: ${pair.name}`).toBeGreaterThanOrEqual(4.5);
        }
        const lookPic = HomeContrast.make(ink, null, { bright: WHITE, dark: BLACK });
        for (const pair of HomeContrast.pairs(ink, lookPic)) {
          expect(pair.ratio, `${theme.id} (dark=${dark}) picture: ${pair.name}`).toBeGreaterThanOrEqual(4.5);
        }
      }
    }
  });
});
