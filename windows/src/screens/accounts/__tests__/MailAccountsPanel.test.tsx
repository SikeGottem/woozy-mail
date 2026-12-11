// Unit and integration tests for MailAccountsPanel: Native Google OAuth ("Continue with Google") primary flow, cancel/unmount teardown (BUG-6), OAuth JSON import, authMode-aware badges & removal (BUG-4), collapsible legacy gog.exe fallback, Outlook Device Code flow, and TLS-only IMAP/SMTP setup.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { MailAccountsPanel } from '../index';
import { rpcGmailImportOAuthClient } from '../../settings/v14Bridge';

function renderAccountsPanel(client?: BridgeClient) {
  const bridge = client ?? new BridgeClient({ preferredMode: 'demo' });
  const utils = render(
    <ThemeProvider initialThemeId="classic" persist={false}>
      <AppProvider client={bridge}>
        <MailAccountsPanel />
      </AppProvider>
    </ThemeProvider>
  );
  return { ...utils, bridge };
}

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe('MailAccountsPanel — Native Google OAuth, authMode Removal, Outlook & IMAP', () => {
  it('renders connected accounts with authMode badges, dot, label, kind, sync status, email, and 8 color dots', async () => {
    renderAccountsPanel();

    const gmailRow = await screen.findByTestId('account-row-studio@woozy.example');
    expect(within(gmailRow).getByText('Freelance')).toBeTruthy();
    expect(within(gmailRow).getByText('Gmail')).toBeTruthy();
    expect(within(gmailRow).getByText('Google Sign-In')).toBeTruthy();
    expect(within(gmailRow).getByText('Working')).toBeTruthy();
    expect(within(gmailRow).getByText('studio@woozy.example')).toBeTruthy();

    const colorRadios = within(gmailRow).getAllByRole('radio');
    expect(colorRadios).toHaveLength(8);

    const outlookRow = screen.getByTestId('account-row-student@northfield.example');
    expect(within(outlookRow).getByText('Outlook OAuth')).toBeTruthy();
    const imapRow = screen.getByTestId('account-row-alex@fastmail.example');
    expect(within(imapRow).getByText('IMAP · TLS')).toBeTruthy();
  });

  it('supports inline rename and changing an account color dot', async () => {
    renderAccountsPanel();

    const gmailRow = await screen.findByTestId('account-row-studio@woozy.example');
    fireEvent.click(within(gmailRow).getByRole('button', { name: 'Rename' }));

    const renameInput = within(gmailRow).getByLabelText('Rename studio@woozy.example');
    fireEvent.change(renameInput, { target: { value: 'Main Studio' } });
    fireEvent.keyDown(renameInput, { key: 'Enter' });

    await waitFor(() => {
      expect(within(gmailRow).getByText('Main Studio')).toBeTruthy();
    });

    const colorRadios = within(gmailRow).getAllByRole('radio');
    fireEvent.click(colorRadios[3]);
    await waitFor(() => {
      expect(colorRadios[3].getAttribute('aria-checked')).toBe('true');
    });
  });

  it('uses "Sign out & remove" for native Google OAuth accounts and reserves "Hide it" / gog.exe strictly for legacy gog accounts (BUG-4)', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const origList = client.accounts.list.bind(client.accounts);

    // Seed one native OAuth Gmail (studio@woozy.example) and one legacy gog Gmail (alex@woozy.example)
    vi.spyOn(client.accounts, 'list').mockImplementation(async () => {
      const res = await origList();
      return {
        ...res,
        accounts: res.accounts.map((item) => {
          if (item.account.id === 'studio@woozy.example') {
            return { ...item, authMode: 'oauth' } as typeof item;
          }
          if (item.account.id === 'alex@woozy.example') {
            return { ...item, authMode: 'gog' } as typeof item;
          }
          return item;
        }),
      };
    });

    renderAccountsPanel(client);

    // 1. Native Google OAuth account -> "Sign out & remove" + Windows Credential Manager copy (NOT gog.exe!)
    const oauthRow = await screen.findByTestId('account-row-studio@woozy.example');
    expect(within(oauthRow).getByText('Google Sign-In')).toBeTruthy();
    fireEvent.click(within(oauthRow).getByRole('button', { name: 'Remove' }));

    const oauthConfirm = within(oauthRow).getByTestId('confirm-remove-studio@woozy.example');
    expect(within(oauthConfirm).getByText(/Windows Credential Manager/i)).toBeTruthy();
    expect(within(oauthConfirm).queryByText(/gog\.exe keeps its sign-in/i)).toBeNull();
    expect(within(oauthConfirm).getByRole('button', { name: 'Sign out & remove' })).toBeTruthy();
    fireEvent.click(within(oauthConfirm).getByRole('button', { name: 'Keep' }));

    // 2. Legacy gog Gmail account -> "gog CLI" badge + "Hide it" + gog.exe auth remove
    const gogRow = screen.getByTestId('account-row-alex@woozy.example');
    expect(within(gogRow).getByText('gog CLI')).toBeTruthy();
    fireEvent.click(within(gogRow).getByRole('button', { name: 'Remove' }));

    const gogConfirm = within(gogRow).getByTestId('confirm-remove-alex@woozy.example');
    expect(within(gogConfirm).getByText(/gog\.exe keeps its sign-in/i)).toBeTruthy();
    fireEvent.click(within(gogConfirm).getByRole('button', { name: 'Hide it' }));

    await waitFor(() => {
      expect(screen.getByText(/gog\.exe auth remove 'alex@woozy\.example'/i)).toBeTruthy();
    });
  });

  it('runs primary "Continue with Google" native OAuth, verifies accounts.google.com origin, cancels loopback on Cancel (BUG-6), and supports needsClientConfig JSON import', async () => {
    const openSpy = vi.spyOn(window, 'open').mockImplementation(() => null);
    const client = new BridgeClient({ preferredMode: 'demo' });
    const rpcSpy = vi.spyOn(client, 'rpc');

    renderAccountsPanel(client);
    await screen.findByTestId('account-row-studio@woozy.example');

    // Primary button is "Continue with Google"
    const googleCard = screen.getByTestId('gmail-native-oauth-card');
    const googleBtn = within(googleCard).getByRole('button', { name: /Continue with Google/i });
    expect(googleBtn).toBeTruthy();

    // Click Continue with Google -> opens https://accounts.google.com and completes
    fireEvent.click(googleBtn);
    await waitFor(() => {
      expect(openSpy).toHaveBeenCalled();
      expect(String(openSpy.mock.calls[0]?.[0] ?? '').startsWith('https://accounts.google.com/')).toBe(
        true
      );
    });

    await waitFor(
      () => {
        expect(screen.getByTestId('gmail-oauth-status').textContent).toMatch(/Connected/i);
      },
      { timeout: 2500 }
    );

    // Now test Cancel teardown calling accounts.gmail.oauthStatus({ sessionId, cancel: true }) (BUG-6)
    rpcSpy.mockImplementation(async (method, params) => {
      if (method === 'accounts.gmail.startOAuth') {
        return {
          sessionId: 'sess-cancel-1',
          status: 'waitingBrowser',
          authUrl: 'https://accounts.google.com/o/oauth2/v2/auth?state=sess-cancel-1',
          clientConfigured: true,
          error: null,
        };
      }
      if (method === 'accounts.gmail.oauthStatus') {
        return {
          sessionId: 'sess-cancel-1',
          status: (params as { cancel?: boolean })?.cancel ? 'cancelled' : 'waitingBrowser',
          authUrl: null,
          email: null,
          account: null,
          error: null,
          clientConfigured: true,
          nativeEmails: [],
          gogInstalled: false,
        };
      }
      return {};
    });

    fireEvent.click(within(googleCard).getByRole('button', { name: /Continue with Google/i }));
    const cancelBtn = await screen.findByRole('button', { name: 'Cancel' });
    fireEvent.click(cancelBtn);

    await waitFor(() => {
      expect(rpcSpy).toHaveBeenCalledWith('accounts.gmail.oauthStatus', {
        sessionId: 'sess-cancel-1',
        cancel: true,
      });
    });

    // Now test needsClientConfig -> surfaces JSON import UI
    rpcSpy.mockImplementation(async (method) => {
      if (method === 'accounts.gmail.startOAuth') {
        return {
          sessionId: null,
          status: 'needsClientConfig',
          authUrl: null,
          clientConfigured: false,
          error: 'No Google OAuth client configured.',
        };
      }
      if (method === 'accounts.gmail.importOAuthClient') {
        return { imported: true, clientId: 'test.apps.googleusercontent.com', clientConfigured: true };
      }
      return {};
    });

    fireEvent.click(within(googleCard).getByRole('button', { name: /Continue with Google/i }));
    const importBox = await screen.findByTestId('gmail-oauth-client-import');
    expect(within(importBox).getByRole('button', { name: /Choose Google OAuth JSON/i })).toBeTruthy();

    fireEvent.click(within(importBox).getByRole('button', { name: 'Paste JSON instead' }));
    fireEvent.change(within(importBox).getByLabelText('Google OAuth client JSON'), {
      target: { value: '{"installed":{"client_id":"demo.apps.googleusercontent.com"}}' },
    });
    fireEvent.click(within(importBox).getByRole('button', { name: 'Import JSON' }));

    await waitFor(() => {
      expect(rpcSpy).toHaveBeenCalledWith('accounts.gmail.importOAuthClient', {
        json: '{"installed":{"client_id":"demo.apps.googleusercontent.com"}}',
      });
    });
  });

  it('preserves collapsible legacy gog.exe CLI disclosure and setup guide when gog.exe is missing', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const origList = client.accounts.list.bind(client.accounts);

    vi.spyOn(client.accounts, 'list').mockImplementation(async () => {
      const res = await origList();
      return {
        ...res,
        gmailReadiness: {
          gogInstalled: false,
          credentialsConfigured: false,
          nativeOAuthConfigured: true,
          nativeEmails: ['studio@woozy.example'],
          message: null,
        } as typeof res.gmailReadiness,
      };
    });

    renderAccountsPanel(client);

    // Primary flow is STILL Continue with Google (no forced gog.exe!)
    expect(await screen.findByRole('button', { name: /Continue with Google/i })).toBeTruthy();

    // Expand collapsible Legacy gog.exe disclosure to inspect setup guide
    const disclosure = screen.getByTestId('gmail-legacy-gog-disclosure');
    fireEvent.click(within(disclosure).getByRole('button', { name: /Legacy gog\.exe CLI/i }));

    const setupGuide = await screen.findByTestId('gmail-setup-guide');
    expect(within(setupGuide).getByText(/winget install/i)).toBeTruthy();
  });

  it('runs the Outlook / Microsoft 365 Device Code flow with 22px code, devicelogin button, and live polling', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    let resolvePoll!: (value: unknown) => void;

    vi.spyOn(client.accounts, 'outlookDeviceStart').mockResolvedValue({
      sessionId: 'sess-demo-1',
      userCode: 'WOOZ-9876',
      verificationUrl: 'https://microsoft.com/devicelogin',
      expiresAt: new Date(Date.now() + 900_000).toISOString(),
      intervalSeconds: 0.5,
      message: 'Enter WOOZ-9876 at microsoft.com/devicelogin',
    });
    vi.spyOn(client.accounts, 'outlookDevicePoll').mockImplementation(
      () =>
        new Promise((resolve) => {
          resolvePoll = resolve as (value: unknown) => void;
        })
    );

    renderAccountsPanel(client);
    await screen.findByTestId('account-row-studio@woozy.example');

    fireEvent.click(screen.getByRole('radio', { name: 'Outlook' }));

    const changeRegBtn = screen.queryByRole('button', { name: 'Change' });
    if (changeRegBtn) fireEvent.click(changeRegBtn);

    fireEvent.change(screen.getByLabelText('Application (client) ID'), {
      target: { value: '11111111-2222-3333-4444-555555555555' },
    });
    fireEvent.click(screen.getByRole('radio', { name: 'One organisation' }));
    expect(screen.getByLabelText("Organisation's domain")).toBeTruthy();

    fireEvent.click(screen.getByRole('radio', { name: 'Work or school' }));
    fireEvent.click(screen.getByRole('button', { name: 'Sign in to Outlook' }));

    const codeEl = await screen.findByTestId('outlook-user-code');
    expect(codeEl.textContent).toBe('WOOZ-9876');
    expect(codeEl.style.fontSize).toBe('22px');
    expect(
      screen.getByRole('button', { name: /Open microsoft\.com\/devicelogin/i })
    ).toBeTruthy();

    await waitFor(
      () => {
        expect(typeof resolvePoll).toBe('function');
      },
      { timeout: 2000 }
    );

    resolvePoll({
      status: 'completed',
      intervalSeconds: 5,
      account: {
        id: 'ethan@contoso.com',
        email: 'ethan@contoso.com',
        kind: 'outlook',
        label: 'Contoso',
        colorIndex: 3,
      },
    });

    await waitFor(() => {
      expect(screen.getByText(/Added ethan@contoso\.com/i)).toBeTruthy();
    });
  });

  it('auto-detects IMAP presets, enforces TLS/STARTTLS only (zero plaintext), requires guessed-server confirmation, and clears password after add', async () => {
    renderAccountsPanel();
    await screen.findByTestId('account-row-studio@woozy.example');

    fireEvent.click(screen.getByRole('radio', { name: 'Other (IMAP)' }));

    const emailInput = screen.getByLabelText('Email');
    const passwordInput = screen.getByLabelText('App password') as HTMLInputElement;

    fireEvent.change(emailInput, { target: { value: 'someone@gmail.com' } });
    expect(screen.getByText(/Pick Gmail or Outlook above/i)).toBeTruthy();

    fireEvent.change(emailInput, { target: { value: 'ethan@icloud.com' } });
    expect(screen.getByText(/iCloud settings filled in/i)).toBeTruthy();
    expect(screen.getByRole('button', { name: /Open account\.apple\.com/i })).toBeTruthy();

    fireEvent.click(screen.getByRole('button', { name: /Server settings/i }));
    const advancedPanel = screen.getByTestId('imap-advanced-panel');
    expect(within(advancedPanel).getAllByRole('radio')).toHaveLength(4);
    expect(within(advancedPanel).getAllByRole('radio', { name: 'SSL/TLS' })).toHaveLength(2);
    expect(within(advancedPanel).getAllByRole('radio', { name: 'STARTTLS' })).toHaveLength(2);
    expect(
      within(advancedPanel).getByText(/Plain text and unverified certificates are refused/i)
    ).toBeTruthy();

    fireEvent.change(emailInput, { target: { value: 'hello@example.org' } });
    fireEvent.change(passwordInput, { target: { value: 'abcd-efgh-ijkl' } });
    fireEvent.click(screen.getByRole('button', { name: 'Test connection' }));

    const guessConfirm = screen.getByTestId('imap-guess-confirm');
    fireEvent.click(within(guessConfirm).getByRole('button', { name: /Yes, use these servers/i }));

    fireEvent.click(screen.getByRole('button', { name: 'Test connection' }));
    await waitFor(() => {
      expect(screen.getByTestId('imap-status-message').textContent).toMatch(/connected|verified|ready|worked/i);
    });

    fireEvent.click(screen.getByRole('button', { name: 'Add account' }));
    await waitFor(() => {
      expect(screen.getByTestId('account-row-hello@example.org')).toBeTruthy();
    });
    expect(passwordInput.value).toBe('');
  });

  it('rejects Web OAuth JSON and secret-less JSON in demo import fallback and keeps JSON picker visible on import failure', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    await expect(
      rpcGmailImportOAuthClient(
        client,
        '{"web":{"client_id":"123.apps.googleusercontent.com","client_secret":"sec"}}'
      )
    ).rejects.toThrow(/Desktop app/i);
    await expect(
      rpcGmailImportOAuthClient(client, '{"installed":{"client_id":"123.apps.googleusercontent.com"}}')
    ).rejects.toThrow(/client_secret/i);

    const origRpc = client.rpc.bind(client);
    vi.spyOn(client, 'rpc').mockImplementation(async (method, params) => {
      if (method === 'accounts.gmail.startOAuth') {
        return {
          sessionId: null,
          status: 'needsClientConfig',
          authUrl: null,
          clientConfigured: false,
          error: 'No Google OAuth client configured.',
        };
      }
      if (method === 'accounts.gmail.importOAuthClient') {
        throw new Error('This is a Web application OAuth client JSON. Create a Desktop app client instead.');
      }
      return origRpc(method, params);
    });

    renderAccountsPanel(client);
    const googleCard = await screen.findByTestId('gmail-native-oauth-card');
    fireEvent.click(within(googleCard).getByRole('button', { name: /Continue with Google/i }));

    const importBox = await screen.findByTestId('gmail-oauth-client-import');
    fireEvent.click(within(importBox).getByRole('button', { name: 'Paste JSON instead' }));
    fireEvent.change(within(importBox).getByLabelText('Google OAuth client JSON'), {
      target: { value: '{"web":{"client_id":"bad.apps.googleusercontent.com","client_secret":"s"}}' },
    });
    fireEvent.click(within(importBox).getByRole('button', { name: 'Import JSON' }));

    await waitFor(() => {
      expect(screen.getByTestId('gmail-oauth-status').textContent).toMatch(/Desktop app/i);
    });
    // Picker remains mounted so the user can retry immediately.
    expect(screen.getByTestId('gmail-oauth-client-import')).toBeTruthy();
  });

  it('cancels in-flight startOAuth if Cancel is clicked before RPC resolves', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const openExternal = vi.fn().mockResolvedValue({ ok: true });
    const focusMain = vi.fn().mockResolvedValue(undefined);
    (window as unknown as { woozy?: unknown }).woozy = {
      openExternal,
      windowControls: { focusMain },
    };

    let resolveStart!: (val: unknown) => void;
    const cancelCalls: unknown[] = [];
    const origRpc = client.rpc.bind(client);
    vi.spyOn(client, 'rpc').mockImplementation(async (method, params) => {
      if (method === 'accounts.gmail.startOAuth') {
        return new Promise((resolve) => {
          resolveStart = resolve;
        });
      }
      if (method === 'accounts.gmail.oauthStatus') {
        if ((params as { cancel?: boolean } | undefined)?.cancel) {
          cancelCalls.push(params);
          return { sessionId: (params as { sessionId?: string }).sessionId, status: 'cancelled' };
        }
        return { sessionId: 's-late', status: 'waitingBrowser', authUrl: null };
      }
      return origRpc(method, params);
    });

    renderAccountsPanel(client);
    const googleCard = await screen.findByTestId('gmail-native-oauth-card');
    fireEvent.click(within(googleCard).getByRole('button', { name: /Continue with Google/i }));
    fireEvent.click(within(googleCard).getByRole('button', { name: 'Cancel' }));

    // Resolve startOAuth AFTER Cancel was clicked -> must cancel returned session and NEVER open browser.
    resolveStart({
      sessionId: 's-late',
      status: 'waitingBrowser',
      authUrl: 'https://accounts.google.com/o/oauth2/v2/auth?state=s-late',
      clientConfigured: true,
      error: null,
    });

    await waitFor(() => {
      expect(cancelCalls).toContainEqual({ sessionId: 's-late', cancel: true });
    });
    expect(openExternal).not.toHaveBeenCalled();
  });

  it('polls handleReconnectGoogle through waitingBrowser -> exchangingToken -> completed, refocuses window, and refreshes calendar', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const openExternal = vi.fn().mockResolvedValue({ ok: true });
    const focusMain = vi.fn().mockResolvedValue(undefined);
    (window as unknown as { woozy?: unknown }).woozy = {
      openExternal,
      windowControls: { focusMain },
    };

    const origList = client.accounts.list.bind(client.accounts);
    vi.spyOn(client.accounts, 'list').mockImplementation(async () => {
      const res = await origList();
      return {
        ...res,
        accounts: res.accounts.map((entry) =>
          entry.account.id === 'studio@woozy.example'
            ? { ...entry, error: 'Google sign-in expired' }
            : entry
        ),
      };
    });

    const calRefreshSpy = vi.spyOn(client.calendar, 'refresh');
    let pollCount = 0;
    const origRpc = client.rpc.bind(client);
    vi.spyOn(client, 'rpc').mockImplementation(async (method, params) => {
      if (method === 'accounts.gmail.startOAuth') {
        return {
          sessionId: 'reconn-1',
          status: 'pending',
          authUrl: null,
          clientConfigured: true,
          error: null,
        };
      }
      if (method === 'accounts.gmail.oauthStatus' && (params as { sessionId?: string })?.sessionId === 'reconn-1') {
        pollCount += 1;
        if (pollCount === 1) {
          return {
            sessionId: 'reconn-1',
            status: 'waitingBrowser',
            authUrl: 'https://accounts.google.com/o/oauth2/v2/auth?state=reconn-1',
            email: null,
            account: null,
            error: null,
            clientConfigured: true,
            nativeEmails: ['studio@woozy.example'],
            gogInstalled: false,
          };
        }
        return {
          sessionId: 'reconn-1',
          status: 'completed',
          authUrl: 'https://accounts.google.com/o/oauth2/v2/auth?state=reconn-1',
          email: 'studio@woozy.example',
          account: null,
          error: null,
          clientConfigured: true,
          nativeEmails: ['studio@woozy.example'],
          gogInstalled: false,
        };
      }
      return origRpc(method, params);
    });

    renderAccountsPanel(client);
    const gmailRow = await screen.findByTestId('account-row-studio@woozy.example');
    fireEvent.click(within(gmailRow).getByRole('button', { name: 'Sign in again' }));

    await waitFor(
      () => {
        expect(pollCount).toBeGreaterThanOrEqual(2);
        expect(openExternal).toHaveBeenCalledTimes(1);
        expect(focusMain).toHaveBeenCalled();
        expect(calRefreshSpy).toHaveBeenCalled();
      },
      { timeout: 4000 }
    );
  });
});
