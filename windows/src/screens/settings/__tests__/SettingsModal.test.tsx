// Unit and integration tests for SettingsModal, all 8 Settings tabs, AppearanceTab (20 themes + visual Look & Craft pickers + accent + Home background), and Shortcuts reference.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { THEMES } from '../../../theme/themes';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import type { SettingsTab } from '../../../types/models';
import { SettingsModal } from '../index';

function renderSettings(options?: {
  initialTab?: SettingsTab;
  onClose?: () => void;
  client?: BridgeClient;
}) {
  const client = options?.client ?? new BridgeClient({ preferredMode: 'demo' });
  const onClose = options?.onClose ?? vi.fn();

  const utils = render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={client}>
        <SettingsModal open onClose={onClose} tab={options?.initialTab} />
      </AppProvider>
    </ThemeProvider>
  );

  return { ...utils, client, onClose };
}

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  vi.restoreAllMocks();
});

describe('SettingsModal & 8 Tabs', () => {
  it('renders steady 680x720 dialog with Settings title, Done button, 8 tabs, and closes on Esc or Done', async () => {
    const onClose = vi.fn();
    renderSettings({ onClose });

    const dialog = await screen.findByTestId('settings-modal');
    expect(dialog.getAttribute('role')).toBe('dialog');
    expect(dialog.style.width).toContain('680px');
    expect(dialog.style.height).toContain('720px');

    expect(screen.getByRole('heading', { name: 'Settings' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Done' })).toBeTruthy();

    for (const tabTitle of [
      'General',
      'Accounts',
      'Mail',
      'Calendar',
      'Tasks',
      'Writing',
      'Appearance',
      'Shortcuts',
    ]) {
      expect(screen.getByRole('tab', { name: tabTitle })).toBeTruthy();
    }

    fireEvent.keyDown(window, { key: 'Escape' });
    expect(onClose).toHaveBeenCalledTimes(1);

    fireEvent.click(screen.getByRole('button', { name: 'Done' }));
    expect(onClose).toHaveBeenCalledTimes(2);
  });

  it('exercises General tab toggles and Reset this tab', async () => {
    renderSettings({ initialTab: 'general' });

    const resetBtn = (await screen.findByRole('button', {
      name: 'Reset this tab',
    })) as HTMLButtonElement;
    expect(resetBtn.disabled).toBe(true);

    // Toggle "Show Calendar" (preference tracked by General Reset this tab)
    const calSwitch = screen.getByRole('switch', { name: 'Show Calendar' });
    expect(calSwitch.getAttribute('aria-checked')).toBe('true');
    fireEvent.click(calSwitch);

    await waitFor(() => {
      expect(calSwitch.getAttribute('aria-checked')).toBe('false');
      expect(resetBtn.disabled).toBe(false);
    });

    // Check Home screen switch & To-Do Bar toggle with Alt+Space label are present
    expect(screen.getByRole('switch', { name: 'Show Home screen' })).toBeTruthy();
    expect(screen.getByRole('switch', { name: /Show To-Do Bar \(Alt\+Space\)/i })).toBeTruthy();

    // Reset this tab restores defaults
    fireEvent.click(resetBtn);
    await waitFor(() => {
      expect(calSwitch.getAttribute('aria-checked')).toBe('true');
      expect(resetBtn.disabled).toBe(true);
    });
  });

  it('embeds MailAccountsPanel and default Send new mail from selector on Accounts tab', async () => {
    renderSettings({ initialTab: 'accounts' });

    await waitFor(() => {
      expect(screen.getByTestId('mail-accounts-panel')).toBeTruthy();
    });
    expect(screen.getByRole('button', { name: /Send new mail from/i })).toBeTruthy();
  });

  it('renders Mail, Calendar (with second time zone picker), and Tasks tabs cleanly', async () => {
    const { rerender, client, onClose } = renderSettings({ initialTab: 'mail' });

    expect(await screen.findByRole('button', { name: /Undo send/i })).toBeTruthy();
    expect(
      screen.getByRole('switch', { name: /Open designed emails as plain text first/i })
    ).toBeTruthy();
    expect(screen.getByRole('switch', { name: /Show Today strip beside Mail/i })).toBeTruthy();

    // Switch to Calendar tab and toggle Second time zone to reveal zone picker
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <SettingsModal open onClose={onClose} tab="calendar" />
        </AppProvider>
      </ThemeProvider>
    );

    const secondZoneSwitch = await screen.findByRole('switch', {
      name: 'Show second time zone',
    });
    expect(screen.queryByRole('button', { name: 'Pick second time zone' })).toBeNull();
    fireEvent.click(secondZoneSwitch);
    await waitFor(() => {
      expect(screen.getByRole('button', { name: 'Pick second time zone' })).toBeTruthy();
    });

    // Switch to Tasks tab
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <SettingsModal open onClose={onClose} tab="tasks" />
        </AppProvider>
      </ThemeProvider>
    );

    expect(await screen.findByRole('button', { name: /Tasks opens on/i })).toBeTruthy();
    expect(screen.getByRole('button', { name: /Trees run/i })).toBeTruthy();
    expect(screen.getByRole('button', { name: /Table default sort/i })).toBeTruthy();
  });

  it('requires explicit Save/Cancel on Writing profile and shows Local AI endpoint/model fields for Ollama / Foundry', async () => {
    renderSettings({ initialTab: 'writing' });

    const nameInput = (await screen.findByLabelText('Your name')) as HTMLInputElement;
    const saveBtn = screen.getByRole('button', { name: 'Save' }) as HTMLButtonElement;
    expect(saveBtn.disabled).toBe(true);

    // Edit profile -> becomes dirty, Cancel appears, Save enables
    const originalName = nameInput.value;
    fireEvent.change(nameInput, { target: { value: 'Ethan W.' } });
    expect(saveBtn.disabled).toBe(false);
    const cancelBtn = screen.getByRole('button', { name: 'Cancel' });
    expect(cancelBtn).toBeTruthy();

    // Cancel reverts without saving
    fireEvent.click(cancelBtn);
    expect(nameInput.value).toBe(originalName);
    expect(saveBtn.disabled).toBe(true);

    // Edit again and click explicit Save
    fireEvent.change(nameInput, { target: { value: 'Ethan Wu' } });
    fireEvent.click(saveBtn);
    await waitFor(() => {
      expect(saveBtn.disabled).toBe(true);
    });

    // Switch AI engine to Local AI (Ollama / Foundry) -> reveals endpoint + model fields
    fireEvent.click(screen.getByRole('button', { name: /AI engine/i }));
    fireEvent.click(screen.getByRole('option', { name: 'Local AI (Ollama / Foundry)' }));

    const endpointInput = (await screen.findByLabelText('Local AI endpoint')) as HTMLInputElement;
    const modelInput = screen.getByLabelText('Local AI model') as HTMLInputElement;
    expect(endpointInput.value).toContain('127.0.0.1');
    expect(modelInput.value.length).toBeGreaterThan(0);

    // Non-localhost endpoint warns user
    fireEvent.change(endpointInput, { target: { value: 'https://remote.example.com/v1' } });
    expect(screen.getByText(/This URL is not localhost/i)).toBeTruthy();
  });

  it('renders AppearanceTab with all 20 themes, category filters, visual Look & Craft pickers, accent swatches, Home background, and Reset preserving theme/accent', async () => {
    renderSettings({ initialTab: 'appearance' });

    // All 20 themes present in theme grid
    const themeGrid = await screen.findByTestId('theme-grid');
    const allTileButtons = within(themeGrid).getAllByRole('button');
    expect(allTileButtons).toHaveLength(THEMES.length);
    expect(THEMES.length).toBe(20);

    // Category filter pills: All, Glass, Editorial, Retro & Bold, Clean & Dark
    const categoryTablist = screen.getByRole('tablist', { name: 'Theme categories' });
    const glassPill = within(categoryTablist).getByRole('tab', { name: /Glass/i });
    fireEvent.click(glassPill);

    const glassExpected = THEMES.filter((t) => t.category === 'glass').length;
    expect(within(themeGrid).getAllByRole('button')).toHaveLength(glassExpected);

    // Switch back to All and pick Neubrutal
    fireEvent.click(within(categoryTablist).getByRole('tab', { name: /All/i }));
    fireEvent.click(within(themeGrid).getByRole('button', { name: /Neubrutal/i }));
    await waitFor(() => {
      expect(document.documentElement.dataset.theme).toBe('neubrutal');
    });

    // Pick a custom accent swatch ("Forest accent") and verify reset button appears
    const customAccentBtn = screen.getByRole('button', { name: 'Forest accent' });
    fireEvent.click(customAccentBtn);
    expect(screen.getByRole('button', { name: "Use the theme's colour" })).toBeTruthy();

    // Change Look & Craft (Text size -> Larger, Increase contrast -> on)
    fireEvent.click(screen.getByRole('button', { name: /Larger/i }));
    const contrastSwitch = screen.getByRole('switch', { name: 'Increase contrast' });
    fireEvent.click(contrastSwitch);
    expect(contrastSwitch.getAttribute('aria-checked')).toBe('true');

    // Home background controls exist
    expect(screen.getByRole('switch', { name: 'Use Windows desktop wallpaper' })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Home picture…' })).toBeTruthy();

    // Reset this tab resets Look & Craft while preserving chosen theme (neubrutal) & accent!
    const resetBtn = screen.getByRole('button', { name: 'Reset this tab' });
    fireEvent.click(resetBtn);
    await waitFor(() => {
      expect(contrastSwitch.getAttribute('aria-checked')).toBe('false');
      expect(document.documentElement.dataset.theme).toBe('neubrutal');
      expect(screen.getByRole('button', { name: "Use the theme's colour" })).toBeTruthy();
    });
  });

  it('renders read-only Windows Shortcuts reference table including Alt+Space', async () => {
    renderSettings({ initialTab: 'shortcuts' });

    expect(await screen.findByText(/Shortcuts can't be changed yet\./i)).toBeTruthy();
    expect(screen.getAllByText('Alt+Space').length).toBeGreaterThan(0);
    expect(screen.getByText('Ctrl+,')).toBeTruthy();
    expect(screen.getByText('Archive thread (never deletes)')).toBeTruthy();
  });

  it('tracks Show Home screen in General Reset and Local AI overrides in Writing Reset (UX-012, UX-007)', async () => {
    const { rerender, client, onClose } = renderSettings({ initialTab: 'general' });

    const resetBtn = (await screen.findByRole('button', {
      name: 'Reset this tab',
    })) as HTMLButtonElement;
    expect(resetBtn.disabled).toBe(true);

    // Toggling Show Home screen enables Reset this tab and Reset restores it
    const homeSwitch = screen.getByRole('switch', { name: 'Show Home screen' });
    fireEvent.click(homeSwitch);
    await waitFor(() => {
      expect(homeSwitch.getAttribute('aria-checked')).toBe('false');
      expect(resetBtn.disabled).toBe(false);
    });
    fireEvent.click(resetBtn);
    await waitFor(() => {
      expect(homeSwitch.getAttribute('aria-checked')).toBe('true');
      expect(resetBtn.disabled).toBe(true);
    });

    // Switch to Writing tab -> changing Local AI endpoint/model enables Reset and restores defaults
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={client}>
          <SettingsModal open onClose={onClose} tab="writing" />
        </AppProvider>
      </ThemeProvider>
    );

    fireEvent.click(await screen.findByRole('button', { name: /AI engine/i }));
    fireEvent.click(screen.getByRole('option', { name: 'Local AI (Ollama / Foundry)' }));
    const modelInput = (await screen.findByLabelText('Local AI model')) as HTMLInputElement;
    fireEvent.change(modelInput, { target: { value: 'llama3.3:8b' } });

    const writingReset = screen.getByRole('button', { name: 'Reset this tab' }) as HTMLButtonElement;
    expect(writingReset.disabled).toBe(false);
    fireEvent.click(writingReset);
    await waitFor(() => {
      expect(writingReset.disabled).toBe(true);
    });
  });
});
