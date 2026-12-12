// Root desktop application shell for Woozy Mail (Windows): ErrorBoundary, ThemeProvider + AppProvider wiring, TitleBar, NavRail, active place screen, modals, ToastStack, and global keyboard router.
import React, {
  Component,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ErrorInfo,
  type ReactNode,
} from 'react';
import type { BridgeClient, BridgeConnectionMode } from './bridge/client';
import { ToastStack, type ToastItem as UiToastItem } from './components/ui';
import { MailAccountsModal } from './screens/accounts';
import { CalendarScreen } from './screens/calendar';
import { CommandBar, ShortcutsSheet } from './screens/command';
import { ComposeModal, ReplyPane } from './screens/compose';
import { FTUEModal } from './screens/ftue';
import { HomeScreen, type HomeBackdropPicture } from './screens/home';
import { MailScreen } from './screens/mail';
import { getShownQuotedMessageIds } from './screens/mail/EmailHtmlFrame';
import { is24HourClock } from './screens/mail/mailHelpers';
import { buildPrintableEmailHtml, printEmailDocument } from './screens/mail/printEmail';
import { SettingsModal } from './screens/settings';
import { NavRail, TitleBar } from './screens/shell';
import { TasksScreen } from './screens/tasks';
import { AppProvider, useApp } from './state';
import {
  ROOT_LAYOUT,
  SPACE,
  STORAGE_KEYS,
  ThemeProvider,
  useTheme,
} from './theme';
import './theme/global.css';
import type { AppPlace, InboxRow } from './types/models';
import { WIDE_ROOM_BREAKPOINT } from './utils/paneMath';
import {
  detectShortcutPlatform,
  resolveShortcutAction,
  type ShortcutDispatchContext,
} from './utils/shortcuts';

const HOME_PICTURE_DATA_KEY = 'woozy.homePicture.dataUrl';

// ---------------------------------------------------------------------------
// ErrorBoundary (never white-screens the desktop window)
// ---------------------------------------------------------------------------

export interface AppErrorBoundaryProps {
  readonly children: ReactNode;
  readonly scopeLabel?: string;
}

interface AppErrorBoundaryState {
  readonly hasError: boolean;
  readonly message: string;
}

export class AppErrorBoundary extends Component<
  AppErrorBoundaryProps,
  AppErrorBoundaryState
