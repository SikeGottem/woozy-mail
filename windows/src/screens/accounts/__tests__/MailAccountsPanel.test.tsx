// Unit and integration tests for MailAccountsPanel: account rows, color dots, inline rename, kind-specific removal confirmation, Gmail gog.exe flow, Outlook Device Code flow, and IMAP/SMTP TLS-only setup.
import { afterEach, describe, expect, it, vi } from 'vitest';
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { BridgeClient } from '../../../bridge/client';
import { AppProvider } from '../../../state/AppContext';
import { ThemeProvider } from '../../../theme/ThemeProvider';
import { MailAccountsPanel } from '../index';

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

describe('MailAccountsPanel', () => {
  it('renders connected accounts with dot, label, kind, sync status, email, and 8 color dots', async () => {
    renderAccountsPanel();

    const gmailRow = await screen.findByTestId('account-row-studio@woozy.example');
    expect(within(gmailRow).getByText('Freelance')).toBeTruthy();
    expect(within(gmailRow).getByText('Gmail')).toBeTruthy();
    expect(within(gmailRow).getByText('Working')).toBeTruthy();
    expect(within(gmailRow).getByText('studio@woozy.example')).toBeTruthy();

    // 8 clickable 12px color dot swatches per active account row
    const colorRadios = within(gmailRow).getAllByRole('radio');
    expect(colorRadios).toHaveLength(8);

    // Outlook and IMAP accounts from demo store are also rendered
    expect(screen.getByTestId('account-row-student@northfield.example')).toBeTruthy();
    expect(screen.getByTestId('account-row-alex@fastmail.example')).toBeTruthy();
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

    // Pick a different color dot (swatch index 3)
    const colorRadios = within(gmailRow).getAllByRole('radio');
    fireEvent.click(colorRadios[3]);
    await waitFor(() => {
      expect(colorRadios[3].getAttribute('aria-checked')).toBe('true');
    });
  });

  it('shows kind-specific inline removal confirmations (Gmail hides + gog.exe hint; Outlook/IMAP Credential Manager warning)', async () => {
    renderAccountsPanel();

    // Gmail: hides rather than deleting gog credentials, shows gog.exe auth remove command
    const gmailRow = await screen.findByTestId('account-row-studio@woozy.example');
    fireEvent.click(within(gmailRow).getByRole('button', { name: 'Remove' }));

    const confirmBox = within(gmailRow).getByTestId('confirm-remove-studio@woozy.example');
    expect(within(confirmBox).getByText(/gog\.exe keeps its sign-in/i)).toBeTruthy();

    // Cancel with Keep first
    fireEvent.click(within(confirmBox).getByRole('button', { name: 'Keep' }));
    expect(within(gmailRow).queryByTestId('confirm-remove-studio@woozy.example')).toBeNull();

    // Confirm hide
    fireEvent.click(within(gmailRow).getByRole('button', { name: 'Remove' }));
    fireEvent.click(within(gmailRow).getByRole('button', { name: 'Hide it' }));

    await waitFor(() => {
      expect(within(gmailRow).getByText('Hidden')).toBeTruthy();
      expect(within(gmailRow).getByRole('button', { name: 'Show again' })).toBeTruthy();
      expect(screen.getByText(/gog\.exe auth remove 'studio@woozy\.example'/i)).toBeTruthy();
    });

    // Outlook: warns about Windows Credential Manager and removes permanently on confirm
    const outlookRow = screen.getByTestId('account-row-student@northfield.example');
    fireEvent.click(within(outlookRow).getByRole('button', { name: 'Remove' }));
    const outlookConfirm = within(outlookRow).getByTestId(
      'confirm-remove-student@northfield.example'
    );
    expect(within(outlookConfirm).getByText(/Windows Credential Manager/i)).toBeTruthy();
    fireEvent.click(within(outlookConfirm).getByRole('button', { name: 'Remove' }));

    await waitFor(() => {
      expect(screen.queryByTestId('account-row-student@northfield.example')).toBeNull();
    });
  });

  it('adds a Gmail account and surfaces Windows gog.exe setup guide when gog.exe is missing', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    const origList = client.accounts.list.bind(client.accounts);

    vi.spyOn(client.accounts, 'list').mockImplementation(async () => {
      const res = await origList();
      return {
        ...res,
        gmailReadiness: {
          gogInstalled: false,
          credentialsConfigured: false,
          message: null,
        },
      };
    });

    renderAccountsPanel(client);

    const setupGuide = await screen.findByTestId('gmail-setup-guide');
    expect(within(setupGuide).getAllByText(/gog\.exe/i).length).toBeGreaterThan(0);
    expect(within(setupGuide).getByText(/winget install/i)).toBeTruthy();

    cleanup();

    // Now test normal ready Gmail add flow
    renderAccountsPanel();
    await screen.findByTestId('account-row-studio@woozy.example');

    const emailField = screen.getByLabelText('Gmail address');
    fireEvent.change(emailField, { target: { value: 'work@gmail.com' } });
    fireEvent.click(screen.getByRole('button', { name: 'Add Gmail account' }));

    await waitFor(() => {
      expect(screen.getByTestId('account-row-work@gmail.com')).toBeTruthy();
    });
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

    // Switch Add an account tab to Outlook
    fireEvent.click(screen.getByRole('radio', { name: 'Outlook' }));

    // Open saved registration editor if already saved in demo store
    const changeRegBtn = screen.queryByRole('button', { name: 'Change' });
    if (changeRegBtn) fireEvent.click(changeRegBtn);

    const clientIdInput = screen.getByLabelText('Application (client) ID');
    fireEvent.change(clientIdInput, {
      target: { value: '11111111-2222-3333-4444-555555555555' },
    });

    // Check Tenant selector supports "One organisation" revealing tenant domain input
    fireEvent.click(screen.getByRole('radio', { name: 'One organisation' }));
    expect(screen.getByLabelText("Organisation's domain")).toBeTruthy();

    // Switch back to Work or school and launch Device Code flow
    fireEvent.click(screen.getByRole('radio', { name: 'Work or school' }));

    fireEvent.click(screen.getByRole('button', { name: 'Sign in to Outlook' }));

    // Displays large 22px monospace code + devicelogin button + live polling state
    const codeEl = await screen.findByTestId('outlook-user-code');
    expect(codeEl.textContent).toBe('WOOZ-9876');
    expect(codeEl.style.fontSize).toBe('22px');
    expect(
      screen.getByRole('button', { name: /Open microsoft\.com\/devicelogin/i })
    ).toBeTruthy();
    expect(screen.getByText(/Waiting for confirmation from Microsoft/i)).toBeTruthy();

    // Wait for first poll call and complete sign-in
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

    // Switch to Other (IMAP)
    fireEvent.click(screen.getByRole('radio', { name: 'Other (IMAP)' }));

    const emailInput = screen.getByLabelText('Email');
    const passwordInput = screen.getByLabelText('App password') as HTMLInputElement;

    // 1. OAuth-only domain refusal
    fireEvent.change(emailInput, { target: { value: 'someone@gmail.com' } });
    expect(screen.getByText(/Pick Gmail or Outlook above/i)).toBeTruthy();

    // 2. Auto-detects iCloud preset + helper link
    fireEvent.change(emailInput, { target: { value: 'ethan@icloud.com' } });
    expect(screen.getByText(/iCloud settings filled in/i)).toBeTruthy();
    expect(screen.getByRole('button', { name: /Open account\.apple\.com/i })).toBeTruthy();

    // 3. Open Advanced IMAP/SMTP settings and verify ONLY SSL/TLS & STARTTLS (zero plaintext option!)
    fireEvent.click(screen.getByRole('button', { name: /Server settings/i }));
    const advancedPanel = screen.getByTestId('imap-advanced-panel');
    const allSecurityRadios = within(advancedPanel).getAllByRole('radio');
    const tlsRadios = within(advancedPanel).getAllByRole('radio', { name: 'SSL/TLS' });
    const startTlsRadios = within(advancedPanel).getAllByRole('radio', { name: 'STARTTLS' });
    expect(allSecurityRadios).toHaveLength(4);
    expect(tlsRadios).toHaveLength(2);
    expect(startTlsRadios).toHaveLength(2);
    expect(
      within(advancedPanel).getByText(/Plain text and unverified certificates are refused/i)
    ).toBeTruthy();

    // 4. Unknown domain requires explicit guessed-server confirmation before testing/adding
    fireEvent.change(emailInput, { target: { value: 'hello@example.org' } });
    fireEvent.change(passwordInput, { target: { value: 'abcd-efgh-ijkl' } });
    fireEvent.click(screen.getByRole('button', { name: 'Test connection' }));

    const guessConfirm = screen.getByTestId('imap-guess-confirm');
    fireEvent.click(within(guessConfirm).getByRole('button', { name: /Yes, use these servers/i }));

    // Now Test connection succeeds and Add account succeeds & wipes password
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
});
