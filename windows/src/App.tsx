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
import type { BridgeClient } from './bridge/client';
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

  // Hydrate ThemeProvider from live Swift bridge settings once if localStorage has no saved theme yet.
  const hydratedThemeRef = useRef(false);
  const hydratedColoursRef = useRef(false);
  useEffect(() => {
    if (hydratedThemeRef.current || app.isBootstrapping) return;
    hydratedThemeRef.current = true;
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

  // Hydrate per-theme custom colours from bridge once the target themeId is active (UX-020).
  useEffect(() => {
    if (hydratedColoursRef.current || app.isBootstrapping) return;
    if (app.bridgeMode !== 'electron') {
      hydratedColoursRef.current = true;
      return;
    }
    const targetTheme = app.appearance.theme || themeId;
    if (themeId !== targetTheme && !hasLocalThemeOverride()) return;
    hydratedColoursRef.current = true;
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
  // Respects child listeners (`event.defaultPrevented`) and delegates screen-local single-key actions to active screens.
  useEffect(() => {
    if (typeof window === 'undefined') return;

    const onKeyDown = (event: KeyboardEvent): void => {
      if (event.defaultPrevented) return;

      // Support Ctrl chords universally (Windows primary + tests) and Cmd chords on macOS previews.
      const effectivePlatform =
        event.ctrlKey && !event.metaKey
          ? 'windows'
          : event.metaKey && !event.ctrlKey && platform === 'macos'
            ? 'macos'
            : platform;

      const ctx: ShortcutDispatchContext = {
        platform: effectivePlatform,
        activePlace: app.activePlace,
        setupOpen: app.ftueOpen,
        linkWarningOpen: app.linkWarning !== null,
        settingsOpen: app.settingsOpen,
        accountsModalOpen: app.accountsModalOpen,
        shortcutsOpen: app.shortcutsOpen,
        commandBarOpen: app.commandBarOpen,
        composeOpen: app.composeOpen,
        openThreadKey: app.openThreadKey,
        hasMailCursor: app.selectedMailKey !== null,
        activeReadingPane: app.activeReadingPane,
        calendarFormOpen: Boolean(app.eventForm?.open),
        calendarEventSelected: app.selectedEventId !== null,
        hasUndoableToast: app.hasUndoableToast,
      };

      const action = resolveShortcutAction(event, ctx);
      if (!action) return;

      switch (action.type) {
        case 'dismissLinkWarning':
          event.preventDefault();
          app.setLinkWarning(null);
          break;

        case 'closeSettings':
          event.preventDefault();
          app.closeSettings();
          break;

        case 'closeAccountsModal':
          event.preventDefault();
          app.setAccountsModalOpen(false);
          break;

        case 'toggleShortcuts':
          event.preventDefault();
          app.toggleShortcuts();
          break;

        case 'closeShortcuts':
          event.preventDefault();
          app.setShortcutsOpen(false);
          break;

        case 'toggleCommandBar':
          event.preventDefault();
          app.toggleCommandBar();
          break;

        case 'closeCommandBar':
          event.preventDefault();
          app.setCommandBarOpen(false);
          break;

        case 'openSettings':
          event.preventDefault();
          app.openSettings();
          break;

        case 'switchPlace':
          if (action.place === 'home' && !app.uiSettings.homeShown && app.activePlace !== 'home') break;
          if (action.place === 'calendar' && !app.preferences.showsCalendar) break;
          if (action.place === 'tasks' && !app.preferences.showsTasks) break;
          event.preventDefault();
          app.setActivePlace(action.place);
          break;

        case 'newEmail':
          event.preventDefault();
          app.openCompose();
          break;

        case 'newEvent':
          if (!app.preferences.showsCalendar) break;
          event.preventDefault();
          app.setActivePlace('calendar');
          app.openNewEventForm();
          break;

        case 'refreshActive':
          event.preventDefault();
          void app.refreshActivePlace();
          break;

        case 'undoToast':
          event.preventDefault();
          app.undoNewestToast();
          break;

        case 'contextFind':
          event.preventDefault();
          if (app.activePlace === 'mail') {
            app.setSearchOpen(true);
            setTimeout(() => {
              focusFirstMatchingInput([
                '[data-testid="inbox-search-input"]',
                'input[aria-label*="Search" i]',
                'input[type="search"]',
              ]);
            }, 0);
          } else if (app.activePlace === 'tasks') {
            const focused = focusFirstMatchingInput([
              '[data-testid="projects-search-input"]',
              'input[aria-label*="Find a project" i]',
              'input[placeholder*="Find" i]',
            ]);
            if (!focused) app.setCommandBarOpen(true);
          } else {
            app.setCommandBarOpen(true);
          }
          break;

        case 'printEmail': {
          event.preventDefault();
          const openRow =
            app.openThreadDetail?.row ??
            (app.openThreadKey
              ? app.mailRows.find((r) => r.id === app.openThreadKey) ??
                app.snoozedRows.find((r) => r.id === app.openThreadKey) ??
                app.archivedRows.find((r) => r.id === app.openThreadKey) ??
                null
              : null);
          if (openRow) {
            const plain =
              app.plainTextByThread[openRow.id] ?? app.preferences.plainTextFirst;
            const allowWeb =
              !plain &&
              (app.preferences.remoteImages === 'load' ||
                Boolean(app.remoteImagesLoadedByThread[openRow.id]));
            const messagesHtml =
              app.openThreadDetail?.row.id === openRow.id
                ? app.openThreadDetail.messagesHtml
                : {};
            const html = buildPrintableEmailHtml(openRow, messagesHtml, {
              plainText: plain,
              showQuotedByMsgId: getShownQuotedMessageIds(),
              allowWebPictures: allowWeb,
              is24Hour: is24HourClock(app.preferences),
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
          void app.closeCompose(false);
          break;

        case 'sendActiveDraft':
        case 'toggleSendLater':
          event.preventDefault();
          window.dispatchEvent(
            new CustomEvent('woozy:compose-shortcut', { detail: { action: action.type } })
          );
          break;

        case 'tasksEscape':
          if (app.selectedStepId !== null) {
            event.preventDefault();
            app.selectStep(null);
          }
          break;

        default:
          // Screen-local navigation & item actions are handled by HomeScreen, MailScreen, and CalendarScreen.
          break;
      }
    };

    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [app, platform]);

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
        onComplete={() => void app.completeFtue()}
      />
      <CommandBar platform={platform} onRestartFtue={() => app.openFtue(true)} />
      <ShortcutsSheet platform={platform} />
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
