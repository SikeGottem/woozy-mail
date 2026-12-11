// 68px left Navigation Rail (shown >=760px) with 60x50 place cells (Home, Mail + accent badge, Calendar with day number, Tasks + up to 6 active projects) and bottom utilities (Search, To-Do Bar, Settings, Update).
import React, { useCallback, useEffect, useMemo, useState, type CSSProperties, type ReactNode } from 'react';
import { Dot } from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { parseHex, projectDot, rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, ICON_SIZE, NAV_RAIL, SPACE, type RGBA } from '../../theme/types';
import type { Project } from '../../types/models';
import { formatShortcut, type ShortcutPlatform } from '../../utils/shortcuts';
import {
  AccountsGlyph,
  CalendarDayGlyph,
  computeRowSurface,
  HomeGlyph,
  MailGlyph,
  SearchGlyph,
  SettingsGlyph,
  TasksGlyph,
  TodoBarGlyph,
  UpdateGlyph,
} from './shellChrome';

export interface NavRailProps {
  /** Optional update version offered by the updater (renders accent Update cell at bottom). */
  readonly updateVersion?: string | null;
  readonly onInstallUpdate?: () => void;
  /** Optional external To-Do Bar visibility override & toggle handler (defaults to Electron preload `window.woozy.todoBar`). */
  readonly todoBarVisible?: boolean;
  readonly onToggleTodoBar?: () => void;
  /** Optional AI health state override for the Settings status indicator (`healthy` | `warning` | `error`). */
  readonly aiHealthState?: 'healthy' | 'warning' | 'error';
  /** Optional FTUE setup-needs-attention indicator override. */
  readonly ftueNeedsAttention?: boolean;
  /** Optional quick Mail Accounts handler (defaults to opening the Mail Accounts modal). */
  readonly onOpenAccounts?: () => void;
  /** Optional shortcut platform override (defaults to Windows `Ctrl`/`Alt` keycaps). */
  readonly platform?: ShortcutPlatform;
  /** Optional clock override (for deterministic tests / snapshots). */
  readonly now?: Date;
  readonly className?: string;
  readonly style?: CSSProperties;
}

function formatProjectWhereItsAt(project: Project): string {
  if (project.nowTitle) return `Doing: ${project.nowTitle}`;
  if (project.canStartCount > 0) {
    return project.canStartCount === 1 ? '1 step can start' : `${project.canStartCount} steps can start`;
  }
  if (project.openCount === 0 && project.doneCount > 0) return 'All done';
  if (project.openCount > 0) return `${project.openCount} open`;
  return 'No steps yet';
}

function resolveProjectDotColor(ink: ReturnType<typeof useInk>, project: Project): RGBA {
  if (ink.style.dots === 'ink') {
    return projectDot(ink, project.name) ?? ink.secondary;
  }
  const custom = parseHex(project.color);
  if (custom) return custom;
  const hashed = projectDot(ink, project.name);
  if (hashed) return hashed;
  return ink.dots[project.id % ink.dots.length] ?? ink.accent;
}

interface RailCellProps {
  readonly icon: (color: string, active: boolean) => ReactNode;
  readonly title: string;
  readonly help: string;
  readonly on?: boolean;
  /** Quiet utility active state (accent icon + 4px status dot, without active-place card block). */
  readonly subtleActive?: boolean;
  /** Accent waiting count beside glyph (0 hides badge; >99 caps at "99+"). */
  readonly count?: number;
  /** Non-empty status description draws an 8px status dot beside glyph. */
  readonly dot?: string;
  readonly dotFailed?: boolean;
  /** Optional custom status dot tone ('accent' | 'amber' | 'red'). */
  readonly dotTone?: 'accent' | 'amber' | 'red';
  /** Accent-tinted cell (used for a waiting update). */
  readonly accent?: boolean;
  readonly onClick: () => void;
  readonly testId?: string;
}

