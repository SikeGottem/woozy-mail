// Frameless Windows custom titlebar (36px drag region, subtle brand mark, conditional status pill, compact <760px place switch + tasks trigger, and native-feeling Win11 caption controls).
import React, { useCallback, useEffect, useMemo, useState, type CSSProperties } from 'react';
import { Dot, Segmented, TextButton, type SegmentedOption } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ROOT_LAYOUT, SPACE, STROKE, type RGBA } from '../../theme/types';
import type { AppPlace } from '../../types/models';
import { formatShortcut, type ShortcutPlatform } from '../../utils/shortcuts';
import {
  AccountsGlyph,
  SearchGlyph,
  SettingsGlyph,
  TodoBarGlyph,
  WinCloseGlyph,
  WinMaximizeGlyph,
  WinMinimizeGlyph,
  WinRestoreGlyph,
  WoozyAppMark,
} from './shellChrome';

export const TITLE_BAR_HEIGHT = 36;
export const CAPTION_BUTTON_WIDTH = 46;
const STALE_SYNC_THRESHOLD_MS = 10 * 60 * 1000;

export interface TitleBarAiHealthAlert {
  readonly severity?: string;
  readonly title?: string;
  readonly detail?: string;
  readonly providerName?: string;
  readonly summary?: string;
  readonly fellBackToOnDevice?: boolean;
}

export interface TitleBarProps {
  /** True when window width is under 760px (hides NavRail and shows compact Segmented place switch). */
  readonly compact?: boolean;
  /** True when Mail's Today strip is currently shown beside the reading pane (suppresses redundant "N tasks" trigger). */
  readonly todayStripVisible?: boolean;
  /** Optional waiting app update version string (shown in compact mode where NavRail is hidden). */
  readonly updateVersion?: string | null;
  readonly onInstallUpdate?: () => void;
  /** Optional custom handler when the narrow "N tasks" trigger is clicked; defaults to switching to Tasks. */
  readonly onOpenTasks?: () => void;
  /** Optional provider-agnostic AI health alert override for the conditional status pill. */
  readonly aiHealthAlert?: TitleBarAiHealthAlert | null;
  /** Optional shortcut platform override (defaults to Windows `Ctrl`/`Alt` keycaps). */
  readonly platform?: ShortcutPlatform;
  readonly className?: string;
  readonly style?: CSSProperties;
}

export interface StatusPillInfo {
  readonly label: string;
  readonly tone: 'amber' | 'red' | 'note';
  readonly help: string;
  readonly actionKind?: 'accounts' | 'ai' | 'settings';
}

export function deriveStatusPill(args: {
  readonly isOffline: boolean;
  readonly mode: 'demo' | 'live' | 'fallback';
  readonly lastMailSync: string | null;
  readonly hasAccountErrors: boolean;
  readonly engineState: 'ready' | 'signedOut' | 'missing' | 'failing';
  readonly aiHealthAlert?: TitleBarAiHealthAlert | null;
  readonly nowMs: number;
}): StatusPillInfo | null {
  if (args.isOffline) {
    return {
      label: 'Offline',
      tone: 'amber',
      help: 'Offline. Showing cached mail until connection returns.',
    };
  }
  if (args.hasAccountErrors) {
    return {
      label: 'Sync issue',
      tone: 'red',
      help: 'One or more accounts failed to refresh. Click to review Mail Accounts.',
      actionKind: 'accounts',
    };
  }
  if (args.mode === 'demo' || args.mode === 'fallback') {
    return {
      label: 'Sample data',
      tone: args.mode === 'fallback' ? 'amber' : 'note',
      help:
        args.mode === 'fallback'
          ? 'Bridge unavailable — showing local sample mail, calendar, and tasks.'
          : 'Showing sample mail, calendar, and tasks.',
    };
  }
  if (args.aiHealthAlert) {
    const isError =
      args.aiHealthAlert.severity === 'error' ||
      args.aiHealthAlert.severity === 'critical' ||
      args.aiHealthAlert.fellBackToOnDevice === false;
    const providerLabel = args.aiHealthAlert.providerName?.trim();
    const label =
      args.aiHealthAlert.title?.trim() ||
      (providerLabel ? `${providerLabel} paused` : 'AI attention');
    const help =
      args.aiHealthAlert.summary?.trim() ||
      args.aiHealthAlert.detail?.trim() ||
      'AI provider needs attention. Plain mail still works normally.';
    return {
      label,
      tone: isError ? 'red' : 'amber',
      help,
      actionKind: 'ai',
    };
  }
  if (args.engineState === 'signedOut' || args.engineState === 'failing') {
    return {
      label: 'AI paused',
      tone: 'amber',
      help: 'AI provider is unavailable. Plain mail still works normally.',
      actionKind: 'ai',
    };
  }
  if (args.lastMailSync) {
    const syncedAt = Date.parse(args.lastMailSync);
    if (Number.isFinite(syncedAt) && args.nowMs - syncedAt > STALE_SYNC_THRESHOLD_MS) {
      return {
        label: 'Stale',
        tone: 'amber',
        help: 'Mail has not refreshed recently.',
      };
    }
  }
  return null;
}

