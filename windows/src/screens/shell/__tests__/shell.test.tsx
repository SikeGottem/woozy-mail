// Unit & integration tests for TitleBar and NavRail covering frameless Windows chrome, conditional status pills, narrow mode switch, accent badge, dynamic calendar day, and active project tiles.
import React from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { NAV_RAIL } from '../../../theme/types';
import { deriveStatusPill, NavRail, TITLE_BAR_HEIGHT, TitleBar } from '../index';

function makeDemoClient(): BridgeClient {
  return new BridgeClient({ preferredMode: 'demo' });
}

afterEach(() => {
  cleanup();
  delete window.woozy;
});

describe('TitleBar', () => {
  it('renders 36px frameless drag bar, invokes Windows caption controls, and shows Sample data pill in demo mode', async () => {
    const minimize = vi.fn().mockResolvedValue(undefined);
    const toggleMaximize = vi.fn().mockResolvedValue(true);
    const close = vi.fn().mockResolvedValue(undefined);

    window.woozy = {
      isElectron: true,
      platformName: 'win32',
      rpc: vi.fn(),
      windowControls: {
        minimize,
        maximize: vi.fn().mockResolvedValue(undefined),
        unmaximize: vi.fn().mockResolvedValue(undefined),
        toggleMaximize,
        close,
        isMaximized: vi.fn().mockResolvedValue(false),
        onMaximizedChange: vi.fn().mockReturnValue(() => {}),
        setThemeAppearance: vi.fn().mockResolvedValue(undefined),
        setBadgeCount: vi.fn().mockResolvedValue(undefined),
      },
    };

    const client = makeDemoClient();
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <TitleBar compact={false} />
        </AppProvider>
      </ThemeProvider>
    );

    const header = screen.getByTestId('woozy-titlebar');
    expect(header.style.height).toBe(`${TITLE_BAR_HEIGHT}px`);
    expect(screen.getByTestId('titlebar-status-pill').textContent).toContain('Sample data');

    fireEvent.click(screen.getByRole('button', { name: 'Minimize' }));
    expect(minimize).toHaveBeenCalledTimes(1);

    fireEvent.click(screen.getByRole('button', { name: 'Maximize' }));
    expect(toggleMaximize).toHaveBeenCalledTimes(1);
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Restore' })).toBeTruthy();
    });

    fireEvent.click(screen.getByRole('button', { name: 'Close' }));
    expect(close).toHaveBeenCalledTimes(1);
  });

  it('hides status pill when live & healthy, flags offline/stale/demo only, and renders compact <760px Segmented switch + narrow tasks trigger', async () => {
    const nowMs = Date.UTC(2026, 11, 11, 12, 0, 0);
    // Live & recently synced -> null (no noise)
    expect(
      deriveStatusPill({
        isOffline: false,
        mode: 'live',
        lastMailSync: new Date(nowMs - 60_000).toISOString(),
        hasAccountErrors: false,
        engineState: 'ready',
        nowMs,
      })
    ).toBeNull();
    // Offline -> amber Offline
    expect(
      deriveStatusPill({
        isOffline: true,
        mode: 'live',
        lastMailSync: new Date(nowMs - 60_000).toISOString(),
        hasAccountErrors: false,
        engineState: 'ready',
        nowMs,
      })?.label
    ).toBe('Offline');
    // Stale (>10m) -> amber Stale
    expect(
      deriveStatusPill({
        isOffline: false,
        mode: 'live',
        lastMailSync: new Date(nowMs - 15 * 60_000).toISOString(),
        hasAccountErrors: false,
        engineState: 'ready',
        nowMs,
      })?.label
    ).toBe('Stale');
    // Demo -> Sample data
    expect(
      deriveStatusPill({
        isOffline: false,
        mode: 'demo',
        lastMailSync: null,
        hasAccountErrors: false,
        engineState: 'ready',
        nowMs,
      })?.label
    ).toBe('Sample data');

    const client = makeDemoClient();

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="active-place">{app.activePlace}</span>
          <TitleBar compact todayStripVisible={false} />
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
      expect(screen.getByRole('radiogroup', { name: 'Places' })).toBeTruthy();
    });

    // Switch to Mail in compact mode -> narrow "N tasks" trigger appears
    fireEvent.click(screen.getByRole('radio', { name: 'Mail' }));
    expect(screen.getByTestId('active-place').textContent).toBe('mail');

    const tasksBtn = await screen.findByRole('button', { name: /\d+ tasks?|Tasks/ });
    fireEvent.click(tasksBtn);
    expect(screen.getByTestId('active-place').textContent).toBe('tasks');
  });
});