function RailCell({
  icon,
  title,
  help,
  on = false,
  subtleActive = false,
  count = 0,
  dot,
  dotFailed = false,
  dotTone,
  accent = false,
  onClick,
  testId,
}: RailCellProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const surface = computeRowSurface(ink, {
    open: on,
    hovering: hovering && !on,
    radius: ink.radius.control,
    openFill: ink.paper,
  });

  const fgRgba = surface.foregroundOverride
    ? surface.foregroundOverride
    : accent
      ? ink.accentText
      : subtleActive
        ? ink.style.dots === 'ink'
          ? ink.primary
          : ink.accentText
        : on || hovering
          ? ink.primary
          : ink.secondary;
  const fgCss = rgbaToCss(fgRgba);

  const labelTypo = resolveRoleTypography(ink, 'tiny', on || subtleActive ? 600 : 400, 'label');
  const badgeTypo = resolveRoleTypography(ink, 'tiny', 600, 'body');
  const isUppercaseLabel = ink.style.label.uppercase;
  const effectiveLabelSize = isUppercaseLabel
    ? Math.min(labelTypo.fontSizePx, 9.25)
    : labelTypo.fontSizePx;
  const effectiveLabelTracking = isUppercaseLabel
    ? Math.min(labelTypo.letterSpacingPx ?? 0, 0.25)
    : labelTypo.letterSpacingPx;

  const ariaLabel = dot
    ? `${title}, ${dot}`
    : count > 0
      ? `${title}, ${count} waiting`
      : title;

  const resolvedDotColor: RGBA =
    dotTone === 'red' || dotFailed
      ? ink.red
      : dotTone === 'amber'
        ? ink.amber
        : ink.accent;

  return (
    <button
      type="button"
      data-testid={testId}
      aria-label={ariaLabel}
      aria-current={on ? 'page' : undefined}
      aria-pressed={!testId?.startsWith('rail-place-') && (on || subtleActive) ? true : undefined}
      title={help}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 3,
        width: NAV_RAIL.cellWidth,
        height: NAV_RAIL.cellHeight,
        padding: 0,
        color: fgCss,
        cursor: 'pointer',
        flexShrink: 0,
        transition: 'background-color 120ms ease-out, color 120ms ease-out, border-color 120ms ease-out',
        ...surface.style,
      }}
    >
      <span
        style={{
          position: 'relative',
          display: 'inline-flex',
          alignItems: 'center',
          justifyContent: 'center',
          height: 20,
        }}
      >
        {icon(fgCss, on || subtleActive)}
        {count > 0 ? (
          <span
            aria-hidden="true"
            data-testid="rail-mail-badge"
            className="woozy-tabular-nums"
            style={{
              position: 'absolute',
              top: -4,
              left: '100%',
              marginLeft: 2,
              fontFamily: badgeTypo.fontFamily,
              fontSize: badgeTypo.fontSizePx,
              fontWeight: badgeTypo.fontWeight,
              lineHeight: 1,
              color: rgbaToCss(ink.accentText),
              whiteSpace: 'nowrap',
              pointerEvents: 'none',
            }}
          >
            {count > 99 ? '99+' : String(count)}
          </span>
        ) : dot ? (
          <span
            aria-hidden="true"
            data-testid={testId ? `${testId}-status-dot` : undefined}
            style={{
              position: 'absolute',
              top: -3,
              left: '100%',
              marginLeft: 3,
              display: 'inline-flex',
              pointerEvents: 'none',
            }}
          >
            <Dot color={resolvedDotColor} size={8} />
          </span>
        ) : subtleActive ? (
          <span
            aria-hidden="true"
            data-testid={testId ? `${testId}-active-dot` : undefined}
            style={{
              position: 'absolute',
              top: -2,
              left: '100%',
              marginLeft: 3,
              display: 'inline-flex',
              pointerEvents: 'none',
            }}
          >
            <Dot color={ink.style.dots === 'ink' ? ink.primary : ink.accent} size={4} />
          </span>
        ) : null}
      </span>

      <span
        className="woozy-role-label"
        style={{
          fontFamily: labelTypo.fontFamily,
          fontSize: effectiveLabelSize,
          fontWeight: labelTypo.fontWeight,
          letterSpacing: effectiveLabelTracking,
          lineHeight: 1.1,
          whiteSpace: 'nowrap',
          maxWidth: NAV_RAIL.cellWidth,
          paddingLeft: 2,
          paddingRight: 2,
          overflow: 'hidden',
          textOverflow: 'ellipsis',
        }}
      >
        {title}
      </span>
    </button>
  );
}

interface RailProjectTileProps {
  readonly project: Project;
  readonly on: boolean;
  readonly onClick: () => void;
}

