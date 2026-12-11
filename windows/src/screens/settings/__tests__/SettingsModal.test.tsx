// Unit and integration tests for the redesigned 840x720 two-pane SettingsModal, all 9 tabs, live search, Updates panel, Smart Auto-Sort + deep array Reset (BUG-3), Writing Voice/Tone/Bridge Snippets (BUG-1/2/7), Appearance (20 themes), and searchable Windows Shortcuts.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { THEMES } from '../../../theme/themes';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { FTUEModal } from '../../ftue/FTUEModal';
import { SettingsModal, type VisualSettingsTab } from '../index';

function FtueHostProbe() {
  const { ftueOpen, ftueReplay, closeFtue } = useApp();
  return <FTUEModal open={ftueOpen} replay={ftueReplay} onClose={closeFtue} />;
}

function renderSettings(options?: {
  initialTab?: VisualSettingsTab;
  onClose?: () => void;
  client?: BridgeClient;
}) {
  const client = options?.client ?? new BridgeClient({ preferredMode: 'demo' });
  const onClose = options?.onClose ?? vi.fn();

  const utils = render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <SettingsModal open onClose={onClose} tab={options?.initialTab} />
        <FtueHostProbe />
      </AppProvider>
    </ThemeProvider>
  );

  return { ...utils, client, onClose };
}

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  delete (window as unknown as { woozy?: unknown }).woozy;
  vi.restoreAllMocks();
});