type DragCss = CSSProperties & { WebkitAppRegion?: 'drag' | 'no-drag' };

interface CaptionButtonProps {
  readonly label: string;
  readonly kind: 'minimize' | 'maximize' | 'close';
  readonly onClick: () => void;
  readonly children: React.ReactNode;
}

function CaptionButton({ label, kind, onClick, children }: CaptionButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);
  const [pressed, setPressed] = useState(false);

  const isClose = kind === 'close';
  const bg = isClose
    ? pressed
      ? '#B22A1E'
      : hovering
        ? '#C42B1C'
        : 'transparent'
    : pressed
      ? rgbaToCss(ink.selection)
      : hovering
        ? rgbaToCss(ink.buttonFill)
        : 'transparent';

  const fg = isClose && (hovering || pressed)
    ? '#FFFFFF'
    : hovering
      ? rgbaToCss(ink.primary)
      : rgbaToCss(ink.secondary);

  const style: DragCss = {
    WebkitAppRegion: 'no-drag',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    width: CAPTION_BUTTON_WIDTH,
    height: TITLE_BAR_HEIGHT,
    padding: 0,
    border: 'none',
    borderRadius: 0,
    backgroundColor: bg,
    color: fg,
    cursor: 'default',
    flexShrink: 0,
    transition: 'background-color 110ms ease-out, color 110ms ease-out',
  };

  return (
    <button
      type="button"
      aria-label={label}
      title={label}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => {
        setHovering(false);
        setPressed(false);
      }}
      onMouseDown={() => setPressed(true)}
      onMouseUp={() => setPressed(false)}
      className="woozy-focusable"
      style={style}
    >
      {children}
    </button>
  );
}

interface CompactUtilityButtonProps {
  readonly testId: string;
  readonly label: string;
  readonly title: string;
  readonly active?: boolean;
  readonly statusDotColor?: RGBA | null;
  readonly onClick: () => void;
  readonly children: React.ReactNode;
}

function CompactUtilityButton({
  testId,
  label,
  title,
  active = false,
  statusDotColor = null,
  onClick,
  children,
}: CompactUtilityButtonProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const btnStyle: DragCss = {
    WebkitAppRegion: 'no-drag',
    position: 'relative',
    display: 'inline-flex',
    alignItems: 'center',
    justifyContent: 'center',
    width: 28,
    height: 28,
    padding: 0,
    border: 'none',
    borderRadius: ink.style.squareShapes ? 0 : ink.radius.compact,
    backgroundColor: active
      ? rgbaToCss(ink.selection)
      : hovering
        ? rgbaToCss(ink.hover)
        : 'transparent',
    color: rgbaToCss(active || hovering ? ink.primary : ink.secondary),
    cursor: 'pointer',
    flexShrink: 0,
    transition: 'background-color 110ms ease-out, color 110ms ease-out',
  };

  return (
    <button
      type="button"
      data-testid={testId}
      aria-label={label}
      title={title}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={btnStyle}
    >
      {children}
      {statusDotColor && (
        <span
          aria-hidden="true"
          style={{
            position: 'absolute',
            top: 4,
            right: 4,
            display: 'inline-flex',
            pointerEvents: 'none',
          }}
        >
          <Dot color={statusDotColor} size={6} />
        </span>
      )}
    </button>
  );
}