function RailProjectTile({ project, on, onClick }: RailProjectTileProps): React.ReactElement {
  const ink = useInk();
  const [hovering, setHovering] = useState(false);

  const dotColor = resolveProjectDotColor(ink, project);
  const tooltip = `${project.name}: ${formatProjectWhereItsAt(project)}`;
  const initial = project.name.trim().charAt(0).toUpperCase() || 'P';
  const tileRadius = ink.style.squareShapes ? 0 : ink.radius.control;
  const accentBar = ink.style.dots === 'ink' ? ink.primary : dotColor;

  // Use a quiet selection tint + left accent bar so only one Place owns the primary active card surface.
  const tileSurfaceStyle: CSSProperties = on
    ? {
        borderRadius: tileRadius,
        backgroundColor: rgbaToCss(ink.wash),
        border: '1px solid transparent',
        boxShadow: `inset 2.5px 0 0 0 ${rgbaToCss(accentBar)}`,
      }
    : {
        borderRadius: tileRadius,
        backgroundColor: hovering ? rgbaToCss(ink.hover) : 'transparent',
        border: '1px solid transparent',
        boxShadow: 'none',
      };

  return (
    <button
      type="button"
      data-testid={`rail-project-${project.id}`}
      aria-label={`${project.name}, project`}
      aria-current={on ? 'page' : undefined}
      title={tooltip}
      onClick={onClick}
      onMouseEnter={() => setHovering(true)}
      onMouseLeave={() => setHovering(false)}
      className="woozy-focusable"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        justifyContent: 'center',
        gap: 5,
        width: HEIGHT.regular + SPACE.s,
        height: HEIGHT.regular,
        padding: 0,
        cursor: 'pointer',
        flexShrink: 0,
        color: rgbaToCss(on || hovering ? ink.primary : ink.secondary),
        transition: 'background-color 120ms ease-out, color 120ms ease-out, border-color 120ms ease-out',
        ...tileSurfaceStyle,
      }}
    >
      <Dot color={dotColor} size={8} />
      <span
        aria-hidden="true"
        style={{
          fontFamily: ink.face.windowsStack,
          fontSize: 11,
          fontWeight: on ? 700 : 600,
          lineHeight: 1,
        }}
      >
        {initial}
      </span>
    </button>
  );
}

/**
 * 68px left Navigation Rail (shown >= 760px) sitting cleanly on window ground.
 * Contains 60×50 place cells (Home, Mail with accent Needs You count badge, Calendar with today's day number,
 * Tasks + up to 6 active project tiles with FNV-1a dot + tooltip) and bottom utility icons
 * (Update indicator, Search Ctrl+K, To-Do Bar Alt+Space, Settings Ctrl+,).
 */
