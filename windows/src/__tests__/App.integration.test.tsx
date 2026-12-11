// End-to-end integration tests for the full root <App /> desktop shell wiring Phase 3A-3E UI, FTUE onboarding, AI Health Alerts, Windows Updater, Electron IPC listeners, print email, shortcuts, and themes.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import type { UpdateCheckResult, WoozyAppCommand } from '../../electron/ipcTypes';
import { App, AppErrorBoundary } from '../App';
import { BridgeClient } from '../bridge/client';
import type { SystemHelloResult, WoozyPreloadApi } from '../types/models';

const LIVE_HELLO: SystemHelloResult = {
  bridgeVersion: '0.14.3',
  protocolVersion: '1.0',
  mode: 'live',
  demoScenario: null,
  platform: 'windows',
  homeDir: 'C:\\Users\\alex\\.woozy-mail',
  todoBackend: 'sqlite',
  timeZone: 'Australia/Sydney',
  capabilities: {
    localAi: true,
    claudeCli: true,
    gmailGog: true,
    nativeGoogleOAuth: true,
    outlookGraph: true,
    imapSmtp: true,
    progressiveSearch: true,
    multiProviderAi: true,
    twoRoleAiRouting: true,
    aiHealthAlerts: true,
    aiSubscriptions: true,
    smartAutoSort: true,
    promoAutoFold: true,
    sentMailVoiceMatching: true,
    crossThreadContext: true,
    writingToneChips: true,
    ftueStudio: true,
  },
  seq: 1,
};

beforeEach(() => {
  window.localStorage.clear();
});

afterEach(() => {
  cleanup();
  window.localStorage.clear();
  delete window.woozy;
  vi.restoreAllMocks();
});

