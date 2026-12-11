// Unit & integration tests for the 7-step FTUE Onboarding Studio: Welcome privacy promises, Connect Mail, Windows AI presets + Voice/Tone preview, Live Look & Theme, Workspace, Focus & Safety, Ready checklist + Windows Ctrl/Alt shortcuts, Ctrl+Enter completion, and Replay mode.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { FTUEModal, type FTUEModalProps } from '../index';

function renderFTUE(props: FTUEModalProps = {}, client?: BridgeClient) {
  const bridge = client ?? new BridgeClient({ preferredMode: 'demo' });
  const onClose = props.onClose ?? vi.fn();
  const onComplete = props.onComplete ?? vi.fn();
  const utils = render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={bridge}>
        <FTUEModal open onClose={onClose} onComplete={onComplete} {...props} />
      </AppProvider>
    </ThemeProvider>
  );
  return { ...utils, bridge, onClose, onComplete };
}

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  vi.restoreAllMocks();
});

describe('FTUEModal — 7-Step Guided Onboarding Studio', () => {
  it('renders 900x660 dialog with Welcome privacy promises, 7 clickable step rows, and walks through all steps to Open Woozy Mail', async () => {
    const onComplete = vi.fn();
    const onClose = vi.fn();
    renderFTUE({ onComplete, onClose });

    const dialog = await screen.findByTestId('ftue-modal');
    expect(dialog.getAttribute('role')).toBe('dialog');
    expect(dialog.style.width).toContain('900px');
    expect(dialog.style.height).toContain('660px');

    // Step 1 (index 0): Welcome & explicit privacy promises
    const promises = screen.getByTestId('ftue-privacy-promises');
    expect(promises.textContent).toMatch(/Never deletes or trashes mail/i);
    expect(promises.textContent).toMatch(/Never sends without your click/i);
    expect(promises.textContent).toMatch(/Windows Credential Manager/i);
    expect(screen.getByTestId('ftue-step-counter').textContent).toBe('Step 1 of 7');

    // Advance to Step 2: Connect Mail (Continue with Google, Outlook, IMAP, Demo Mode)
    fireEvent.click(screen.getByRole('button', { name: 'Start setup' }));
    expect(await screen.findByTestId('ftue-step-content-accounts')).toBeTruthy();
    expect(screen.getByRole('button', { name: /Continue with Google/i })).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Explore Demo Mode' })).toBeTruthy();

    // Advance to Step 3: AI & Your Voice (Windows AI presets + Tone Chips + Voice Matching + Live Preview)
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(await screen.findByTestId('ftue-step-content-voice')).toBeTruthy();
    for (const presetId of ['gemini', 'groq', 'jev', 'cli', 'openAI', 'anthropic', 'local', 'skip']) {
      expect(screen.getByTestId(`ftue-ai-preset-${presetId}`)).toBeTruthy();
    }
    expect(screen.getByTestId('writing-live-reply-preview')).toBeTruthy();
    expect(screen.getByRole('radio', { name: 'Direct & crisp' })).toBeTruthy();
    fireEvent.click(screen.getByRole('radio', { name: 'Direct & crisp' }));

    // Advance to Step 4: Look & Theme (live interactive theme switch)
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(await screen.findByTestId('ftue-step-content-look')).toBeTruthy();
    const themeGrid = screen.getByTestId('ftue-theme-grid');
    fireEvent.click(within(themeGrid).getByRole('button', { name: /Matcha/i }));
    await waitFor(() => {
      expect(document.documentElement.dataset.theme).toBe('matcha');
    });

    // Advance to Step 5: Workspace
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(await screen.findByTestId('ftue-step-content-workspace')).toBeTruthy();

    // Advance to Step 6: Focus & Safety
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    expect(await screen.findByTestId('ftue-step-content-focus')).toBeTruthy();

    // Advance to Step 7: All Set (Readiness checklist + Windows Ctrl/Alt shortcut tips, ZERO ⌘)
    fireEvent.click(screen.getByRole('button', { name: 'Continue' }));
    const readyStage = await screen.findByTestId('ftue-step-content-ready');
    expect(readyStage).toBeTruthy();
    const shortcutTips = screen.getByTestId('ftue-shortcut-tips');
    expect(shortcutTips.textContent).toContain('Ctrl+K');
    expect(shortcutTips.textContent).toContain('Alt+Space');
    expect(shortcutTips.textContent).not.toContain('⌘');

    // Finish via "Open Woozy Mail" button
    const finishBtn = screen.getByRole('button', { name: 'Open Woozy Mail' });
    fireEvent.click(finishBtn);

    await waitFor(() => {
      expect(onComplete).toHaveBeenCalledTimes(1);
      expect(onClose).toHaveBeenCalledTimes(1);
    });
  });

  it('supports clicking rail steps, jumping back from Ready checklist, Ctrl+Enter finish, and Replay Setup Wizard copy', async () => {
    const onComplete = vi.fn();
    renderFTUE({ replay: true, initialStep: 'ready', onComplete });

    expect(await screen.findByText('Setup replay')).toBeTruthy();
    expect(screen.getByRole('button', { name: 'Finish & Return' })).toBeTruthy();

    // Clicking "Mail Accounts" card on Ready checklist jumps back to Accounts step
    const checklist = screen.getByTestId('ftue-readiness-checklist');
    fireEvent.click(within(checklist).getByRole('button', { name: /Mail Accounts/i }));
    expect(await screen.findByTestId('ftue-step-content-accounts')).toBeTruthy();

    // Jump straight to Ready via left step rail and finish with Ctrl+Enter
    fireEvent.click(screen.getByTestId('ftue-step-ready'));
    await screen.findByTestId('ftue-step-content-ready');

    fireEvent.keyDown(window, { key: 'Enter', ctrlKey: true });
    await waitFor(() => {
      expect(onComplete).toHaveBeenCalledTimes(1);
    });
  });

  it('connects Groq Free preset inline in Step 3 without storing API keys in localStorage', async () => {
    renderFTUE({ initialStep: 'voice' });

    fireEvent.click(await screen.findByTestId('ftue-ai-preset-groq'));
    const keyInput = screen.getByTestId('ftue-ai-apikey-input') as HTMLInputElement;
    fireEvent.change(keyInput, { target: { value: 'gsk_ftue_secret_test' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save & Test' }));

    await waitFor(() => {
      expect(screen.getByTestId('ftue-ai-status').textContent).toMatch(/Connected GROQ/i);
    });
    expect(keyInput.value).toBe('');
    expect(window.localStorage.length).toBe(0);
  });
});
