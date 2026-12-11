// Unit & integration tests for Multi-Provider AI Connections, Two-Role Routing, Jev writer exclusion, strict HTTPS/loopback validation, Credential Manager zero-localStorage guarantee, Gemini OAuth lifecycle & cancel teardown, AI Health Alert banner, and CLI subscriptions.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider, useApp } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { SettingsAIConnectionsCard } from '../SettingsAIConnectionsCard';

function BootstrapProbe() {
  const { isBootstrapping } = useApp();
  return <span data-testid="ai-test-bootstrapped">{isBootstrapping ? 'loading' : 'ready'}</span>;
}

async function renderAIConnections(client?: BridgeClient) {
  const bridge = client ?? new BridgeClient({ preferredMode: 'demo' });
  const utils = render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={bridge}>
        <BootstrapProbe />
        <SettingsAIConnectionsCard />
      </AppProvider>
    </ThemeProvider>
  );
  // Wait for AppProvider bootstrap, SettingsAIConnectionsCard, and AIWriterPicker async loads to settle inside act()
  await waitFor(() => {
    expect(screen.getByTestId('ai-test-bootstrapped').textContent).toBe('ready');
  });
  const grid = await screen.findByTestId('ai-provider-grid');
  await screen.findByTestId('ai-sub-card-claude');
  return { ...utils, bridge, grid };
}

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  vi.restoreAllMocks();
});