export function NavRail({
  updateVersion = null,
  onInstallUpdate,
  todoBarVisible: controlledTodoBarVisible,
  onToggleTodoBar,
  aiHealthState: propAiHealthState,
  ftueNeedsAttention: propFtueNeedsAttention,
  onOpenAccounts,
  platform = 'windows',
  now: controlledNow,
  className,
  style,
}: NavRailProps): React.ReactElement {
  const ink = useInk();
  const app = useApp();
  const [liveDay, setLiveDay] = useState<number>(() => (controlledNow ?? new Date()).getDate());
  const [internalTodoVisible, setInternalTodoVisible] = useState(false);

  // Keep calendar glyph day number fresh across midnight without requiring a reload.
  useEffect(() => {
    if (controlledNow) {
      setLiveDay(controlledNow.getDate());
      return;
    }
    const syncDay = (): void => setLiveDay(new Date().getDate());
    syncDay();
    const id = setInterval(syncDay, 60_000);
    return () => clearInterval(id);
  }, [controlledNow]);

  // Subscribe to Electron To-Do Bar visibility state when available.
  useEffect(() => {
    const todoApi = typeof window !== 'undefined' ? window.woozy?.todoBar : undefined;
    if (!todoApi) return;
    let alive = true;
    void todoApi
      .getState()
      .then((s) => {
        if (alive) setInternalTodoVisible(Boolean(s.visible));
      })
      .catch(() => {});
    const unsub = todoApi.onStateChange?.((s) => {
      setInternalTodoVisible(Boolean(s.visible));
    });
    return () => {
      alive = false;
      unsub?.();
    };
  }, []);

  const todoBarOn =
    controlledTodoBarVisible !== undefined ? controlledTodoBarVisible : internalTodoVisible;

  const handleToggleTodoBar = useCallback(() => {
    if (onToggleTodoBar) {
      onToggleTodoBar();
      return;
    }
    const todoApi = typeof window !== 'undefined' ? window.woozy?.todoBar : undefined;
    if (todoApi?.toggle) {
      void todoApi
        .toggle()
        .then((s) => setInternalTodoVisible(Boolean(s.visible)))
        .catch(() => {});
    } else {
      setInternalTodoVisible((prev) => !prev);
      app.pushToast({
        text: 'To-Do Bar is available in the desktop app (Alt+Space).',
        tone: 'note',
      });
    }
  }, [onToggleTodoBar, app]);

  const pinnedProjects = useMemo(
    () => app.projects.filter((p) => p.status === 'active').slice(0, NAV_RAIL.projectLimit),
    [app.projects]
  );

  const calendarFailed = app.activePlace !== 'calendar' && Boolean(app.status?.calendar?.error);
  const calendarKept = app.activePlace !== 'calendar' && Boolean(app.eventForm?.open);
  const calendarChanging = app.eventForm?.mode === 'edit';
  const waiting = app.needsYouCount;
  const hasAccountErrors = Object.keys(app.accountErrors ?? {}).length > 0;

  const activeAiAlert = app.aiHealthAlert ?? app.status?.aiHealthAlert ?? null;
  const resolvedAiHealth: 'healthy' | 'warning' | 'error' =
    propAiHealthState ??
    (activeAiAlert
      ? activeAiAlert.fellBackToOnDevice === false
        ? 'error'
        : 'warning'
      : app.brokenAiCount > 0 || app.engineStatus?.state === 'failing'
        ? 'error'
        : app.engineStatus?.state === 'signedOut'
          ? 'warning'
          : 'healthy');

  const resolvedFtueAttention =
    propFtueNeedsAttention ??
    (!app.isBootstrapping &&
      app.status.mode === 'live' &&
      (app.accounts.length === 0 || !app.ftueCompleted));

  const settingsDot =
    resolvedAiHealth === 'error'
      ? 'AI provider needs attention'
      : resolvedAiHealth === 'warning'
        ? 'AI paused'
        : resolvedFtueAttention
          ? 'finish setup'
          : undefined;
  const settingsDotTone: 'red' | 'amber' | undefined =
    resolvedAiHealth === 'error'
      ? 'red'
      : resolvedAiHealth === 'warning' || resolvedFtueAttention
        ? 'amber'
        : undefined;

  const shortcutHome = formatShortcut('Mod+0', platform);
  const shortcutMail = formatShortcut('Mod+1', platform);
  const shortcutCalendar = formatShortcut('Mod+2', platform);
  const shortcutTasks = formatShortcut('Mod+3', platform);
  const shortcutSearch = formatShortcut('Mod+K', platform);
  const shortcutTodoBar = formatShortcut('Alt+Space', platform);
  const shortcutSettings = formatShortcut('Mod+,', platform);

  const mailHelp =
    waiting === 0
      ? `Mail, ${shortcutMail}`
      : waiting === 1
        ? `Mail: 1 person needs you, ${shortcutMail}`
        : `Mail: ${waiting} people need you, ${shortcutMail}`;

  const calendarHelp = calendarFailed
    ? `Event not saved, ${shortcutCalendar}`
    : calendarKept
      ? calendarChanging
        ? `Go back to the event you were changing, ${shortcutCalendar}`
        : `Go back to the event you were adding, ${shortcutCalendar}`
      : `Calendar, ${shortcutCalendar}`;

  return (
    <nav
      aria-label="Places"
      data-testid="woozy-navrail"
      className={className}
      style={{
        display: 'flex',
        flexDirection: 'column',
        alignItems: 'center',
        width: NAV_RAIL.width,
        minWidth: NAV_RAIL.width,
        height: '100%',
        paddingTop: SPACE.xs,
        paddingBottom: SPACE.m,
        gap: SPACE.xs,
        backgroundColor: 'transparent',
        flexShrink: 0,
        position: 'relative',
        zIndex: 10,
        ...style,
      }}
    >
      {/* Primary Places */}
      {(app.uiSettings.homeShown || app.activePlace === 'home') && (
        <RailCell
          testId="rail-place-home"
          title="Home"
          help={`Home, ${shortcutHome}`}
          on={app.activePlace === 'home'}
          icon={(color, active) => (
            <HomeGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
          )}
          onClick={() => app.setActivePlace('home')}
        />
      )}

      <RailCell
        testId="rail-place-mail"
        title="Mail"
        help={mailHelp}
        on={app.activePlace === 'mail'}
        count={app.activePlace === 'mail' ? 0 : waiting}
        icon={(color, active) => (
          <MailGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
        )}
        onClick={() => app.setActivePlace('mail')}
      />

      {app.preferences.showsCalendar && (
        <RailCell
          testId="rail-place-calendar"
          title="Calendar"
          help={calendarHelp}
          on={app.activePlace === 'calendar'}
          dot={
            calendarFailed
              ? 'event not saved'
              : calendarKept
                ? calendarChanging
                  ? 'event change in progress'
                  : 'new event in progress'
                : undefined
          }
          dotFailed={calendarFailed}
          icon={(color, active) => (
            <CalendarDayGlyph
              ink={ink}
              dayNumber={liveDay}
              size={ICON_SIZE.rail}
              weight={active ? 600 : 500}
              color={color}
            />
          )}
          onClick={() => app.setActivePlace('calendar')}
        />
      )}

      {app.preferences.showsTasks && (
        <RailCell
          testId="rail-place-tasks"
          title="Tasks"
          help={`Tasks, ${shortcutTasks}`}
          on={app.activePlace === 'tasks'}
          icon={(color, active) => (
            <TasksGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
          )}
          onClick={() => app.setActivePlace('tasks')}
        />
      )}

      {/* Up to 6 active project tiles underneath Tasks (scrolls gracefully on short viewports per NavRail.swift:39-47) */}
      {app.preferences.showsTasks && app.preferences.railProjects && pinnedProjects.length > 0 ? (
        <div
          role="group"
          aria-label="Active projects"
          className="woozy-scroll-hidden"
          style={{
            display: 'flex',
            flexDirection: 'column',
            alignItems: 'center',
            gap: SPACE.hair,
            paddingTop: SPACE.s,
            flex: '1 1 auto',
            minHeight: 0,
            overflowY: 'auto',
            width: '100%',
          }}
        >
          {pinnedProjects.map((project) => (
            <RailProjectTile
              key={project.id}
              project={project}
              on={app.activePlace === 'tasks' && app.selectedProjectId === project.id}
              onClick={() => app.openProjectInTasks(project.id)}
            />
          ))}
        </div>
      ) : (
        <div style={{ flex: 1, minHeight: SPACE.l }} />
      )}

      {/* Bottom Utility Actions */}
      {updateVersion && (
        <RailCell
          testId="rail-utility-update"
          title="Update"
          help={`Install Woozy Mail ${updateVersion} and reopen it`}
          accent
          icon={(color) => <UpdateGlyph ink={ink} size={ICON_SIZE.rail} weight={500} color={color} />}
          onClick={() => onInstallUpdate?.()}
        />
      )}

      <RailCell
        testId="rail-utility-search"
        title="Search"
        help={`Search and commands, ${shortcutSearch}`}
        subtleActive={app.commandBarOpen}
        icon={(color, active) => (
          <SearchGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
        )}
        onClick={() => app.toggleCommandBar()}
      />

      <RailCell
        testId="rail-utility-todobar"
        title="To-Do"
        help={`Toggle To-Do Bar, ${shortcutTodoBar}`}
        subtleActive={todoBarOn}
        icon={(color, active) => (
          <TodoBarGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
        )}
        onClick={handleToggleTodoBar}
      />

      <RailCell
        testId="rail-utility-accounts"
        title="Accounts"
        help={
          hasAccountErrors
            ? 'Mail Accounts — sync issue'
            : app.accounts.length > 0
              ? `Mail Accounts (${app.accounts.length} connected)`
              : 'Mail Accounts'
        }
        subtleActive={app.accountsModalOpen}
        dot={hasAccountErrors ? 'sync issue' : undefined}
        dotTone={hasAccountErrors ? 'red' : undefined}
        icon={(color, active) => (
          <AccountsGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
        )}
        onClick={() => (onOpenAccounts ? onOpenAccounts() : app.setAccountsModalOpen(true))}
      />

      <RailCell
        testId="rail-utility-settings"
        title="Settings"
        help={
          settingsDot
            ? `Settings — ${settingsDot}, ${shortcutSettings}`
            : `Settings, ${shortcutSettings}`
        }
        subtleActive={app.settingsOpen}
        dot={settingsDot}
        dotTone={settingsDotTone}
        icon={(color, active) => (
          <SettingsGlyph ink={ink} size={ICON_SIZE.rail} weight={active ? 600 : 500} color={color} />
        )}
        onClick={() => app.openSettings()}
      />
    </nav>
  );
}