describe('NavRail', () => {
  it('renders 68px rail with Home/Mail/Calendar(today day)/Tasks, Needs You badge, up to 6 active projects, and bottom utilities', async () => {
    const onToggleTodoBar = vi.fn();
    const onInstallUpdate = vi.fn();
    const client = makeDemoClient();
    const fixedNow = new Date(2026, 11, 24, 10, 30, 0);

    function Harness(): React.ReactElement {
      const app = useApp();
      return (
        <div>
          <span data-testid="place">{app.activePlace}</span>
          <span data-testid="project-id">{String(app.selectedProjectId ?? '')}</span>
          <span data-testid="cmd-open">{String(app.commandBarOpen)}</span>
          <span data-testid="settings-open">{String(app.settingsOpen)}</span>
          <NavRail
            now={fixedNow}
            updateVersion="0.11.0"
            onInstallUpdate={onInstallUpdate}
            onToggleTodoBar={onToggleTodoBar}
          />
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

    const rail = screen.getByTestId('woozy-navrail');
    expect(rail.style.width).toBe(`${NAV_RAIL.width}px`);

    // Wait for bootstrap to load demo needs-you threads & projects
    await waitFor(() => {
      expect(screen.getByTestId('rail-mail-badge')).toBeTruthy();
    });

    // Calendar cell embeds today's day number ("24") inside its SVG glyph
    const calBtn = screen.getByTestId('rail-place-calendar');
    expect(calBtn.textContent).toContain('24');
    expect(calBtn.getAttribute('title')).toContain('Ctrl+2');

    // Home cell tooltip uses Windows Ctrl+0
    expect(screen.getByTestId('rail-place-home').getAttribute('title')).toBe('Home, Ctrl+0');

    // Clicking Mail switches to Mail and hides the redundant badge while on Mail
    fireEvent.click(screen.getByTestId('rail-place-mail'));
    expect(screen.getByTestId('place').textContent).toBe('mail');
    expect(screen.queryByTestId('rail-mail-badge')).toBeNull();

    // Active project tiles appear under Tasks (capped at 6) and jump straight to project
    const projectButtons = screen.getAllByTestId(/^rail-project-/);
    expect(projectButtons.length).toBeGreaterThan(0);
    expect(projectButtons.length).toBeLessThanOrEqual(NAV_RAIL.projectLimit);
    fireEvent.click(projectButtons[0]);
    expect(screen.getByTestId('place').textContent).toBe('tasks');
    expect(screen.getByTestId('project-id').textContent).not.toBe('');

    // Bottom utility icons: Search (Ctrl+K), To-Do Bar (Alt+Space), Settings (Ctrl+,), Update
    const searchBtn = screen.getByTestId('rail-utility-search');
    expect(searchBtn.getAttribute('title')).toContain('Ctrl+K');
    fireEvent.click(searchBtn);
    expect(screen.getByTestId('cmd-open').textContent).toBe('true');

    const todoBtn = screen.getByTestId('rail-utility-todobar');
    expect(todoBtn.getAttribute('title')).toContain('Alt+Space');
    fireEvent.click(todoBtn);
    expect(onToggleTodoBar).toHaveBeenCalledTimes(1);

    const settingsBtn = screen.getByTestId('rail-utility-settings');
    expect(settingsBtn.getAttribute('title')).toContain('Ctrl+,');
    fireEvent.click(settingsBtn);
    expect(screen.getByTestId('settings-open').textContent).toBe('true');

    const updateBtn = screen.getByTestId('rail-utility-update');
    fireEvent.click(updateBtn);
    expect(onInstallUpdate).toHaveBeenCalledTimes(1);
  });
});