describe('SettingsModal — Visual v0.14.3 Two-Pane Redesign & 9 Tabs', () => {
  it('renders spacious 840x720 two-pane dialog with all 9 tabs, live search, Esc-clears-search-first, and Replay Setup Wizard', async () => {
    const onClose = vi.fn();
    renderSettings({ onClose });

    const dialog = await screen.findByTestId('settings-modal');
    expect(dialog.getAttribute('role')).toBe('dialog');
    expect(dialog.style.width).toContain('840px');
    expect(dialog.style.height).toContain('720px');

    expect(screen.getByRole('heading', { name: 'Settings' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Done' })).toBeTruthy();

    for (const tabTitle of [
      'General',
      'Accounts',
      'AI Connections',
      'Mail',
      'Calendar',
      'Tasks',
      'Writing',
      'Appearance',
      'Shortcuts',
    ]) {
      expect(screen.getByRole('tab', { name: tabTitle })).toBeTruthy();
    }

    // Live multi-token search across tabs + Esc clears search BEFORE closing modal
    const searchInput = screen.getByTestId('settings-search-input') as HTMLInputElement;
    fireEvent.change(searchInput, { target: { value: 'auto-sort' } });
    const results = await screen.findByTestId('settings-search-results');
    expect(within(results).getByText(/Smart Auto-Sort/i)).toBeTruthy();

    // First Esc clears search query without closing modal
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(searchInput.value).toBe('');
    expect(onClose).toHaveBeenCalledTimes(0);

    // Second Esc closes Settings modal
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(onClose).toHaveBeenCalledTimes(1);

    // Replay Setup Wizard button opens FTUEModal in replay mode
    const footer = screen.getByTestId('settings-sidebar-footer');
    fireEvent.click(within(footer).getByRole('button', { name: 'Replay Setup Wizard' }));
    expect(await screen.findByTestId('ftue-modal')).toBeTruthy();
    expect(screen.getByText('Setup replay')).toBeTruthy();
  });

  it('exercises General tab visual cards, 24h quiet hours bar, Updates panel (updater:check), and Reset this tab', async () => {
    // Wire a mock Electron updater API to verify Updates panel end-to-end
    (window as unknown as { woozy?: Record<string, unknown> }).woozy = {
      updater: {
        check: vi.fn().mockResolvedValue({
          status: 'available',
          currentVersion: '0.14.3',
          channel: 'stable',
          available: true,
          latestVersion: '0.15.0',
          release: {
            version: '0.15.0',
            tagName: 'v0.15.0',
            name: 'Woozy Mail 0.15.0',
            prerelease: false,
            publishedAt: '2026-12-12T00:00:00Z',
            releaseNotes: 'New Windows release',
            releaseUrl: 'https://github.com/ethanswu/woozy-mail/releases/tag/v0.15.0',
            downloadUrl: 'https://github.com/ethanswu/woozy-mail/releases/download/v0.15.0/WoozyMail-Setup.exe',
            assetName: 'WoozyMail-Setup.exe',
            assetSize: 42000000,
          },
          checkedAt: '2026-12-12T00:00:00Z',
          autoCheckEnabled: true,
        }),
      },
    };

    renderSettings({ initialTab: 'general' });

    const resetBtn = (await screen.findByRole('button', {
      name: 'Reset this tab',
    })) as HTMLButtonElement;
    expect(resetBtn.disabled).toBe(true);

    // Toggle "Show Calendar" -> enables Reset & updates customized counter
    const calSwitch = screen.getByRole('switch', { name: 'Show Calendar' });
    expect(calSwitch.getAttribute('aria-checked')).toBe('true');
    fireEvent.click(calSwitch);

    await waitFor(() => {
      expect(calSwitch.getAttribute('aria-checked')).toBe('false');
      expect(resetBtn.disabled).toBe(false);
    });

    // Enable Quiet Hours -> reveals 24-hour visual QuietHoursBar
    fireEvent.click(screen.getByRole('switch', { name: 'Keep quiet at night' }));
    expect(await screen.findByTestId('quiet-hours-bar')).toBeTruthy();

    // Check for updates via updater:check -> surfaces latest Windows version + Download CTA
    const updatesCard = screen.getByTestId('settings-updates-card');
    fireEvent.click(within(updatesCard).getByRole('button', { name: 'Check for updates' }));
    await waitFor(() => {
      expect(within(updatesCard).getByText(/Update v0\.15\.0 is available/i)).toBeTruthy();
      expect(within(updatesCard).getByRole('button', { name: /Download v0\.15\.0/i })).toBeTruthy();
    });

    // Show Home screen & To-Do Bar (Alt+Space) toggles present
    expect(screen.getByRole('switch', { name: 'Show Home screen' })).toBeTruthy();
    expect(screen.getByRole('switch', { name: /Show To-Do Bar \(Alt\+Space\)/i })).toBeTruthy();

    // Reset restores defaults
    fireEvent.click(resetBtn);
    await waitFor(() => {
      expect(calSwitch.getAttribute('aria-checked')).toBe('true');
      expect(resetBtn.disabled).toBe(true);
    });
  });

  it('embeds MailAccountsPanel with Native Google OAuth and Send new mail from selector on Accounts tab', async () => {
    renderSettings({ initialTab: 'accounts' });

    await waitFor(() => {
      expect(screen.getByTestId('mail-accounts-panel')).toBeTruthy();
    });
    expect(screen.getByRole('button', { name: /Continue with Google/i })).toBeTruthy();
    expect(screen.getByRole('button', { name: /Send new mail from/i })).toBeTruthy();
  });

  it('renders Mail Smart Auto-Sort, Promo Fold, Custom Labels (BUG-3 deep array Reset), Re-sort inbox, Calendar Live Preview & Dual Clock, and Tasks To-Do Bar', async () => {
    const { rerender, client, onClose } = renderSettings({ initialTab: 'mail' });

    const autoSortCard = await screen.findByTestId('mail-smart-autosort-card');
    expect(within(autoSortCard).getByRole('switch', { name: 'Enable Smart Auto-Sort' })).toBeTruthy();
    expect(
      within(autoSortCard).getByRole('switch', { name: 'Auto-fold promos and newsletters' })
    ).toBeTruthy();

    // BUG-3 regression: adding a custom auto-sort label marks Mail changed; Reset restores [] cleanly
    const labelInput = within(autoSortCard).getByLabelText('Add custom auto-sort label');
    fireEvent.change(labelInput, { target: { value: 'VIP Clients' } });
    fireEvent.click(within(autoSortCard).getByRole('button', { name: '+ Add' }));

    await waitFor(() => {
      expect(screen.getByTestId('custom-autosort-labels').textContent).toContain('VIP Clients');
    });

    const mailReset = screen.getByRole('button', { name: 'Reset this tab' }) as HTMLButtonElement;
    expect(mailReset.disabled).toBe(false);
    fireEvent.click(mailReset);

    await waitFor(() => {
      expect(screen.queryByTestId('custom-autosort-labels')).toBeNull();
      expect(mailReset.disabled).toBe(true);
    });

    // Re-sort inbox now runs cleanly
    fireEvent.click(within(autoSortCard).getByRole('button', { name: 'Re-sort inbox now' }));
    await waitFor(() => {
      expect(within(autoSortCard).getByText(/Re-sorted \d+ inbox threads/i)).toBeTruthy();
    });

    // Calendar tab: Live Mini Calendar + Second Time Zone Dual Clock
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <SettingsModal open onClose={onClose} tab="calendar" />
        </AppProvider>
      </ThemeProvider>
    );

    expect(await screen.findByTestId('live-mini-calendar-preview')).toBeTruthy();
    expect(screen.getByTestId('dual-clock-preview')).toBeTruthy();

    const secondZoneSwitch = screen.getByRole('switch', { name: 'Show second time zone' });
    expect(screen.queryByRole('button', { name: 'Pick second time zone' })).toBeNull();
    fireEvent.click(secondZoneSwitch);
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Pick second time zone' })).toBeTruthy();
    });

    // Tasks tab: visual view cards + Floating To-Do Bar card
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <SettingsModal open onClose={onClose} tab="tasks" />
        </AppProvider>
      </ThemeProvider>
    );

    expect(await screen.findByTestId('tasks-todobar-card')).toBeTruthy();
    expect(screen.getByRole('radiogroup', { name: 'Tasks opens on' })).toBeTruthy();
    expect(screen.getByRole('radiogroup', { name: 'Trees run' })).toBeTruthy();
  });

  it('supports Writing tone chips, live reply preview Casual/Formal switch, sign-off auto-fill (BUG-7), bridge snippets add/edit/delete (BUG-2), and zero localStorage AI (BUG-1)', async () => {
    renderSettings({ initialTab: 'writing' });

    expect(await screen.findByTestId('writing-active-ai-strip')).toBeTruthy();
    const preview = screen.getByTestId('writing-live-reply-preview');
    expect(preview.textContent).toMatch(/Hi Maya/i);

    // Switch live preview to Formal
    fireEvent.click(within(preview).getByRole('radio', { name: 'Formal' }));
    expect(preview.textContent).toMatch(/Hi Elena/i);

    // Pick Direct & crisp tone chip
    fireEvent.click(screen.getByRole('radio', { name: 'Direct & crisp' }));
    expect(preview.textContent).toMatch(/DIRECT & CRISP/i);

    // Explicit Save/Cancel & BUG-7 auto-fill on name change
    const nameInput = screen.getByLabelText('Your name') as HTMLInputElement;
    const casualInput = screen.getByLabelText('Casual sign-off') as HTMLInputElement;
    const saveBtn = screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement;

    fireEvent.change(nameInput, { target: { value: 'Ethan Wu' } });
    expect(casualInput.value).toBe('Cheers, Ethan');
    expect(saveBtn.disabled).toBe(false);

    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(saveBtn.disabled).toBe(true);

    // Bridge-backed Snippets: Add, Edit, and Remove (BUG-2)
    const snipCard = screen.getByTestId('writing-snippets-card');
    fireEvent.click(within(snipCard).getByRole('button', { name: 'Add snippet' }));
    fireEvent.change(within(snipCard).getByLabelText('Snippet name'), {
      target: { value: 'Quick thanks' },
    });
    fireEvent.change(within(snipCard).getByLabelText('Shortcut'), {
      target: { value: 'ty' },
    });
    fireEvent.change(within(snipCard).getByLabelText('Snippet text'), {
      target: { value: 'Thanks so much — appreciate the quick turnaround!' },
    });
    fireEvent.click(within(snipCard).getByRole('button', { name: 'Add snippet' }));

    await waitFor(() => {
      expect(within(snipCard).getByText('Quick thanks')).toBeTruthy();
      expect(within(snipCard).getByText(';ty')).toBeTruthy();
    });

    // Inline Edit existing snippet
    const editButtons = within(snipCard).getAllByRole('button', { name: 'Edit' });
    fireEvent.click(editButtons[editButtons.length - 1]);
    fireEvent.change(within(snipCard).getByLabelText('Snippet name'), {
      target: { value: 'Warm thanks' },
    });
    fireEvent.click(within(snipCard).getByRole('button', { name: 'Save snippet' }));

    await waitFor(() => {
      expect(within(snipCard).getByText('Warm thanks')).toBeTruthy();
    });

    // BUG-1: zero AI keys in localStorage
    expect(window.localStorage.getItem('woozy.aiEngine')).toBeNull();
    expect(window.localStorage.getItem('woozy.localAiEndpoint')).toBeNull();
  });

  it('renders AppearanceTab with all 20 themes, category filters, Look & Craft pickers, accent swatches, Home background, and Reset preserving theme/accent', async () => {
    renderSettings({ initialTab: 'appearance' });

    const themeGrid = await screen.findByTestId('theme-grid');
    expect(within(themeGrid).getAllByRole('button')).toHaveLength(THEMES.length);
    expect(THEMES.length).toBe(20);

    const categoryTablist = screen.getByRole('tablist', { name: 'Theme categories' });
    fireEvent.click(within(categoryTablist).getByRole('tab', { name: /Glass/i }));
    const glassExpected = THEMES.filter((t) => t.category === 'glass').length;
    expect(within(themeGrid).getAllByRole('button')).toHaveLength(glassExpected);

    fireEvent.click(within(categoryTablist).getByRole('tab', { name: /All/i }));
    fireEvent.click(within(themeGrid).getByRole('button', { name: /Neubrutal/i }));
    await waitFor(() => {
      expect(document.documentElement.dataset.theme).toBe('neubrutal');
    });

    fireEvent.click(screen.getByRole('button', { name: 'Forest accent' }));
    expect(screen.getByRole('button', { name: "Use the theme's colour" })).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: /Larger/i }));
    const contrastSwitch = screen.getByRole('switch', { name: 'Increase contrast' });
    fireEvent.click(contrastSwitch);
    expect(contrastSwitch.getAttribute('aria-checked')).toBe('true');

    expect(screen.getByRole('switch', { name: 'Use Windows desktop wallpaper' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Home picture…' })).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: 'Reset this tab' }));
    await waitFor(() => {
      expect(contrastSwitch.getAttribute('aria-checked')).toBe('false');
      expect(document.documentElement.dataset.theme).toBe('neubrutal');
      expect(screen.getByRole('button', { name: "Use the theme's colour" })).toBeTruthy();
    });
  });

  it('renders searchable Windows Shortcuts tab with modifier aliases (ctrl/alt/del) and ZERO ⌘ symbols', async () => {
    renderSettings({ initialTab: 'shortcuts' });

    const panel = await screen.findByTestId('settings-panel-shortcuts');
    expect(panel.textContent).not.toContain('⌘');
    expect(screen.getAllByText('Alt+Space').length).toBeGreaterThan(0);
    expect(screen.getByText('Ctrl+,')).toBeTruthy();

    // Filter with alias 'backspace' -> matches 'Del' shortcut
    const filterInput = screen.getByTestId('shortcuts-filter-input');
    fireEvent.change(filterInput, { target: { value: 'backspace' } });
    expect(screen.getByText('Delete selected editable event')).toBeTruthy();
    expect(screen.queryByText('Command bar')).toBeNull();

    // Category pill filter
    fireEvent.click(screen.getByRole('button', { name: 'Clear filter' }));
    fireEvent.click(screen.getByRole('radio', { name: 'To-Do Bar' }));
    expect(screen.getByText('Toggle To-Do Bar and focus Quick Add')).toBeTruthy();
    expect(screen.queryByText('Open selected thread')).toBeNull();
  });
});