> {
  public constructor(props: AppErrorBoundaryProps) {
    super(props);
    this.state = { hasError: false, message: '' };
  }

  public static getDerivedStateFromError(error: unknown): AppErrorBoundaryState {
    const raw = error instanceof Error ? error.message : String(error ?? '');
    // Keep error text short and safe; never expose raw stack traces or credentials.
    const message = raw.trim().slice(0, 240) || 'An unexpected rendering error occurred.';
    return { hasError: true, message };
  }

  public componentDidCatch(error: Error, info: ErrorInfo): void {
    // Log error name/component stack only for local diagnostics.
    if (typeof console !== 'undefined' && typeof console.error === 'function') {
      console.error(
        `[WoozyMail ErrorBoundary] ${error.name}: ${error.message}`,
        info.componentStack
      );
    }
  }

  private handleRetry = (): void => {
    this.setState({ hasError: false, message: '' });
  };

  private handleReload = (): void => {
    if (typeof window !== 'undefined' && typeof window.location?.reload === 'function') {
      window.location.reload();
    }
  };

  public render(): ReactNode {
    if (!this.state.hasError) {
      return this.props.children;
    }

    const scope = this.props.scopeLabel ?? 'Woozy Mail';

    return (
      <div
        role="alert"
        data-testid="app-error-boundary"
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          width: '100%',
          height: '100%',
          padding: SPACE.xl,
          backgroundColor: 'var(--ink-ground-bg, #F0F0F4)',
          color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
          fontFamily:
            'var(--font-family, "Segoe UI Variable Text", "Segoe UI", system-ui, sans-serif)',
        }}
      >
        <div
          style={{
            width: 'min(440px, 100%)',
            padding: SPACE.xl,
            borderRadius: 'var(--radius-modal, 24px)',
            backgroundColor: 'var(--ink-paper, #FFFFFF)',
            border: '1px solid var(--ink-rule, rgba(0, 0, 0, 0.12))',
            boxShadow:
              'var(--shadow-floating, 0px 6px 36px 0px rgba(0, 0, 0, 0.16))',
            display: 'flex',
            flexDirection: 'column',
            gap: SPACE.m,
          }}
        >
          <h1
            style={{
              margin: 0,
              fontSize: 18,
              fontWeight: 700,
              lineHeight: 1.3,
              color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
            }}
          >
            {scope} ran into a display problem
          </h1>
          <p
            style={{
              margin: 0,
              fontSize: 14,
              lineHeight: 1.45,
              color: 'var(--ink-secondary, rgba(0, 0, 0, 0.72))',
            }}
          >
            Your mail, calendar, and tasks are untouched. Try recovering this view or reload the window.
          </p>
          {this.state.message && (
            <div
              style={{
                padding: `${SPACE.s}px ${SPACE.m}px`,
                borderRadius: 'var(--radius-control, 10px)',
                backgroundColor: 'var(--ink-card, rgba(0, 0, 0, 0.05))',
                fontSize: 12,
                lineHeight: 1.4,
                color: 'var(--ink-secondary, rgba(0, 0, 0, 0.72))',
                wordBreak: 'break-word',
              }}
            >
              {this.state.message}
            </div>
          )}
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, marginTop: SPACE.xs }}>
            <button
              type="button"
              onClick={this.handleRetry}
              style={{
                height: 36,
                padding: `0 ${SPACE.l}px`,
                borderRadius: 'var(--radius-control, 10px)',
                border: 'none',
                backgroundColor: 'var(--ink-accent, #0058D0)',
                color: 'var(--ink-on-accent, #FFFFFF)',
                fontSize: 14,
                fontWeight: 600,
                cursor: 'pointer',
              }}
            >
              Try again
            </button>
            <button
              type="button"
              onClick={this.handleReload}
              style={{
                height: 36,
                padding: `0 ${SPACE.l}px`,
                borderRadius: 'var(--radius-control, 10px)',
                border: '1px solid var(--ink-rule, rgba(0, 0, 0, 0.12))',
                backgroundColor: 'var(--ink-button-fill, rgba(0, 0, 0, 0.06))',
                color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
                fontSize: 14,
                fontWeight: 500,
                cursor: 'pointer',
              }}
            >
              Reload window
            </button>
          </div>
        </div>
      </div>
    );
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

function readStoredHomePicture(): HomeBackdropPicture | null {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return null;
    const dataUrl = window.localStorage.getItem(HOME_PICTURE_DATA_KEY);
    return dataUrl ? { dataUrl } : null;
  } catch {
    return null;
  }
}

function hasLocalThemeOverride(): boolean {
  try {
    if (typeof window === 'undefined' || !window.localStorage) return false;
    return window.localStorage.getItem(STORAGE_KEYS.theme) !== null;
  } catch {
    return false;
  }
}

