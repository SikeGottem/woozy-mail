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

  it('resumes mid-step from persisted ftue.get state and records Skip this step / Esc persistence', async () => {
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    await bridge.ftue.reset();
    await bridge.ftue.update({ currentStep: 3, visitedSteps: [0, 1, 2, 3], skippedSteps: [1] });

    const onClose = vi.fn();
    renderFTUE({ onClose }, bridge);

    // Resumes cleanly on Step 4 (index 3: Look & Theme)
    expect(await screen.findByTestId('ftue-step-content-look')).toBeTruthy();
    expect(screen.getByTestId('ftue-step-counter').textContent).toBe('Step 4 of 7');

    // "Skip this step" advances to Step 5 (Workspace) and persists skippedSteps
    fireEvent.click(screen.getByRole('button', { name: 'Skip this step' }));
    expect(await screen.findByTestId('ftue-step-content-workspace')).toBeTruthy();

    await waitFor(async () => {
      const state = await bridge.ftue.get();
      expect(state.currentStep).toBe(4);
      expect(state.skippedSteps).toContain(3);
    });

    // Pressing Esc persists current step and closes cleanly
    fireEvent.keyDown(window, { key: 'Escape' });
    expect(onClose).toHaveBeenCalledTimes(1);
    const saved = await bridge.ftue.get();
    expect(saved.currentStep).toBe(4);
  });

  it('resets to Step 1 on Replay reopen, skips ftue.update/complete writes, and preserves custom writing style (FTUE-02 / FTUE-04)', async () => {
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    const customStyle = 'Ultra-custom bespoke prose crafted by user.';
    await bridge.profile.save({
      name: 'Alex',
      fullName: 'Alex Chen',
      casualSignOff: 'Cheers,\nAlex',
      formalSignOff: 'Kind Regards,\nAlex Chen',
      style: customStyle,
      likeness: '',
    });
    await bridge.settings.update({ preferences: { writingTonePreset: 'custom' } });
    const rpcSpy = vi.spyOn(bridge, 'rpc');

    const onClose = vi.fn();
    const onComplete = vi.fn();
    const { rerender } = render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={bridge}>
          <FTUEModal open replay={false} initialStep={4} onClose={onClose} onComplete={onComplete} />
        </AppProvider>
      </ThemeProvider>
    );

    expect(await screen.findByTestId('ftue-step-content-workspace')).toBeTruthy();

    // Close and reopen in Replay Mode -> must reset back to Step 1 (Welcome)
    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={bridge}>
          <FTUEModal open={false} replay onClose={onClose} onComplete={onComplete} />
        </AppProvider>
      </ThemeProvider>
    );
    rpcSpy.mockClear();

    rerender(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={bridge}>
          <FTUEModal open replay onClose={onClose} onComplete={onComplete} />
        </AppProvider>
      </ThemeProvider>
    );

    expect(await screen.findByTestId('ftue-step-content-welcome')).toBeTruthy();
    expect(screen.getByTestId('ftue-step-counter').textContent).toBe('Step 1 of 7');

    // Visit Step 3 (AI & Your Voice) without clicking a tone starter -> custom badge visible
    fireEvent.click(screen.getByTestId('ftue-step-voice'));
    expect(await screen.findByText('Custom style preserved')).toBeTruthy();

    // Jump to Ready & Finish Replay -> must NOT call ftue.update or ftue.complete AND must preserve custom style
    fireEvent.click(screen.getByTestId('ftue-step-ready'));
    fireEvent.click(await screen.findByTestId('ftue-finish-btn'));

    await waitFor(() => {
      expect(onComplete).toHaveBeenCalledTimes(1);
    });

    const ftueMutatingCalls = rpcSpy.mock.calls.filter(
      ([method]) => method === 'ftue.update' || method === 'ftue.complete'
    );
    expect(ftueMutatingCalls.length).toBe(0);

    const profileAfter = await bridge.profile.get();
    expect(profileAfter.profile.style).toBe(customStyle);
  });

  it('allows clearing Name and Sign-offs without snap-back and validates on first-launch Finish (FTUE-02 / WIN-06)', async () => {
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    const onComplete = vi.fn();

    renderFTUE({ initialStep: 'voice', onComplete }, bridge);

    const nameInput = (await screen.findByLabelText('Full name')) as HTMLInputElement;
    expect(nameInput.value).toBe('Alex Chen');

    // Clear the input — must stay empty without snapping back!
    fireEvent.change(nameInput, { target: { value: '' } });
    expect(nameInput.value).toBe('');

    // Jump to Step 7 and attempt to finish -> should validate and jump back to Step 3 with notice!
    fireEvent.click(screen.getByTestId('ftue-step-ready'));
    fireEvent.click(await screen.findByTestId('ftue-finish-btn'));

    expect(await screen.findByTestId('ftue-step-content-voice')).toBeTruthy();
    expect(screen.getByTestId('ftue-voice-validation')).toBeTruthy();
    expect(onComplete).not.toHaveBeenCalled();
  });

  it('issues only a single ftue.complete RPC on Finish and formats Step 7 readiness strings cleanly (WIN-06 / FTUE-14)', async () => {
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    await bridge.settings.update({
      preferences: {
        opensOn: 'lastUsed',
        undoSendSeconds: 0,
        appearance: 'dark',
      },
    });
    const rpcSpy = vi.spyOn(bridge, 'rpc');

    // Standalone FTUEModal without onComplete owns the single ftue.complete call
    const onClose = vi.fn();
    render(
      <ThemeProvider initialThemeId="classic" persist={false}>
        <AppProvider client={bridge}>
          <FTUEModal open initialStep="ready" onClose={onClose} />
        </AppProvider>
      </ThemeProvider>
    );

    const checklist = await screen.findByTestId('ftue-readiness-checklist');
    await waitFor(() => {
      expect(checklist.textContent).toContain('Opens on Last place');
      expect(checklist.textContent).toContain('Undo send Off');
      expect(checklist.textContent).toMatch(/·\s*Dark/);
    });

    rpcSpy.mockClear();
    fireEvent.click(screen.getByTestId('ftue-finish-btn'));

    await waitFor(() => {
      expect(onClose).toHaveBeenCalledTimes(1);
    });
    const completeCalls = rpcSpy.mock.calls.filter(([method]) => method === 'ftue.complete');
    expect(completeCalls.length).toBe(1);
  });

  it('traps Tab/Shift+Tab focus inside FTUE dialog, closes on Explore Demo Mode, and supports Gemini OAuth Cancel (FTUE-01 / FTUE-07 / FTUE-09)', async () => {
    const openSpy = vi.spyOn(window, 'open').mockImplementation(() => null);
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    const onClose = vi.fn();

    renderFTUE({ initialStep: 'voice', onClose }, bridge);

    const dialog = await screen.findByTestId('ftue-modal');
    const focusables = Array.from(
      dialog.querySelectorAll<HTMLElement>(
        'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])'
      )
    );
    expect(focusables.length).toBeGreaterThan(2);

    // Tab from last focusable wraps to first
    const first = focusables[0];
    const last = focusables[focusables.length - 1];
    last.focus();
    fireEvent.keyDown(window, { key: 'Tab' });
    expect(document.activeElement).toBe(first);

    // Shift+Tab from first wraps to last
    first.focus();
    fireEvent.keyDown(window, { key: 'Tab', shiftKey: true });
    expect(document.activeElement).toBe(last);

    // Gemini OAuth waiting state exposes Cancel & Open Google sign-in controls
    fireEvent.click(screen.getByTestId('ftue-gemini-oauth-btn'));
    const cancelBtn = await screen.findByTestId('ftue-gemini-cancel-btn');
    expect(screen.getByTestId('ftue-gemini-reopen-btn')).toBeTruthy();
    expect(openSpy).toHaveBeenCalled();

    fireEvent.click(cancelBtn);
    await waitFor(() => {
      expect(screen.queryByTestId('ftue-gemini-cancel-btn')).toBeNull();
      expect(screen.getByTestId('ftue-ai-status').textContent).toMatch(/cancelled/i);
    });

    // Explore Demo Mode switches to demo mode and closes FTUEModal immediately
    fireEvent.click(screen.getByTestId('ftue-step-welcome'));
    fireEvent.click(await screen.findByRole('button', { name: 'Explore Demo Mode' }));
    expect(onClose).toHaveBeenCalledTimes(1);
    expect(bridge.isDemo).toBe(true);
  });

  it('validates cleared Name/Sign-off fields during Replay Mode and keeps FTUE open on Step 3', async () => {
    const bridge = new BridgeClient({ preferredMode: 'demo' });
    await bridge.connect();
    const onClose = vi.fn();

    renderFTUE({ replay: true, initialStep: 'voice', onClose }, bridge);

    const nameInput = (await screen.findByLabelText('Full name')) as HTMLInputElement;
    await waitFor(() => expect(nameInput.value.length).toBeGreaterThan(0));

    // Clear name in Replay Mode and jump to Ready step
    fireEvent.change(nameInput, { target: { value: '' } });
    expect(nameInput.value).toBe('');

    fireEvent.click(screen.getByTestId('ftue-step-ready'));
    await screen.findByTestId('ftue-readiness-checklist');

    // Finish must block completion, NOT call onClose, and return to Voice step with validation notice
    fireEvent.click(await screen.findByTestId('ftue-finish-btn'));
    expect(await screen.findByTestId('ftue-step-content-voice')).toBeTruthy();
    expect(screen.getByTestId('ftue-voice-validation')).toBeTruthy();
    expect(onClose).not.toHaveBeenCalled();
  });
});