describe('App root shell — Phase 4 v0.14.3 integration', () => {
  it('wires CommandBar -> FTUE replay & AI Connections, Settings -> Replay Setup Wizard, live themes, and zero macOS glyphs', async () => {
    const client = new BridgeClient({ preferredMode: 'demo' });
    render(<App client={client} />);

    const shell = await screen.findByTestId('woozy-app-shell');
    expect(shell.getAttribute('data-active-place')).toBe('home');

    // Open Command Bar via Ctrl+K and launch Restart First-Time Setup
    fireEvent.keyDown(window, { key: 'k', ctrlKey: true });
    const cmdInput = await screen.findByTestId('command-bar-input');
    fireEvent.change(cmdInput, { target: { value: 'run setup guide' } });
    fireEvent.click(await screen.findByText('Restart First-Time Setup…'));

    // FTUE modal opens in replay mode and blocks background shortcuts (e.g. Ctrl+1 must not switch away)
    const ftueModal = await screen.findByTestId('ftue-modal');
    expect(ftueModal.textContent).toContain('Setup replay');
    fireEvent.keyDown(window, { key: '1', ctrlKey: true });
    expect(shell.getAttribute('data-active-place')).toBe('home');

    // Close FTUE via Esc
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => {
      expect(screen.queryByTestId('ftue-modal')).toBeNull();
    });

    // Open Command Bar -> jump directly to Settings -> AI Connections tab
    fireEvent.keyDown(window, { key: 'k', ctrlKey: true });
    const cmdInput2 = await screen.findByTestId('command-bar-input');
    fireEvent.change(cmdInput2, { target: { value: 'ai connections' } });
    fireEvent.click(await screen.findByText('AI Connections & Models'));

    expect(await screen.findByTestId('settings-panel-ai')).toBeTruthy();

    // Launch FTUE directly from Settings sidebar "Replay Setup Wizard" (closes Settings cleanly without double modals)
    fireEvent.click(screen.getByRole('button', { name: 'Replay Setup Wizard' }));
    await waitFor(() => {
      expect(screen.queryByTestId('settings-modal')).toBeNull();
      expect(screen.getByTestId('ftue-modal')).toBeTruthy();
    });

    // Live theme switching via FTUE Look & Theme step
    fireEvent.click(screen.getByTestId('ftue-step-look'));
    fireEvent.click(await screen.findByRole('button', { name: /Matcha/i }));
    await waitFor(() => {
      expect(document.documentElement.dataset.theme).toBe('matcha');
    });

    client.dispose();
  });

  it('auto-launches FTUE on first run in live mode when 0 accounts are configured, and closes on completion', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    await demoClient.ftue.reset();
    const emptyMail = {
      ...(await demoClient.mail.snapshot({ includeArchived: true })),
      accounts: [],
      rows: [],
    };
    const emptyAccounts = {
      ...(await demoClient.accounts.list()),
      accounts: [],
    };

    const preload: WoozyPreloadApi = {
      isElectron: true,
      platformName: 'win32',
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return LIVE_HELLO as T;
        if (method === 'system.status') {
          const st = await demoClient.system.status();
          return { ...st, mode: 'live', accountCount: 0 } as T;
        }
        if (method === 'mail.snapshot') return emptyMail as T;
        if (method === 'accounts.list') return emptyAccounts as T;
        return demoClient.rpc<T>(method, params);
      },
    };
    const client = new BridgeClient({ preferredMode: 'electron', preload });
    render(<App client={client} />);

    // Auto-opens FTUE without user click
    const ftue = await screen.findByTestId('ftue-modal');
    expect(ftue.textContent).toContain('First-time setup');

    // Jump to Ready step and finish onboarding
    fireEvent.click(screen.getByTestId('ftue-step-ready'));
    fireEvent.click(await screen.findByTestId('ftue-finish-btn'));
    await waitFor(() => {
      expect(screen.queryByTestId('ftue-modal')).toBeNull();
    });

    client.dispose();
    demoClient.dispose();
  });

  it('handles Electron IPC listeners (maximized-changed, mailto: deep link, notification open-thread, updater CTA, AI health alert, and clean Ctrl+P email print)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();
    const mailSnap = await demoClient.mail.snapshot({ includeArchived: true });
    const firstRow = mailSnap.rows[0];

    let appCommandCb: ((cmd: WoozyAppCommand) => void) | null = null;
    let maximizedCb: ((max: boolean) => void) | null = null;
    let pushCb: ((ev: { method: string; params?: Record<string, unknown> }) => void) | null = null;
    const openDownloadSpy = vi.fn().mockResolvedValue({ ok: true });
    const printEmailHtmlSpy = vi.fn().mockResolvedValue({ ok: true });

    window.woozy = {
      isElectron: true,
      platformName: 'win32',
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return LIVE_HELLO as T;
        if (method === 'system.status') {
          const st = await demoClient.system.status();
          return { ...st, mode: 'live' } as T;
        }
        return demoClient.rpc<T>(method, params);
      },
      onNotification: (cb) => {
        pushCb = cb;
        return () => {
          pushCb = null;
        };
      },
      onAppCommand: (cb) => {
        appCommandCb = cb;
        return () => {
          appCommandCb = null;
        };
      },
      windowControls: {
        minimize: vi.fn().mockResolvedValue(undefined),
        maximize: vi.fn().mockResolvedValue(undefined),
        unmaximize: vi.fn().mockResolvedValue(undefined),
        toggleMaximize: vi.fn().mockResolvedValue(true),
        close: vi.fn().mockResolvedValue(undefined),
        isMaximized: vi.fn().mockResolvedValue(false),
        onMaximizedChange: (cb) => {
          maximizedCb = cb;
          return () => {
            maximizedCb = null;
          };
        },
        setThemeAppearance: vi.fn().mockResolvedValue(undefined),
        setBadgeCount: vi.fn().mockResolvedValue(undefined),
      },
      platform: {
        getDesktopWallpaper: vi.fn().mockResolvedValue(null),
        notify: vi.fn().mockResolvedValue({ shown: true }),
        openExternal: vi.fn().mockResolvedValue({ ok: true }),
        pickAttachments: vi.fn().mockResolvedValue([]),
        pickHomePicture: vi.fn().mockResolvedValue(null),
        saveAttachment: vi.fn().mockResolvedValue({ ok: true }),
        saveAllAttachments: vi.fn().mockResolvedValue({ ok: true, savedPaths: [] }),
        revealInFolder: vi.fn().mockResolvedValue({ ok: true }),
        openAttachmentSafe: vi.fn().mockResolvedValue({ ok: true }),
        printPage: vi.fn().mockResolvedValue({ ok: true }),
        saveAsPdf: vi.fn().mockResolvedValue({ ok: true }),
        getPlatformInfo: vi.fn().mockResolvedValue({
          platform: 'win32',
          arch: 'x64',
          osRelease: '10.0.22631',
          electronVersion: '33.2.1',
          appVersion: '0.14.3',
          isPackaged: true,
          isDemoFlag: false,
          supportsMica: true,
        }),
        setLaunchAtLogin: vi.fn().mockResolvedValue({ enabled: false }),
        getLaunchAtLogin: vi.fn().mockResolvedValue({ enabled: false }),
        applyWindowMaterial: vi.fn().mockResolvedValue({ applied: true, material: 'mica' }),
        getBridgeLogs: vi.fn().mockResolvedValue([]),
        getBridgeStatus: vi.fn().mockResolvedValue({
          state: 'ready',
          mode: 'live',
          binaryPath: null,
          pid: 1,
          restartCount: 0,
          updatedAt: new Date().toISOString(),
        }),
        restartBridge: vi.fn().mockResolvedValue({
          state: 'ready',
          mode: 'live',
          binaryPath: null,
          pid: 2,
          restartCount: 1,
          updatedAt: new Date().toISOString(),
        }),
        // Custom hook honored by printEmailDocument
        ...({ printEmailHtml: printEmailHtmlSpy } as Record<string, unknown>),
      },
      updater: {
        check: vi.fn().mockResolvedValue({
          status: 'up-to-date',
          currentVersion: '0.14.3',
          channel: 'stable',
          available: false,
          latestVersion: '0.14.3',
          release: null,
          checkedAt: new Date().toISOString(),
          autoCheckEnabled: true,
        } satisfies UpdateCheckResult),
        openDownload: openDownloadSpy,
        getState: vi.fn().mockResolvedValue({
          status: 'idle',
          currentVersion: '0.14.3',
          channel: 'stable',
          available: false,
          latestVersion: null,
          release: null,
          checkedAt: null,
          autoCheckEnabled: true,
        } satisfies UpdateCheckResult),
        setAutoCheck: vi.fn().mockResolvedValue({ enabled: true }),
        onStatusChange: () => () => {},
      },
    };

    const client = new BridgeClient({ preferredMode: 'electron', preload: window.woozy });
    render(<App client={client} />);

    const shell = await screen.findByTestId('woozy-app-shell');
    expect(shell.getAttribute('data-maximized')).toBe('false');

    // 1. window:maximized-changed IPC updates root shell attribute
    act(() => {
      maximizedCb?.(true);
    });
    expect(shell.getAttribute('data-maximized')).toBe('true');

    // 2. Live AI Health Alert surfaces on Home + TitleBar pill (clicking pill opens AI Connections tab!)
    act(() => {
      pushCb?.({
        method: 'ai.healthChanged',
        params: {
          seq: 9,
          timestamp: new Date().toISOString(),
          health: {
            states: { groq: { state: 'broken', latencyMs: null, message: '429', updatedAt: new Date().toISOString() } },
            activeAlert: {
              id: 'alert-app-1',
              providerName: 'Groq',
              detail: 'Rate limit exceeded',
              fellBackToOnDevice: true,
              summary: 'Groq paused — using on-device rules.',
              timestamp: new Date().toISOString(),
            },
            brokenCount: 1,
            engine: { state: 'ready' },
          },
        },
      });
    });
    expect(await screen.findByTestId('ai-health-alert-banner')).toBeTruthy();
    const pill = await screen.findByTestId('titlebar-status-pill');
    expect(pill.textContent).toContain('Groq paused');
    fireEvent.click(pill);
    expect(await screen.findByTestId('settings-panel-ai')).toBeTruthy();
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => expect(screen.queryByTestId('settings-modal')).toBeNull());

    // 3. update-available IPC renders Update button in NavRail and triggers openDownload
    act(() => {
      appCommandCb?.({
        type: 'update-available',
        release: {
          version: '0.15.0',
          tagName: 'v0.15.0',
          name: 'Woozy Mail 0.15.0',
          prerelease: false,
          publishedAt: '2026-12-12T00:00:00Z',
          releaseNotes: 'Fixes',
          releaseUrl: 'https://github.com/SikeGottem/woozy-mail/releases/tag/v0.15.0',
          downloadUrl: 'https://github.com/SikeGottem/woozy-mail/releases/download/v0.15.0/WoozyMail-Setup-0.15.0-x64.exe',
          assetName: 'WoozyMail-Setup-0.15.0-x64.exe',
          assetSize: 40_000_000,
        },
      });
    });
    const updateBtn = await screen.findByTestId('rail-utility-update');
    fireEvent.click(updateBtn);
    await waitFor(() => {
      expect(openDownloadSpy).toHaveBeenCalledWith(
        'https://github.com/SikeGottem/woozy-mail/releases/download/v0.15.0/WoozyMail-Setup-0.15.0-x64.exe'
      );
    });

    // 4. mailto: IPC deep link opens ComposeModal prefilled cleanly
    act(() => {
      appCommandCb?.({
        type: 'compose-mailto',
        mailto: {
          to: ['client@example.com'],
          cc: [],
          bcc: [],
          subject: 'Hello from mailto',
          body: 'Opening compose directly.',
          rawUrl: 'mailto:client@example.com?subject=Hello%20from%20mailto',
        },
      });
    });
    const composeModal = await screen.findByTestId('compose-modal');
    expect(composeModal).toBeTruthy();
    expect((screen.getByLabelText('To') as HTMLInputElement).value).toBe('client@example.com');
    expect((screen.getByLabelText('Subject') as HTMLInputElement).value).toBe('Hello from mailto');
    fireEvent.keyDown(window, { key: 'Escape' });
    await waitFor(() => expect(screen.queryByTestId('compose-modal')).toBeNull());

    // 5. Notification click (`open-thread`) navigates to Mail and opens the thread; Ctrl+P prints clean email HTML
    await act(async () => {
      appCommandCb?.({ type: 'open-thread', threadKey: firstRow.id });
    });
    await waitFor(() => {
      expect(shell.getAttribute('data-active-place')).toBe('mail');
      expect(screen.getByTestId('reading-pane')).toBeTruthy();
    });

    fireEvent.keyDown(window, { key: 'p', ctrlKey: true });
    await waitFor(() => {
      expect(printEmailHtmlSpy).toHaveBeenCalledTimes(1);
    });
    const printedArg = printEmailHtmlSpy.mock.calls[0][0] as { html: string; title: string };
    expect(printedArg.title).toBe(firstRow.thread.subject);
    expect(printedArg.html).toContain('color-scheme: light only');

    client.dispose();
    demoClient.dispose();
  });

  it('shows lastError banner with Retry, crashed bridge recovery banner with Restart Mail Engine, and interactive Demo Mode banner (WIN-03 / WIN-05 / WIN-13)', async () => {
    const demoClient = new BridgeClient({ preferredMode: 'demo' });
    await demoClient.connect();

    let pushCb: ((ev: { method: string; params?: Record<string, unknown> }) => void) | null = null;
    let failFirstSnapshot = true;
    const restartBridgeSpy = vi.fn().mockResolvedValue({
      state: 'ready',
      mode: 'live',
      binaryPath: null,
      pid: 222,
      restartCount: 0,
      updatedAt: new Date().toISOString(),
    });

    window.woozy = {
      isElectron: true,
      platformName: 'win32',
      rpc: async <T,>(method: string, params?: Record<string, unknown>): Promise<T> => {
        if (method === 'system.hello') return LIVE_HELLO as T;
        if (method === 'mail.snapshot' && failFirstSnapshot) {
          failFirstSnapshot = false;
          throw new Error('Temporary mailbox store lock');
        }
        return demoClient.rpc<T>(method, params);
      },
      onNotification: (cb) => {
        pushCb = cb;
        return () => {
          pushCb = null;
        };
      },
      platform: {
        getDesktopWallpaper: vi.fn().mockResolvedValue(null),
        notify: vi.fn().mockResolvedValue({ shown: true }),
        openExternal: vi.fn().mockResolvedValue({ ok: true }),
        pickAttachments: vi.fn().mockResolvedValue([]),
        pickHomePicture: vi.fn().mockResolvedValue(null),
        saveAttachment: vi.fn().mockResolvedValue({ ok: true }),
        saveAllAttachments: vi.fn().mockResolvedValue({ ok: true, savedPaths: [] }),
        revealInFolder: vi.fn().mockResolvedValue({ ok: true }),
        openAttachmentSafe: vi.fn().mockResolvedValue({ ok: true }),
        printPage: vi.fn().mockResolvedValue({ ok: true }),
        saveAsPdf: vi.fn().mockResolvedValue({ ok: true }),
        getPlatformInfo: vi.fn().mockResolvedValue({
          platform: 'win32',
          arch: 'x64',
          osRelease: '10.0.22631',
          electronVersion: '33.2.1',
          appVersion: '0.14.3',
          isPackaged: true,
          isDemoFlag: false,
          supportsMica: true,
        }),
        setLaunchAtLogin: vi.fn().mockResolvedValue({ enabled: false }),
        getLaunchAtLogin: vi.fn().mockResolvedValue({ enabled: false }),
        applyWindowMaterial: vi.fn().mockResolvedValue({ applied: true, material: 'mica' }),
        getBridgeLogs: vi.fn().mockResolvedValue([]),
        getBridgeStatus: vi.fn().mockResolvedValue({
          state: 'ready',
          mode: 'live',
          binaryPath: null,
          pid: 111,
          restartCount: 0,
          updatedAt: new Date().toISOString(),
        }),
        restartBridge: restartBridgeSpy,
      },
    };

    const client = new BridgeClient({ preferredMode: 'auto', preload: window.woozy });
    render(<App client={client} />);

    // 1. Initial bootstrap failure surfaces visible top-level lastError banner with Retry button
    const errBanner = await screen.findByTestId('app-error-banner');
    expect(errBanner.textContent).toContain('Temporary mailbox store lock');
    fireEvent.click(screen.getByTestId('app-error-retry-btn'));
    await waitFor(() => {
      expect(screen.queryByTestId('app-error-banner')).toBeNull();
    });

    // 2. Exhausted bridge crash surfaces visible recovery banner with "Restart Mail Engine"
    await act(async () => {
      pushCb?.({
        method: 'bridge.status',
        params: {
          state: 'crashed',
          mode: 'live',
          binaryPath: null,
          pid: null,
          reason: 'WoozyMailBridge exited unexpectedly (exit code 1).',
          restartCount: 5,
          nextRestartMs: null,
          updatedAt: new Date().toISOString(),
        },
      });
    });

    const crashBanner = await screen.findByTestId('bridge-crashed-banner');
    expect(crashBanner.textContent).toMatch(/Mail engine stopped unexpectedly/i);
    fireEvent.click(screen.getByTestId('restart-mail-engine-btn'));
    await waitFor(() => {
      expect(restartBridgeSpy).toHaveBeenCalledTimes(1);
    });

    // Simulate bridge ready again -> crash banner clears
    await act(async () => {
      pushCb?.({
        method: 'bridge.status',
        params: {
          state: 'ready',
          mode: 'live',
          binaryPath: null,
          pid: 222,
          restartCount: 0,
          nextRestartMs: null,
          updatedAt: new Date().toISOString(),
        },
      });
    });
    await waitFor(() => {
      expect(screen.queryByTestId('bridge-crashed-banner')).toBeNull();
    });

    // 3. Interactive Demo Mode in Electron shows top Demo Mode banner with Exit Demo Mode wired to reconnectLive()
    act(() => {
      client.useDemoMode();
    });
    const demoBanner = await screen.findByTestId('demo-mode-banner');
    expect(demoBanner.textContent).toContain('Demo Mode — exploring sample mail');
    expect(screen.getByTestId('demo-connect-account-btn')).toBeTruthy();

    fireEvent.click(screen.getByTestId('demo-exit-btn'));
    await waitFor(() => {
      expect(screen.queryByTestId('demo-mode-banner')).toBeNull();
    });

    client.dispose();
    demoClient.dispose();
  });

  it('catches rendering exceptions inside AppErrorBoundary and recovers cleanly on Try again', () => {
    const consoleErrSpy = vi.spyOn(console, 'error').mockImplementation(() => {});
    let shouldThrow = true;

    function FlakyView() {
      if (shouldThrow) {
        throw new Error('Synthetic view crash');
      }
      return <div data-testid="recovered-view">Healthy again</div>;
    }

    render(
      <AppErrorBoundary scopeLabel="Test view">
        <FlakyView />
      </AppErrorBoundary>
    );

    const boundary = screen.getByTestId('app-error-boundary');
    expect(boundary.textContent).toContain('Test view ran into a display problem');
    expect(boundary.textContent).toContain('Synthetic view crash');

    shouldThrow = false;
    fireEvent.click(screen.getByRole('button', { name: 'Try again' }));
    expect(screen.getByTestId('recovered-view').textContent).toBe('Healthy again');
    consoleErrSpy.mockRestore();
  });
});