function focusFirstMatchingInput(selectors: readonly string[]): boolean {
  if (typeof document === 'undefined') return false;
  for (const selector of selectors) {
    const el = document.querySelector<HTMLElement>(selector);
    if (el && typeof el.focus === 'function') {
      el.focus();
      if (el instanceof HTMLInputElement) {
        el.select();
      }
      return true;
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// Main Application Shell (inside ThemeProvider + AppProvider)
// ---------------------------------------------------------------------------

interface AppShellProps {
  readonly initialPlace?: AppPlace;
}

function AppShell({ initialPlace }: AppShellProps): React.ReactElement {
  const app = useApp();
  const { themeId, setThemeId, setCustomAccent, updateLook, setThemeColour } = useTheme();
  const platform = useMemo(() => detectShortcutPlatform(), []);

  // Optional initialPlace override (e.g. for tests/embedded previews)
  const initialPlaceAppliedRef = useRef(false);
  useEffect(() => {
    if (initialPlace && !initialPlaceAppliedRef.current) {
      initialPlaceAppliedRef.current = true;
      app.setActivePlace(initialPlace);
    }
  }, [initialPlace, app]);

  // Hydrate ThemeProvider from live Swift bridge settings once per bridgeMode if localStorage has no saved theme yet.
  const hydratedThemeModeRef = useRef<BridgeConnectionMode | null>(null);
  const hydratedColoursModeRef = useRef<BridgeConnectionMode | null>(null);
  useEffect(() => {
    if (app.isBootstrapping || hydratedThemeModeRef.current === app.bridgeMode) return;
    hydratedThemeModeRef.current = app.bridgeMode;
    if (app.bridgeMode !== 'electron' || hasLocalThemeOverride()) return;

    if (app.appearance.theme) {
      setThemeId(app.appearance.theme);
    }
    if (app.appearance.accent !== undefined) {
      setCustomAccent(app.appearance.accent);
    }
    updateLook({
      appearance: app.preferences.appearance,
      font: app.preferences.font,
      textSize: app.preferences.textSize,
      corners: app.preferences.corners,
      surface: app.preferences.surface,
      selection: app.preferences.selection,
      depth: app.preferences.depth,
      dividers: app.preferences.dividers,
      increaseContrast: app.preferences.increaseContrast,
    });
  }, [
    app.isBootstrapping,
    app.bridgeMode,
    app.appearance,
    app.preferences,
    setThemeId,
    setCustomAccent,
    updateLook,
  ]);

  // Hydrate per-theme custom colours from bridge once per bridgeMode when the target themeId is active (UX-020).
  useEffect(() => {
    if (app.isBootstrapping || hydratedColoursModeRef.current === app.bridgeMode) return;
    if (app.bridgeMode !== 'electron') {
      hydratedColoursModeRef.current = app.bridgeMode;
      return;
    }
    const targetTheme = app.appearance.theme || themeId;
    if (themeId !== targetTheme && !hasLocalThemeOverride()) return;
    hydratedColoursModeRef.current = app.bridgeMode;
    try {
      if (typeof window !== 'undefined' && window.localStorage?.getItem(STORAGE_KEYS.themeColours) !== null) {
        return;
      }
    } catch {
      // Ignore storage access errors
    }
    const coloursMap = app.appearance.themeColours;
    if (!coloursMap || Object.keys(coloursMap).length === 0) return;

    const roles = ['background', 'panels', 'text', 'accent'] as const;
    for (const dark of [false, true]) {
      const key = dark ? `${themeId}.dark` : themeId;
      const entry = coloursMap[key];
      if (!entry) continue;
      for (const role of roles) {
        const hex = entry[role];
        if (typeof hex === 'string' && hex.trim().length > 0) {
          setThemeColour(role, hex, dark);
        }
      }
    }
  }, [app.isBootstrapping, app.bridgeMode, app.appearance, themeId, setThemeColour]);

  // Track window width for compact <760px layout and TitleBar Today Strip awareness.
  const [windowWidth, setWindowWidth] = useState<number>(() =>
    typeof window !== 'undefined' && window.innerWidth > 0 ? window.innerWidth : 1360
  );

  useEffect(() => {
    if (typeof window === 'undefined') return;
    const onResize = (): void => {
      if (window.innerWidth > 0) setWindowWidth(window.innerWidth);
    };
    window.addEventListener('resize', onResize);
    return () => window.removeEventListener('resize', onResize);
  }, []);

  const isCompact = windowWidth < ROOT_LAYOUT.compactBreakpoint;
  const roomWidth = isCompact ? windowWidth : Math.max(360, windowWidth - 68);
  const todayStripVisible =
    app.activePlace === 'mail' &&
    !isCompact &&
    roomWidth >= WIDE_ROOM_BREAKPOINT &&
    app.preferences.todayBesideMail;

  // Custom Home backdrop picture synced live with Settings › Appearance.
  const [homePicture, setHomePicture] = useState<HomeBackdropPicture | null>(() =>
    readStoredHomePicture()
  );

  useEffect(() => {
    if (typeof window === 'undefined') return;
    const onPictureEvent = (event: Event): void => {
      const detail = (event as CustomEvent<{ dataUrl?: string } | null>).detail;
      if (detail && typeof detail.dataUrl === 'string' && detail.dataUrl.length > 0) {
        setHomePicture({ dataUrl: detail.dataUrl });
      } else {
        setHomePicture(null);
      }
    };
    const onStorage = (event: StorageEvent): void => {
      if (event.key === HOME_PICTURE_DATA_KEY) {
        setHomePicture(event.newValue ? { dataUrl: event.newValue } : null);
      }
    };
    window.addEventListener('woozy:home-picture-changed', onPictureEvent);
    window.addEventListener('storage', onStorage);
    return () => {
      window.removeEventListener('woozy:home-picture-changed', onPictureEvent);
      window.removeEventListener('storage', onStorage);
    };
  }, []);

  // Global keyboard handler (Ctrl+0..3, Ctrl+K, Ctrl+,, Ctrl+N, Ctrl+Shift+N, Ctrl+F, Ctrl+R, Ctrl+Z, Ctrl+P, ?, Esc).
  // Ref-backed so the window listener is not torn down and re-attached on every state update (WIN-09).
  const appRef = useRef(app);
  appRef.current = app;

  useEffect(() => {
    if (typeof window === 'undefined') return;

    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.defaultPrevented) return;
      const cur = appRef.current;

      // Support Ctrl chords universally (Windows primary + tests) and Cmd chords on macOS previews.
      const effectivePlatform =
        event.ctrlKey && !event.metaKey
          ? 'windows'
          : event.metaKey && !event.ctrlKey && platform === 'macos'
            ? 'macos'
            : platform;

      const ctx: ShortcutDispatchContext = {
        platform: effectivePlatform,
        activePlace: cur.activePlace,
        setupOpen: cur.ftueOpen,
        linkWarningOpen: cur.linkWarning !== null,
        settingsOpen: cur.settingsOpen,
        accountsModalOpen: cur.accountsModalOpen,
        shortcutsOpen: cur.shortcutsOpen,
        commandBarOpen: cur.commandBarOpen,
        composeOpen: cur.composeOpen,
        openThreadKey: cur.openThreadKey,
        hasMailCursor: cur.selectedMailKey !== null,
        activeReadingPane: cur.activeReadingPane,
        calendarFormOpen: Boolean(cur.eventForm?.open),
        calendarEventSelected: cur.selectedEventId !== null,
        hasUndoableToast: cur.hasUndoableToast,
      };

      const action = resolveShortcutAction(event, ctx);
      if (!action) return;

      switch (action.type) {
        case 'dismissLinkWarning':
          event.preventDefault();
          cur.setLinkWarning(null);
          break;

        case 'closeSettings':
          event.preventDefault();
          cur.closeSettings();
          break;

        case 'closeAccountsModal':
          event.preventDefault();
          cur.setAccountsModalOpen(false);
          break;

        case 'toggleShortcuts':
          event.preventDefault();
          cur.toggleShortcuts();
          break;

        case 'closeShortcuts':
          event.preventDefault();
          cur.setShortcutsOpen(false);
          break;

        case 'toggleCommandBar':
          event.preventDefault();
          cur.toggleCommandBar();
          break;

        case 'closeCommandBar':
          event.preventDefault();
          cur.setCommandBarOpen(false);
          break;

        case 'openSettings':
          event.preventDefault();
          cur.openSettings();
          break;

        case 'switchPlace':
          if (action.place === 'home' && !cur.uiSettings.homeShown && cur.activePlace !== 'home') break;
          if (action.place === 'calendar' && !cur.preferences.showsCalendar) break;
          if (action.place === 'tasks' && !cur.preferences.showsTasks) break;
          event.preventDefault();
          cur.setActivePlace(action.place);
          break;

        case 'newEmail':
          event.preventDefault();
          cur.openCompose();
          break;

        case 'newEvent':
          if (!cur.preferences.showsCalendar) break;
          event.preventDefault();
          cur.setActivePlace('calendar');
          cur.openNewEventForm();
          break;

        case 'refreshActive':
          event.preventDefault();
          void cur.refreshActivePlace();
          break;

        case 'undoToast':
          event.preventDefault();
          cur.undoNewestToast();
          break;

        case 'contextFind':
          event.preventDefault();
          if (cur.activePlace === 'mail') {
            cur.setSearchOpen(true);
            setTimeout(() => {
              focusFirstMatchingInput([
                '[data-testid="inbox-search-input"]',
                'input[aria-label*="Search" i]',
                'input[type="search"]',
              ]);
            }, 0);
          } else if (cur.activePlace === 'tasks') {
            const focused = focusFirstMatchingInput([
              '[data-testid="projects-search-input"]',
              'input[aria-label*="Find a project" i]',
              'input[placeholder*="Find" i]',
            ]);
            if (!focused) cur.setCommandBarOpen(true);
          } else {
            cur.setCommandBarOpen(true);
          }
          break;

        case 'printEmail': {
          event.preventDefault();
          const openRow =
            cur.openThreadDetail?.row ??
            (cur.openThreadKey
              ? cur.mailRows.find((r) => r.id === cur.openThreadKey) ??
                cur.snoozedRows.find((r) => r.id === cur.openThreadKey) ??
                cur.archivedRows.find((r) => r.id === cur.openThreadKey) ??
                null
              : null);
          if (openRow) {
            const plain =
              cur.plainTextByThread[openRow.id] ?? cur.preferences.plainTextFirst;
            const allowWeb =
              !plain &&
              (cur.preferences.remoteImages === 'load' ||
                Boolean(cur.remoteImagesLoadedByThread[openRow.id]));
            const messagesHtml =
              cur.openThreadDetail?.row.id === openRow.id
                ? cur.openThreadDetail.messagesHtml
                : {};
            const html = buildPrintableEmailHtml(openRow, messagesHtml, {
              plainText: plain,
              showQuotedByMsgId: getShownQuotedMessageIds(),
              allowWebPictures: allowWeb,
              is24Hour: is24HourClock(cur.preferences),
            });
            void printEmailDocument(html, openRow.thread.subject);
            break;
          }
          const winPrint = window.woozy?.windowControls?.print;
          const plat = window.woozy?.platform;
          if (typeof winPrint === 'function') {
            void winPrint().catch(() => {});
          } else if (plat && typeof plat === 'object' && typeof plat.printPage === 'function') {
            void plat.printPage().catch(() => {});
          } else if (typeof window.print === 'function') {
            window.print();
          }
          break;
        }

        case 'closeCompose':
          event.preventDefault();
          void cur.closeCompose(false);
          break;

        case 'sendActiveDraft':
        case 'toggleSendLater':
          event.preventDefault();
          window.dispatchEvent(
            new CustomEvent('woozy:compose-shortcut', { detail: { action: action.type } })
          );
          break;

        case 'tasksEscape':
          if (cur.selectedStepId !== null) {
            event.preventDefault();
            cur.selectStep(null);
          }
          break;

        default:
          // Screen-local navigation & item actions are handled by HomeScreen, MailScreen, and CalendarScreen.
          break;
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [platform]);

  // Wire full rich ReplyPane into MailScreen's ReadingPane slot.
  const renderDraftPane = useCallback(
    (row: InboxRow): React.ReactNode => (
      <ReplyPane row={row} aiHealthAlert={app.aiHealthAlert} />
    ),
    [app.aiHealthAlert]
  );

  const handleReplayFtue = useCallback(() => {
    app.closeSettings();
    app.openFtue(true);
  }, [app]);

  const handleInstallUpdate = useCallback(() => {
    void app.openUpdateDownload();
  }, [app]);

  const navAiHealthState: 'healthy' | 'warning' | 'error' = app.aiHealthAlert
    ? app.aiHealthAlert.fellBackToOnDevice === false
      ? 'error'
      : 'warning'
    : app.brokenAiCount > 0 || app.engineStatus.state === 'failing'
      ? 'error'
      : app.engineStatus.state === 'signedOut'
        ? 'warning'
        : 'healthy';

  const ftueNeedsAttention =
    !app.isBootstrapping &&
    app.status.mode === 'live' &&
    (app.accounts.length === 0 || !app.ftueCompleted);

  // Adapt AppContext toasts (oldest -> newest order, since ToastStack reverses newest on top).
  const uiToasts: UiToastItem[] = useMemo(
    () =>
      app.visibleToasts
        .slice()
        .reverse()
        .map((t) => ({
          id: String(t.id),
          text: t.text,
          action: t.action,
          extra: t.extra,
          countdownMs: t.countdown ? t.durationMs : undefined,
          onAction: t.action ? () => app.triggerToastAction(t.id) : undefined,
          onExtra: t.extra ? () => app.triggerToastExtra(t.id) : undefined,
        })),
    [app]
  );

  const renderActiveScreen = (): React.ReactElement => {
    switch (app.activePlace) {
      case 'home':
        return (
          <HomeScreen
            compact={isCompact}
            railed={!isCompact}
            customPicture={homePicture}
            aiHealthAlert={app.aiHealthAlert}
            onDismissAiHealthAlert={(id) => void app.dismissAiHealthAlert(id)}
            smartAutoSort={app.preferences.smartAutoSort ?? true}
            promoAutoFold={app.preferences.promoAutoFold ?? true}
          />
        );
      case 'mail':
        return (
          <MailScreen
            compact={isCompact}
            showToasts={false}
            renderDraftPane={renderDraftPane}
            aiHealthAlert={app.aiHealthAlert}
          />
        );
      case 'calendar':
        return <CalendarScreen />;
      case 'tasks':
        return <TasksScreen compact={isCompact} />;
    }
  };

  const isElectronRuntime =
    app.bridge.canReconnectLive ||
    Boolean(typeof window !== 'undefined' && window.woozy?.isElectron);
  const showDemoModeBanner = isElectronRuntime && app.bridgeMode === 'demo';
  const showBridgeCrashedBanner = Boolean(
    app.bridgeStatus?.state === 'crashed' && !app.bridgeStatus.nextRestartMs
  );
  const [restartingBridge, setRestartingBridge] = useState(false);

  const handleRestartBridge = useCallback(async () => {
    setRestartingBridge(true);
    try {
      const plat = typeof window !== 'undefined' ? window.woozy?.platform : undefined;
      if (plat && typeof plat === 'object' && typeof plat.restartBridge === 'function') {
        const restarted = await plat.restartBridge();
        if (restarted && (restarted.state === 'crashed' || restarted.state === 'fallback')) {
          throw new Error(
            restarted.reason ||
              (restarted.state === 'fallback'
                ? 'Mail engine binary is unavailable.'
                : 'Could not restart Mail Engine.')
          );
        }
      }
      await app.bridge.reconnectLive();
    } catch (err) {
      app.pushToast({
        text: err instanceof Error ? err.message : 'Could not restart Mail Engine.',
        tone: 'failed',
      });
    } finally {
      setRestartingBridge(false);
    }
  }, [app]);

  const handleExitDemoMode = useCallback(
    async (openAccountsAfter: boolean) => {
      try {
        await app.bridge.reconnectLive();
        if (openAccountsAfter) {
          app.setAccountsModalOpen(true);
        }
      } catch (err) {
        app.pushToast({
          text: err instanceof Error ? err.message : 'Could not reconnect to live mail engine.',
          tone: 'failed',
        });
      }
    },
    [app]
  );

  const hasModalOpen =
    app.ftueOpen ||
    app.settingsOpen ||
    app.accountsModalOpen ||
    app.shortcutsOpen ||
    app.commandBarOpen ||
    app.composeOpen ||
    app.linkWarning !== null;

  return (
    <div
      data-testid="woozy-app-shell"
      data-active-place={app.activePlace}
      data-maximized={app.isWindowMaximized ? 'true' : 'false'}
      className="woozy-window-ground woozy-crt-scanlines"
      style={{
        display: 'flex',
        flexDirection: 'column',
        width: '100vw',
        height: '100vh',
        overflow: 'hidden',
        position: 'relative',
      }}
    >
      {/* Top 36px frameless Windows titlebar */}
      <TitleBar
        compact={isCompact}
        todayStripVisible={todayStripVisible}
        updateVersion={app.updateAvailableVersion}
        onInstallUpdate={handleInstallUpdate}
        aiHealthAlert={app.aiHealthAlert}
        platform={platform}
      />

      {/* Interactive Demo Mode banner in Electron (FTUE-01 + WIN-03) */}
      {showDemoModeBanner && (
        <div
          role="status"
          data-testid="demo-mode-banner"
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            flexWrap: 'wrap',
            gap: SPACE.s,
            padding: `6px ${SPACE.l}px`,
            backgroundColor: 'var(--ink-selection, rgba(0, 88, 208, 0.12))',
            borderBottom: 'var(--ink-hairline, 1px) solid var(--ink-rule, rgba(0, 0, 0, 0.12))',
            color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
            fontSize: 12.5,
            flexShrink: 0,
          }}
        >
          <span style={{ fontWeight: 600 }}>Demo Mode — exploring sample mail</span>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
            <button
              type="button"
              data-testid="demo-connect-account-btn"
              onClick={() => void handleExitDemoMode(true)}
              style={{
                padding: '4px 10px',
                borderRadius: 'var(--radius-compact, 6px)',
                border: 'none',
                backgroundColor: 'var(--ink-accent, #0058D0)',
                color: 'var(--ink-on-accent, #FFFFFF)',
                fontSize: 12,
                fontWeight: 600,
                cursor: 'pointer',
              }}
            >
              Connect a real account
            </button>
            <button
              type="button"
              data-testid="demo-exit-btn"
              onClick={() => void handleExitDemoMode(false)}
              style={{
                padding: '4px 10px',
                borderRadius: 'var(--radius-compact, 6px)',
                border: '1px solid var(--ink-rule, rgba(0, 0, 0, 0.16))',
                backgroundColor: 'var(--ink-paper, #FFFFFF)',
                color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
                fontSize: 12,
                fontWeight: 500,
                cursor: 'pointer',
              }}
            >
              Exit Demo Mode
            </button>
          </div>
        </div>
      )}

      {/* Crashed Bridge recovery banner when automatic restarts are exhausted (WIN-05) */}
      {showBridgeCrashedBanner && (
        <div
          role="alert"
          data-testid="bridge-crashed-banner"
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            flexWrap: 'wrap',
            gap: SPACE.s,
            padding: `6px ${SPACE.l}px`,
            backgroundColor: 'rgba(185, 28, 28, 0.12)',
            borderBottom: '1px solid rgba(185, 28, 28, 0.35)',
            color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
            fontSize: 12.5,
            flexShrink: 0,
          }}
        >
          <span>
            <strong>Mail engine stopped unexpectedly.</strong>{' '}
            {app.bridgeStatus?.reason ? app.bridgeStatus.reason : 'Automatic restarts were exhausted.'}
          </span>
          <button
            type="button"
            data-testid="restart-mail-engine-btn"
            disabled={restartingBridge}
            onClick={() => void handleRestartBridge()}
            style={{
              padding: '4px 10px',
              borderRadius: 'var(--radius-compact, 6px)',
              border: 'none',
              backgroundColor: 'var(--ink-accent, #0058D0)',
              color: 'var(--ink-on-accent, #FFFFFF)',
              fontSize: 12,
              fontWeight: 600,
              cursor: restartingBridge ? 'wait' : 'pointer',
              opacity: restartingBridge ? 0.7 : 1,
            }}
          >
            {restartingBridge ? 'Restarting…' : 'Restart Mail Engine'}
          </button>
        </div>
      )}

      {/* Top-level bootstrap/sync error banner with Retry (WIN-13) */}
      {app.lastError && !showBridgeCrashedBanner && (
        <div
          role="alert"
          data-testid="app-error-banner"
          style={{
            display: 'flex',
            alignItems: 'center',
            justifyContent: 'space-between',
            flexWrap: 'wrap',
            gap: SPACE.s,
            padding: `6px ${SPACE.l}px`,
            backgroundColor: 'rgba(185, 28, 28, 0.1)',
            borderBottom: '1px solid rgba(185, 28, 28, 0.3)',
            color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
            fontSize: 12.5,
            flexShrink: 0,
          }}
        >
          <span>{app.lastError}</span>
          <button
            type="button"
            data-testid="app-error-retry-btn"
            onClick={() => void app.retryBootstrap()}
            style={{
              padding: '4px 10px',
              borderRadius: 'var(--radius-compact, 6px)',
              border: '1px solid var(--ink-rule, rgba(0, 0, 0, 0.2))',
              backgroundColor: 'var(--ink-paper, #FFFFFF)',
              color: 'var(--ink-primary, rgba(0, 0, 0, 0.92))',
              fontSize: 12,
              fontWeight: 600,
              cursor: 'pointer',
            }}
          >
            Retry
          </button>
        </div>
      )}

      {/* Main workspace row: optional 68px NavRail + active place viewport */}
      <div
        style={{
          display: 'flex',
          flexDirection: 'row',
          flex: 1,
          minWidth: 0,
          minHeight: 0,
          overflow: 'hidden',
          position: 'relative',
        }}
      >
        {!isCompact && (
          <NavRail
            updateVersion={app.updateAvailableVersion}
            onInstallUpdate={handleInstallUpdate}
            aiHealthState={navAiHealthState}
            ftueNeedsAttention={ftueNeedsAttention}
            platform={platform}
          />
        )}

        <div
          data-testid="woozy-stage"
          style={{
            position: 'relative',
            flex: 1,
            minWidth: 0,
            minHeight: 0,
            display: 'flex',
            overflow: 'hidden',
          }}
        >
          <AppErrorBoundary key={app.activePlace} scopeLabel="This view">
            {renderActiveScreen()}
          </AppErrorBoundary>

          {/* Global ToastStack for Mail, Calendar, and Tasks (HomeScreen anchors its own inside the Home panel). */}
          {app.activePlace !== 'home' && !hasModalOpen && (
            <ToastStack toasts={uiToasts} maxVisible={1} />
          )}
        </div>
      </div>

      {/* Application Overlays & Modals */}
      <ComposeModal compact={isCompact} aiHealthAlert={app.aiHealthAlert} />
      <SettingsModal onReplayFtue={handleReplayFtue} />
      <MailAccountsModal />
      <FTUEModal
        open={app.ftueOpen}
        replay={app.ftueReplay}
        onClose={app.closeFtue}
        onComplete={app.ftueReplay ? app.closeFtue : () => void app.completeFtue()}
      />
      <CommandBar platform={platform} onRestartFtue={() => app.openFtue(true)} />
      <ShortcutsSheet platform={platform} />

      {/* Modal-level ToastStack rendered above all modal backdrops (zIndex > 150) so FTUE/Settings/Accounts feedback is never hidden (FTUE-03). */}
      {hasModalOpen && (
        <ToastStack
          toasts={uiToasts}
          maxVisible={1}
          style={{ position: 'fixed', zIndex: 200 }}
        />
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Root App Export
// ---------------------------------------------------------------------------

export interface AppProps {
  readonly client?: BridgeClient;
  readonly initialPlace?: AppPlace;
}

export function App({ client, initialPlace }: AppProps = {}): React.ReactElement {
  const handleWindowAppearanceChange = useCallback((dark: boolean | null) => {
    const ctrl =
      typeof window !== 'undefined' ? window.woozy?.windowControls : undefined;
    if (ctrl?.setThemeAppearance) {
      const mode = dark === null ? 'system' : dark ? 'dark' : 'light';
      void ctrl.setThemeAppearance(mode).catch(() => {});
    }
  }, []);

  return (
    <AppErrorBoundary scopeLabel="Woozy Mail">
      <ThemeProvider
        persist
        injectRoot
        onWindowAppearanceChange={handleWindowAppearanceChange}
      >
        <AppProvider client={client}>
          <AppShell initialPlace={initialPlace} />
        </AppProvider>
      </ThemeProvider>
    </AppErrorBoundary>
  );
}

export default App;