/**
 * Frameless 36px Windows titlebar:
 * - Left: subtle brand mark (or compact `<760px` Segmented place switch + narrow `"N tasks"` trigger)
 * - Middle: draggable region (`-webkit-app-region: drag`, double-click toggles maximize) + conditional status pill ONLY when offline/stale/demo/AI-issue
 * - Right: Windows 11 Minimize / Maximize-Restore / Close caption buttons (`-webkit-app-region: no-drag`)
 */
export function TitleBar({
  compact = false,
  todayStripVisible = false,
  updateVersion = null,
  onInstallUpdate,
  onOpenTasks,
  aiHealthAlert: propAiHealthAlert,
  platform = 'windows',
  className,
  style,
}: TitleBarProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const [isMaximized, setIsMaximized] = useState(false);
  const [nowMs, setNowMs] = useState(() => Date.now());

  // Sync window maximized state from Electron preload when running on desktop.
  useEffect(() => {
    const controls = typeof window !== 'undefined' ? window.woozy?.windowControls : undefined;
    if (!controls) return;
    let alive = true;
    void controls
      .isMaximized()
      .then((val) => {
        if (alive) setIsMaximized(Boolean(val));
      })
      .catch(() => {});
    const unsub = controls.onMaximizedChange?.((val) => {
      setIsMaximized(Boolean(val));
    });
    return () => {
      alive = false;
      unsub?.();
    };
  }, []);

  // Refresh clock once a minute so stale-sync status updates accurately without polling network.
  useEffect(() => {
    const id = setInterval(() => setNowMs(Date.now()), 60_000);
    return () => clearInterval(id);
  }, []);

  const handleMinimize = useCallback(() => {
    if (window.woozy?.windowControls?.minimize) {
      void window.woozy.windowControls.minimize();
    } else {
      void window.woozy?.windowControl?.('minimize');
    }
  }, []);

  const handleToggleMaximize = useCallback(() => {
    if (window.woozy?.windowControls?.toggleMaximize) {
      void window.woozy.windowControls
        .toggleMaximize()
        .then((next) => setIsMaximized(Boolean(next)))
        .catch(() => {});
    } else if (window.woozy?.windowControl) {
      void window.woozy.windowControl('maximize');
      setIsMaximized((prev) => !prev);
    } else {
      setIsMaximized((prev) => !prev);
    }
  }, []);

  const handleClose = useCallback(() => {
    if (window.woozy?.windowControls?.close) {
      void window.woozy.windowControls.close();
    } else {
      void window.woozy?.windowControl?.('close');
    }
  }, []);

  const placeOptions = useMemo<SegmentedOption<AppPlace>[]>(() => {
    const opts: SegmentedOption<AppPlace>[] = [];
    if (app.uiSettings.homeShown || app.activePlace === 'home') {
      opts.push({
        value: 'home',
        title: 'Home',
        help: `Home, ${formatShortcut('Mod+0', platform)}`,
      });
    }
    opts.push({
      value: 'mail',
      title: 'Mail',
      help:
        app.needsYouCount > 0
          ? `Mail: ${app.needsYouCount} ${app.needsYouCount === 1 ? 'person needs' : 'people need'} you, ${formatShortcut('Mod+1', platform)}`
          : `Mail, ${formatShortcut('Mod+1', platform)}`,
    });
    if (app.preferences.showsCalendar) {
      const calFailed = app.activePlace !== 'calendar' && Boolean(app.status?.calendar?.error);
      const calDraft = app.activePlace !== 'calendar' && Boolean(app.eventForm?.open);
      opts.push({
        value: 'calendar',
        title: 'Calendar',
        help: calFailed
          ? `Event not saved, ${formatShortcut('Mod+2', platform)}`
          : `Calendar, ${formatShortcut('Mod+2', platform)}`,
        dot: calFailed ? 'calendar error' : calDraft ? 'event in progress' : undefined,
        dotFailed: calFailed,
      });
    }
    if (app.preferences.showsTasks) {
      opts.push({
        value: 'tasks',
        title: 'Tasks',
        help: `Tasks, ${formatShortcut('Mod+3', platform)}`,
      });
    }
    return opts;
  }, [
    app.uiSettings.homeShown,
    app.needsYouCount,
    app.preferences.showsCalendar,
    app.preferences.showsTasks,
    app.activePlace,
    app.status?.calendar?.error,
    app.eventForm?.open,
    platform,
  ]);

  const openTodayTasksCount = useMemo(
    () => app.todayTasks.filter((t) => t.status !== 'done' && t.status !== 'skipped').length,
    [app.todayTasks]
  );

  // Per DESIGN.md:122 & RootView.swift:131: show "N tasks" ONLY when no task list is already on screen.
  const showNarrowTasksTrigger =
    app.preferences.showsTasks &&
    app.activePlace !== 'tasks' &&
    app.activePlace !== 'home' &&
    (app.activePlace === 'mail' ? !todayStripVisible : compact);

  const tasksTriggerLabel =
    openTodayTasksCount === 0
      ? 'Tasks'
      : openTodayTasksCount === 1
        ? '1 task'
        : `${openTodayTasksCount} tasks`;

  const appAiHealthAlert: TitleBarAiHealthAlert | null =
    propAiHealthAlert !== undefined
      ? propAiHealthAlert
      : app.aiHealthAlert ?? app.status?.aiHealthAlert ?? null;

  const hasAccountErrors = Object.keys(app.accountErrors ?? {}).length > 0;
  const hasAiAttention =
    Boolean(appAiHealthAlert) ||
    app.engineStatus?.state === 'signedOut' ||
    app.engineStatus?.state === 'failing';

  const statusPill = useMemo(
    () =>
      deriveStatusPill({
        isOffline: Boolean(app.status?.isOffline),
        mode: app.status?.mode ?? 'demo',
        lastMailSync: app.lastMailSync ?? app.status?.lastMailSync ?? null,
        hasAccountErrors,
        engineState: app.engineStatus?.state ?? 'ready',
        aiHealthAlert: appAiHealthAlert,
        nowMs,
      }),
    [
      app.status?.isOffline,
      app.status?.mode,
      app.status?.lastMailSync,
      app.lastMailSync,
      hasAccountErrors,
      app.engineStatus?.state,
      appAiHealthAlert,
      nowMs,
    ]
  );

  const handleStatusPillClick = useCallback(() => {
    if (!statusPill?.actionKind) return;
    if (statusPill.actionKind === 'accounts') {
      app.setAccountsModalOpen(true);
    } else if (statusPill.actionKind === 'ai') {
      app.openSettings('ai');
    } else {
      app.openSettings();
    }
  }, [app, statusPill?.actionKind]);

  const labelTypo = resolveRoleTypography(ink, 'small', 600, 'label');
  const pillDotColor: RGBA | null =
    statusPill?.tone === 'red'
      ? ink.red
      : statusPill?.tone === 'amber'
        ? ink.amber
        : null;

  const dragBarStyle: DragCss = {
    WebkitAppRegion: 'drag',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    columnGap: SPACE.s,
    height: compact ? 'auto' : TITLE_BAR_HEIGHT,
    minHeight: TITLE_BAR_HEIGHT,
    width: '100%',
    paddingLeft: compact ? SPACE.m : SPACE.m + 4,
    paddingRight: 0,
    backgroundColor: 'transparent',
    color: rgbaToCss(ink.primary),
    userSelect: 'none',
    flexShrink: 0,
    position: 'relative',
    zIndex: 30,
    ...style,
  };

  const noDragStyle: DragCss = {
    WebkitAppRegion: 'no-drag',
  };

  const handleOpenTasks = useCallback(() => {
    if (onOpenTasks) {
      onOpenTasks();
    } else {
      app.setActivePlace('tasks');
    }
  }, [onOpenTasks, app]);

  const handleToggleTodoBarCompact = useCallback(() => {
    const todoApi = typeof window !== 'undefined' ? window.woozy?.todoBar : undefined;
    if (todoApi?.toggle) {
      void todoApi.toggle().catch(() => {});
    } else {
      app.pushToast({
        text: 'To-Do Bar is available in the desktop app (Alt+Space).',
        tone: 'note',
      });
    }
  }, [app]);

  const pillStyle: DragCss = statusPill
    ? {
        ...noDragStyle,
        display: 'inline-flex',
        alignItems: 'center',
        gap: 6,
        height: HEIGHT.compact - 6,
        paddingLeft: SPACE.s,
        paddingRight: SPACE.s,
        marginLeft: compact ? 0 : SPACE.xs,
        maxWidth: '100%',
        borderRadius: ink.radius.compact === 0 ? 0 : 9999,
        backgroundColor:
          statusPill.tone === 'red'
            ? rgbaToCss(withAlpha(ink.red, ink.isDark ? 0.22 : 0.12))
            : statusPill.tone === 'amber'
              ? rgbaToCss(withAlpha(ink.amber, ink.isDark ? 0.22 : 0.12))
              : rgbaToCss(ink.wash),
        border: ink.increaseContrast
          ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
          : `0.5px solid ${rgbaToCss(ink.rule)}`,
        color:
          statusPill.tone === 'red'
            ? rgbaToCss(ink.red)
            : statusPill.tone === 'amber'
              ? rgbaToCss(ink.amber)
              : rgbaToCss(ink.secondary),
        fontFamily: labelTypo.fontFamily,
        fontSize: labelTypo.fontSizePx,
        fontWeight: 500,
        letterSpacing: labelTypo.letterSpacingPx,
        lineHeight: 1,
        whiteSpace: 'nowrap',
        flexShrink: 1,
        overflow: 'hidden',
        cursor: statusPill.actionKind ? 'pointer' : 'default',
      }
    : {};

  return (
    <header
      role="banner"
      aria-label="Window title bar"
      data-testid="woozy-titlebar"
      data-compact={compact ? 'true' : 'false'}
      onDoubleClick={(event) => {
        const target = event.target as HTMLElement | null;
        if (target?.closest('button, input, [role="radio"], [role="radiogroup"]')) return;
        handleToggleMaximize();
      }}
      className={className}
      style={dragBarStyle}
    >
      {/* Leading section: subtle brand mark (wide) or compact <760px Segmented switch + narrow Tasks trigger */}
      <div
        style={{
          display: 'flex',
          alignItems: 'center',
          gap: compact ? SPACE.xs : SPACE.s,
          flexWrap: compact ? 'wrap' : 'nowrap',
          minWidth: 0,
          paddingBlock: compact ? SPACE.xs : 0,
        }}
      >
        {compact ? (
          <div style={{ ...noDragStyle, display: 'inline-flex', flexWrap: 'wrap', alignItems: 'center', gap: SPACE.xs }}>
            <Segmented<AppPlace>
              label="Places"
              size="compact"
              value={app.activePlace}
              options={placeOptions}
              onChange={(place) => app.setActivePlace(place)}
            />
            {showNarrowTasksTrigger && (
              <TextButton
                title={tasksTriggerLabel}
                tone="quiet"
                size="compact"
                help={`Show today's tasks, ${formatShortcut('Mod+3', platform)}`}
                onClick={handleOpenTasks}
                style={{ marginLeft: 0, marginRight: 0 }}
              />
            )}
            {updateVersion && (
              <TextButton
                title={`Update ${updateVersion}`}
                tone="accent"
                size="compact"
                help={`Install Woozy Mail ${updateVersion} and reopen it`}
                onClick={onInstallUpdate}
                style={{ marginLeft: 0, marginRight: 0 }}
              />
            )}
          </div>
        ) : (
          <>
            <div
              style={{
                display: 'inline-flex',
                alignItems: 'center',
                gap: SPACE.s,
                color: rgbaToCss(ink.secondary),
              }}
            >
              <WoozyAppMark color={rgbaToCss(ink.secondary)} size={15} />
              <span
                className="woozy-role-label"
                style={{
                  fontFamily: labelTypo.fontFamily,
                  fontSize: labelTypo.fontSizePx,
                  fontWeight: labelTypo.fontWeight,
                  letterSpacing: labelTypo.letterSpacingPx,
                  lineHeight: labelTypo.lineHeightCss,
                  color: rgbaToCss(ink.secondary),
                }}
              >
                Woozy Mail
              </span>
            </div>
            {showNarrowTasksTrigger && (
              <div style={{ ...noDragStyle, marginLeft: SPACE.s }}>
                <TextButton
                  title={tasksTriggerLabel}
                  tone="quiet"
                  size="compact"
                  help={`Show today's tasks, ${formatShortcut('Mod+3', platform)}`}
                  onClick={handleOpenTasks}
                  style={{ marginLeft: 0, marginRight: 0 }}
                />
              </div>
            )}
          </>
        )}

        {/* Status pill: per DESIGN.md principle 7 ("Status is shown only when it is not fine"), shown ONLY for offline / stale / demo / error / AI pause */}
        {statusPill &&
          (statusPill.actionKind ? (
            <button
              type="button"
              role="status"
              title={statusPill.help}
              data-testid="titlebar-status-pill"
              onClick={handleStatusPillClick}
              className="woozy-role-label woozy-focusable"
              style={pillStyle}
            >
              {pillDotColor && <Dot color={pillDotColor} size={6} />}
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>{statusPill.label}</span>
            </button>
          ) : (
            <div
              role="status"
              title={statusPill.help}
              data-testid="titlebar-status-pill"
              className="woozy-role-label"
              style={pillStyle}
            >
              {pillDotColor && <Dot color={pillDotColor} size={6} />}
              <span style={{ overflow: 'hidden', textOverflow: 'ellipsis' }}>
                {compact && statusPill.label === 'Sample data' ? 'Demo' : statusPill.label}
              </span>
            </div>
          ))}
      </div>

      {/* Trailing compact utility actions (<760px where NavRail is hidden) + Windows 11 caption controls */}
      <div
        style={{
          ...noDragStyle,
          alignSelf: 'flex-start',
          display: 'inline-flex',
          alignItems: 'center',
          height: TITLE_BAR_HEIGHT,
          flexShrink: 0,
        }}
      >
        {compact && (
          <div
            role="group"
            aria-label="Quick actions"
            style={{
              ...noDragStyle,
              display: 'inline-flex',
              alignItems: 'center',
              gap: 2,
              marginRight: SPACE.xs,
            }}
          >
            <CompactUtilityButton
              testId="titlebar-compact-search"
              label="Search and commands"
              title={`Search and commands, ${formatShortcut('Mod+K', platform)}`}
              active={app.commandBarOpen}
              onClick={() => app.toggleCommandBar()}
            >
              <SearchGlyph ink={ink} size={15} />
            </CompactUtilityButton>
            <CompactUtilityButton
              testId="titlebar-compact-todobar"
              label="Toggle To-Do Bar"
              title={`Toggle To-Do Bar, ${formatShortcut('Alt+Space', platform)}`}
              onClick={handleToggleTodoBarCompact}
            >
              <TodoBarGlyph ink={ink} size={15} />
            </CompactUtilityButton>
            <CompactUtilityButton
              testId="titlebar-compact-accounts"
              label="Mail Accounts"
              title={hasAccountErrors ? 'Mail Accounts — sync issue' : 'Mail Accounts'}
              active={app.accountsModalOpen}
              statusDotColor={hasAccountErrors ? ink.red : null}
              onClick={() => app.setAccountsModalOpen(true)}
            >
              <AccountsGlyph ink={ink} size={15} />
            </CompactUtilityButton>
            <CompactUtilityButton
              testId="titlebar-compact-settings"
              label="Settings"
              title={
                hasAiAttention
                  ? `Settings — AI needs attention, ${formatShortcut('Mod+,', platform)}`
                  : `Settings, ${formatShortcut('Mod+,', platform)}`
              }
              active={app.settingsOpen}
              statusDotColor={hasAiAttention ? ink.amber : null}
              onClick={() => app.openSettings()}
            >
              <SettingsGlyph ink={ink} size={15} />
            </CompactUtilityButton>
          </div>
        )}

        <div
          role="group"
          aria-label="Window controls"
          style={{
            ...noDragStyle,
            display: 'inline-flex',
            alignItems: 'center',
            height: TITLE_BAR_HEIGHT,
            flexShrink: 0,
          }}
        >
          <CaptionButton label="Minimize" kind="minimize" onClick={handleMinimize}>
            <WinMinimizeGlyph />
          </CaptionButton>
          <CaptionButton
            label={isMaximized ? 'Restore' : 'Maximize'}
            kind="maximize"
            onClick={handleToggleMaximize}
          >
            {isMaximized ? <WinRestoreGlyph /> : <WinMaximizeGlyph />}
          </CaptionButton>
          <CaptionButton label="Close" kind="close" onClick={handleClose}>
            <WinCloseGlyph />
          </CaptionButton>
        </div>
      </div>
    </header>
  );
}

export const TITLE_BAR_COMPACT_BREAKPOINT = ROOT_LAYOUT.compactBreakpoint;