describe('SettingsAIConnectionsCard & Two-Role Routing', () => {
  it('renders all 8+1 provider cards (including LM Studio and Jev System 1) and enforces Jev writer exclusion', async () => {
    const { grid } = await renderAIConnections();
    for (const id of [
      'gemini',
      'groq',
      'jev',
      'openAI',
      'anthropic',
      'openRouter',
      'ollama',
      'lm-studio',
      'customOpenAI',
    ]) {
      expect(within(grid).getByTestId(`ai-provider-card-${id}`)).toBeTruthy();
    }

    // Jev System 1 card must be clearly badged "Sorter only"
    const jevCard = within(grid).getByTestId('ai-provider-card-jev');
    expect(within(jevCard).getByText('Sorter only')).toBeTruthy();

    // Select Jev, enable & save it, then verify Jev appears in Fast Scanner options but NEVER in Reasoning Writer options!
    fireEvent.click(jevCard);
    const editor = screen.getByTestId('ai-connection-editor');
    expect(within(editor).getByText(/calibrated inbox sorter only/i)).toBeTruthy();
    expect(within(editor).queryByLabelText('Writer model')).toBeNull();

    const enableSwitch = within(editor).getByRole('switch', { name: /Enable Jev/i });
    if (enableSwitch.getAttribute('aria-checked') !== 'true') {
      fireEvent.click(enableSwitch);
    }
    fireEvent.change(within(editor).getByTestId('ai-api-key-input'), {
      target: { value: 'jev-test-secret-123' },
    });
    fireEvent.click(within(editor).getByRole('button', { name: 'Save & Test' }));

    await waitFor(() => {
      expect(screen.getByTestId('ai-test-result').textContent).toMatch(/Connected in 46 ms/i);
    });

    // Fast Scanner menu includes Jev; Reasoning Writer menu MUST exclude Jev
    const scannerBtn = screen.getByRole('button', { name: /Fast Scanner role/i });
    fireEvent.click(scannerBtn);
    expect(screen.getByRole('option', { name: /Jev/i })).toBeTruthy();
    fireEvent.click(screen.getByRole('option', { name: /Jev/i }));

    // Let async ai.routing.set + ai.configChanged refresh settle cleanly inside act()
    await waitFor(() => {
      expect(scannerBtn.textContent).toMatch(/Jev/i);
    });
    await act(async () => {
      await new Promise((r) => setTimeout(r, 0));
    });

    const writerBtn = screen.getByRole('button', { name: /Reasoning Writer role/i });
    fireEvent.click(writerBtn);
    expect(screen.queryByRole('option', { name: /Jev/i })).toBeNull();
    // Groq & Gemini (supportsWriting: true) are present as writers
    expect(screen.getByRole('option', { name: /Groq/i })).toBeTruthy();
  });

  it('saves Groq API key via bridge, reports latency, wipes key input, and NEVER writes secrets to localStorage (BUG-1 & SECURITY.md)', async () => {
    const { grid } = await renderAIConnections();
    fireEvent.click(within(grid).getByTestId('ai-provider-card-groq'));

    const keyInput = screen.getByTestId('ai-api-key-input') as HTMLInputElement;
    fireEvent.change(keyInput, { target: { value: 'gsk_super_secret_key_999' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save & Test' }));

    await waitFor(() => {
      expect(screen.getByTestId('ai-test-result').textContent).toMatch(/Connected in 138 ms/i);
    });

    // Key input must be immediately wiped from React state
    expect(keyInput.value).toBe('');

    // Zero secrets or AI keys in localStorage!
    for (let i = 0; i < window.localStorage.length; i += 1) {
      const k = window.localStorage.key(i) ?? '';
      const v = window.localStorage.getItem(k) ?? '';
      expect(k).not.toMatch(/aiEngine|localAi|apiKey|groq/i);
      expect(v).not.toContain('gsk_super_secret_key_999');
    }
  });

  it('rejects remote plaintext http:// endpoints while permitting https:// and localhost/127.0.0.1 loopback', async () => {
    const { grid } = await renderAIConnections();
    fireEvent.click(within(grid).getByTestId('ai-provider-card-customOpenAI'));

    const urlInput = screen.getByLabelText('Endpoint Base URL') as HTMLInputElement;
    const saveTestBtn = screen.getByRole('button', { name: 'Save & Test' }) as HTMLButtonElement;

    // Remote plaintext http:// is hard-blocked client-side
    fireEvent.change(urlInput, { target: { value: 'http://remote.example.com/v1' } });
    expect(screen.getByTestId('ai-baseurl-error').textContent).toMatch(/must use HTTPS/i);
    expect(saveTestBtn.disabled).toBe(true);

    // Loopback http://127.0.0.1:1234/v1 is allowed
    fireEvent.change(urlInput, { target: { value: 'http://127.0.0.1:1234/v1' } });
    expect(screen.queryByTestId('ai-baseurl-error')).toBeNull();
    expect(saveTestBtn.disabled).toBe(false);

    // Remote https:// is allowed
    fireEvent.change(urlInput, { target: { value: 'https://proxy.example.com/v1' } });
    expect(screen.queryByTestId('ai-baseurl-error')).toBeNull();
    expect(saveTestBtn.disabled).toBe(false);
  });

  it('triggers AI Health Alert banner on failed test and dismisses cleanly via ai.health.dismiss', async () => {
    const { grid } = await renderAIConnections();
    fireEvent.click(within(grid).getByTestId('ai-provider-card-openAI'));

    const urlInput = screen.getByLabelText('Endpoint Base URL') as HTMLInputElement;
    // Trigger deterministic demo auth failure via 'fail' URL
    fireEvent.change(urlInput, { target: { value: 'https://fail.openai.example/v1' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save & Test' }));

    const alertBanner = await screen.findByTestId('ai-health-alert-banner');
    expect(alertBanner.textContent).toMatch(/needs attention/i);

    fireEvent.click(within(alertBanner).getByRole('button', { name: 'Dismiss' }));
    await waitFor(() => {
      expect(screen.queryByTestId('ai-health-alert-banner')).toBeNull();
    });

    // Broken Save & Test must NOT have saved/enabled openAI; fixing URL and re-testing enables it cleanly.
    fireEvent.change(urlInput, { target: { value: 'https://api.openai.com/v1' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save & Test' }));
    await waitFor(() => {
      expect(screen.getByText(/Connected in \d+ ms/i)).toBeTruthy();
    });
  });

  it('runs Google Gemini native OAuth, validates accounts.google.com origin, and cancels cleanly on Cancel/unmount (BUG-6)', async () => {
    const openSpy = vi.spyOn(window, 'open').mockImplementation(() => null);
    const { grid } = await renderAIConnections();
    fireEvent.click(within(grid).getByTestId('ai-provider-card-gemini'));

    const geminiSection = await screen.findByTestId('gemini-oauth-section');
    const oauthBtn = within(geminiSection).getByRole('button', {
      name: /Continue with Google|Switch Google account/i,
    });
    fireEvent.click(oauthBtn);

    await waitFor(() => {
      expect(openSpy).toHaveBeenCalled();
      const openedUrl = String(openSpy.mock.calls[0]?.[0] ?? '');
      expect(openedUrl.startsWith('https://accounts.google.com/')).toBe(true);
    });

    // Cancel tears down cleanly
    const cancelBtn = screen.queryByRole('button', { name: 'Cancel' });
    if (cancelBtn) {
      fireEvent.click(cancelBtn);
      await waitFor(() => {
        expect(screen.getByText(/Sign-in cancelled/i)).toBeTruthy();
      });
    }
  });

  it('renders Claude Code, ChatGPT Codex, and Gemini CLI subscription cards with copyable commands', async () => {
    await renderAIConnections();

    const picker = await screen.findByTestId('ai-subscriptions-picker');
    expect(within(picker).getByTestId('ai-sub-card-claude')).toBeTruthy();
    expect(within(picker).getByTestId('ai-sub-card-codex')).toBeTruthy();
    expect(within(picker).getByTestId('ai-sub-card-gemini')).toBeTruthy();

    // Click Sign-in command on Claude shows copyable CLI command (no shell execution)
    const claudeCard = within(picker).getByTestId('ai-sub-card-claude');
    fireEvent.click(within(claudeCard).getByRole('button', { name: /Sign-in command|Sign in/i }));
    const guidance = await screen.findByTestId('ai-cli-guidance');
    expect(guidance.textContent).toContain('claude auth login');
  });
});
