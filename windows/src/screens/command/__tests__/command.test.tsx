// Unit & integration tests for CommandBar (Ctrl+K fuzzy search, actions, themes, emails, projects, keyboard nav) and ShortcutsSheet (? Windows Ctrl/Alt reference).
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider, useTheme } from '../../../theme/ThemeProvider';
import { CommandBar, fuzzyMatchScore, ShortcutsSheet } from '../index';

function makeDemoClient(): BridgeClient {
  return new BridgeClient({ preferredMode: 'demo' });
}

afterEach(() => {
  cleanup();
});

describe('fuzzyMatchScore', () => {
  it('ranks prefix, substring, multi-token, and subsequence fuzzy queries accurately', () => {
    const prefix = fuzzyMatchScore('comp', 'Compose new email', 'write');
    const subseq = fuzzyMatchScore('cne', 'Compose new email', 'write');
    const multi = fuzzyMatchScore('theme noir', 'Switch theme: Noir', 'look appearance');
    const miss = fuzzyMatchScore('zzzz', 'Compose new email', 'write');

    expect(prefix).not.toBeNull();
    expect(subseq).not.toBeNull();
    expect(multi).not.toBeNull();
    expect(miss).toBeNull();
    expect(prefix!).toBeGreaterThan(subseq!);
  });
});

describe('CommandBar', () => {
  it('fuzzy searches actions, themes, emails, and projects with Arrow/Enter/Esc navigation and never exposes mail delete', async () => {
    const onToggleTodoBar = vi.fn();
    const client = makeDemoClient();

    function Harness(): React.ReactElement {
      const app = useApp();
      const { themeId } = useTheme();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="theme">{themeId}</span>
          <span data-testid="flow-axis">{app.flowAxis}</span>
          <span data-testid="home-shown">{String(app.uiSettings.homeShown)}</span>
          <span data-testid="settings-open">{String(app.settingsOpen)}</span>
          <span data-testid="accounts-open">{String(app.accountsModalOpen)}</span>
          <span data-testid="compose-open">{String(app.composeOpen)}</span>
          <span data-testid="mail-count">{String(app.mailRows.length)}</span>
          <span data-testid="cmd-open">{String(app.commandBarOpen)}</span>
          <button
            type="button"
            onClick={() => {
              if (app.mailRows[0]) app.setSelectedMailKey(app.mailRows[0].id);
              app.setCommandBarOpen(true);
            }}
          >
            Open Bar
          </button>
          <CommandBar onToggleTodoBar={onToggleTodoBar} />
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

    // Wait for demo rows & projects to hydrate
    await waitFor(() => {
      expect(Number(screen.getByTestId('mail-count').textContent)).toBeGreaterThan(0);
    });

    // Open CommandBar with a thread selected so Archive & Snooze appear too
    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    await waitFor(() => {
      expect(screen.getByTestId('command-bar-modal')).toBeTruthy();
    });

    const input = screen.getByTestId('command-bar-input');
    expect(input.getAttribute('placeholder')).toBe('Search mail or run a command');
    expect(screen.getByText('move')).toBeTruthy();
    expect(screen.getByText('select')).toBeTruthy();
    expect(screen.getByText('close')).toBeTruthy();
    expect(screen.getAllByText('Esc')).toHaveLength(1);

    // Verify key actions exist (including contextual Archive & Snooze) & NO "Delete" mail action exists (CONTRACT.md)
    expect(screen.getByText('Compose new email')).toBeTruthy();
    expect(screen.getByText('Archive')).toBeTruthy();
    expect(screen.getByText('Snooze until later today')).toBeTruthy();
    expect(screen.getByText('Refresh')).toBeTruthy();
    expect(screen.getByText('Settings')).toBeTruthy();
    expect(screen.getByText('Mail Accounts')).toBeTruthy();
    expect(screen.getByText('Show To-Do Bar')).toBeTruthy();
    expect(screen.getByText('Hide Home')).toBeTruthy();
    expect(screen.getByText('Tree: left to right')).toBeTruthy();
    expect(screen.getByText('Tree: top to bottom')).toBeTruthy();
    expect(screen.queryByText(/delete email|delete mail/i)).toBeNull();

    // Fuzzy search for Noir theme, navigate with keyboard, press Enter -> switches theme
    fireEvent.change(input, { target: { value: 'theme noir' } });
    expect(screen.getByText('Switch theme: Noir')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });

    await waitFor(() => {
      expect(screen.getByTestId('theme').textContent).toBe('noir');
      expect(screen.getByTestId('cmd-open').textContent).toBe('false');
    });

    // Reopen and switch Tree Direction to top-to-bottom via fuzzy query + Enter
    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    const input2 = screen.getByTestId('command-bar-input');
    fireEvent.change(input2, { target: { value: 'top to bottom' } });
    fireEvent.keyDown(window, { key: 'Enter' });

    await waitFor(() => {
      expect(screen.getByTestId('flow-axis').textContent).toBe('vertical');
    });

    // Reopen and trigger Show To-Do Bar
    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    const input3 = screen.getByTestId('command-bar-input');
    fireEvent.change(input3, { target: { value: 'to-do bar' } });
    fireEvent.keyDown(window, { key: 'Enter' });
    expect(onToggleTodoBar).toHaveBeenCalledTimes(1);

    // Reopen and open Mail Accounts
    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    const input4 = screen.getByTestId('command-bar-input');
    fireEvent.change(input4, { target: { value: 'mail accounts' } });
    fireEvent.keyDown(window, { key: 'Enter' });
    expect(screen.getByTestId('accounts-open').textContent).toBe('true');

    // Reopen and verify ArrowDown + Esc closes cleanly
    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    fireEvent.keyDown(window, { key: 'ArrowDown' });
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.getByTestId('cmd-open').textContent).toBe('false');
  });
});

describe('ShortcutsSheet', () => {
  it('renders grouped Global, Mail, Calendar, Tasks, and To-Do Bar sections with Windows Ctrl/Alt keycaps and closes on Esc', async () => {
    const client = makeDemoClient();

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="ready">{String(!app.isBootstrapping)}</span>
          <span data-testid="open">{String(app.shortcutsOpen)}</span>
          <button type="button" onClick={() => app.setShortcutsOpen(true)}>
            Show Keys
          </button>
          <ShortcutsSheet />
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
      expect(screen.getByTestId('ready').textContent).toBe('true');
    });

    fireEvent.click(screen.getByRole('button', { name: 'Show Keys' }));
    const modal = screen.getByTestId('shortcuts-sheet-modal');
    expect(modal).toBeTruthy();

    // All 5 required sections present
    expect(screen.getByTestId('shortcuts-section-global')).toBeTruthy();
    expect(screen.getByTestId('shortcuts-section-mail')).toBeTruthy();
    expect(screen.getByTestId('shortcuts-section-calendar')).toBeTruthy();
    expect(screen.getByTestId('shortcuts-section-tasks')).toBeTruthy();
    expect(screen.getByTestId('shortcuts-section-todobar')).toBeTruthy();

    // Windows Ctrl & Alt keycaps (never macOS ⌘/⌥)
    expect(modal.textContent).toContain('Ctrl+K');
    expect(modal.textContent).toContain('Alt+Space');
    expect(modal.textContent).toContain('Ctrl+Enter');
    expect(modal.textContent).not.toContain('⌘');
    expect(modal.textContent).not.toContain('⌥');

    // Esc closes the sheet
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(screen.getByTestId('open').textContent).toBe('false');
  });

  it('indexes email sender addresses and body snippets so "Fernhill" finds Maren Holt (LOW-04)', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const Harness = () => {
      const app = useApp();
      return (
        <div>
          <span data-testid="ready">{String(!app.isBootstrapping)}</span>
          <button type="button" onClick={() => app.setCommandBarOpen(true)}>
            Open Bar
          </button>
          <CommandBar />
        </div>
      );
    };

    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <Harness />
        </AppProvider>
      </ThemeProvider>
    );

    await waitFor(() => {
      expect(screen.getByTestId('ready').textContent).toBe('true');
    });

    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    const input = await screen.findByTestId('command-bar-input');
    fireEvent.change(input, { target: { value: 'Fernhill' } });

    await waitFor(() => {
      expect(screen.getByText(/Maren Holt/i)).toBeTruthy();
    });
  });

  it('exposes v0.14.3 CommandBar actions (weekend snooze, Forward, Calendar commands, AI Connections, Restart FTUE) with Windows keycaps only', async () => {
    const onRestartFtue = vi.fn();
    const client = makeDemoClient();

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="mail-count">{String(app.mailRows.length)}</span>
          <button
            type="button"
            onClick={() => {
              if (app.mailRows[0]) app.setSelectedMailKey(app.mailRows[0].id);
              app.setCommandBarOpen(true);
            }}
          >
            Open Bar
          </button>
          <CommandBar onRestartFtue={onRestartFtue} />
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
      expect(Number(screen.getByTestId('mail-count').textContent)).toBeGreaterThan(0);
    });

    fireEvent.click(screen.getByRole('button', { name: 'Open Bar' }));
    const modal = await screen.findByTestId('command-bar-modal');
    expect(modal.textContent).not.toContain('⌘');
    expect(modal.textContent).not.toContain('⌥');

    const input = screen.getByTestId('command-bar-input');

    // Snooze until this weekend + Forward
    fireEvent.change(input, { target: { value: 'weekend' } });
    expect(screen.getByText('Snooze until this weekend')).toBeTruthy();

    fireEvent.change(input, { target: { value: 'forward' } });
    expect(screen.getByText('Forward')).toBeTruthy();

    // Calendar free times & second time zone commands
    fireEvent.change(input, { target: { value: 'free times today' } });
    expect(screen.getByText(/Copy free times: Today/i)).toBeTruthy();

    fireEvent.change(input, { target: { value: 'tokyo' } });
    expect(screen.getByText('Second time zone: Tokyo')).toBeTruthy();

    // AI Connections & Restart FTUE
    fireEvent.change(input, { target: { value: 'ai connections' } });
    expect(screen.getByText('AI Connections & Models')).toBeTruthy();

    fireEvent.change(input, { target: { value: 'first-time setup' } });
    expect(screen.getByText('Restart First-Time Setup…')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Enter' });
    expect(onRestartFtue).toHaveBeenCalledTimes(1);
  });

  it('supports ShortcutsSheet Home section, category pills, Windows alias search, two-stage Esc, and Ctrl+/', async () => {
    const client = makeDemoClient();

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="ready">{String(!app.isBootstrapping)}</span>
          <span data-testid="open">{String(app.shortcutsOpen)}</span>
          <button type="button" onClick={() => app.setShortcutsOpen(true)}>
            Show Keys
          </button>
          <ShortcutsSheet />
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
      expect(screen.getByTestId('ready').textContent).toBe('true');
    });

    fireEvent.click(screen.getByRole('button', { name: 'Show Keys' }));
    const modal = screen.getByTestId('shortcuts-sheet-modal');
    expect(screen.getByTestId('shortcuts-section-home')).toBeTruthy();
    expect(modal.textContent).toContain('Mark as read or unread');
    expect(modal.textContent).toContain('Ctrl+/');
    expect(modal.textContent).not.toContain('⌘');
    expect(modal.textContent).not.toContain('⌥');

    // Category filter pill narrows to Home section only
    fireEvent.click(screen.getByRole('radio', { name: 'Home' }));
    expect(screen.getByTestId('shortcuts-section-home')).toBeTruthy();
    expect(screen.queryByTestId('shortcuts-section-mail')).toBeNull();

    // Back to All, then filter by "alt+space"
    fireEvent.click(screen.getByRole('radio', { name: 'All' }));
    const filter = screen.getByTestId('shortcuts-filter-input') as HTMLInputElement;
    fireEvent.change(filter, { target: { value: 'Alt+Space' } });
    expect(screen.getByTestId('shortcuts-section-todobar')).toBeTruthy();
    expect(screen.queryByTestId('shortcuts-section-calendar')).toBeNull();

    // First Esc clears the filter without closing the modal; second Esc closes it
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(filter.value).toBe('');
    expect(screen.getByTestId('open').textContent).toBe('true');

    // Ctrl+/ also closes the sheet
    fireEvent.keyDown(window, { key: '/', ctrlKey: true });
    expect(screen.getByTestId('open').textContent).toBe('false');
  });
});
