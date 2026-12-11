// All 9 redesigned Visual Settings tab bodies (General + Updates, Accounts, AI Connections, Mail + Smart Auto-Sort, Calendar + Dual Clock, Tasks + To-Do Bar, Writing + Tone/Voice/Bridge Snippets, Appearance, Searchable Windows Shortcuts).
import React, { useCallback, useEffect, useMemo, useState } from 'react';
import type { TodoBarState } from '../../../electron/ipcTypes';
import {
  BoxField,
  KeyCap,
  LineField,
  MailButton,
  MenuWord,
  SwitchToggle,
  TextButton,
  type MenuOption,
} from '../../components/ui';
import { useApp } from '../../state/AppContext';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE } from '../../theme/types';
import type {
  Preferences,
  ReplySnippet,
  TableSortField,
} from '../../types/models';
import { MailAccountsPanel } from '../accounts/MailAccountsPanel';
import { AppearanceTab } from './AppearanceTab';
import { SettingsAIConnectionsCard } from './SettingsAIConnectionsCard';
import {
  buildHourOptions,
  isTabChanged,
  isVisualTabChanged,
  ResetRow,
  SettingRow,
  type VisualSettingsTab,
} from './SettingsChrome';
import {
  AfterArchiveFlowDiagram,
  CalendarViewDiagram,
  ClockFormatMiniPreview,
  DualClockBadgePreview,
  KitIcon,
  LiveMiniCalendarPreview,
  NotifyBannerMiniDiagram,
  OpensOnMiniDiagram,
  QuietHoursBar,
  ReceiptsFoldDiagram,
  ReplyDefaultDiagram,
  SecondLineWireframe,
  SettingsBadgePill,
  SettingsCardSection,
  SetupReadinessCard,
  SnoozeSlotCard,
  TaskbarBadgeMiniDiagram,
  TasksViewModeDiagram,
  TodayBesideMailWireframe,
  TodoBarMiniIllustration,
  TreeFlowDiagram,
  VisualActionRow,
  VisualCardDivider,
  VisualChoiceCardGrid,
  VisualDisclosureCard,
  VisualPillBar,
  VisualToggleRow,
} from './SettingsVisualKit';
import {
  applyDemoV14Preferences,
  BUILT_IN_LABELS,
  checkWindowsUpdates,
  DEFAULT_V14_PREFERENCES,
  openExternalSafe,
  readV14Preferences,
  rpcAIConnectionsList,
  rpcAIHealthGet,
  rpcAIRoutingSet,
  rpcCalendarSetsList,
  rpcMailRebriefInbox,
  rpcSnippetsDelete,
  rpcSnippetsList,
  rpcSnippetsSave,
  rpcWritingTones,
  subscribeDemoV14Store,
  updateV14Preferences,
  WRITING_TONE_STARTERS,
  type AIConnectionsListResult,
  type UpdaterCheckResult,
  type V14ExtendedPreferences,
  type WritingTonePreset,
  type WritingToneStarter,
} from './v14Bridge';

// ---------------------------------------------------------------------------
// Constants & Helpers
// ---------------------------------------------------------------------------

const SECOND_TIME_ZONES: ReadonlyArray<{ id: string; label: string }> = [
  { id: 'America/Los_Angeles', label: 'San Francisco (PST/PDT)' },
  { id: 'America/New_York', label: 'New York (EST/EDT)' },
  { id: 'America/Chicago', label: 'Chicago (CST/CDT)' },
  { id: 'Europe/London', label: 'London (GMT/BST)' },
  { id: 'Europe/Berlin', label: 'Berlin / Paris (CET)' },
  { id: 'Asia/Dubai', label: 'Dubai (GST)' },
  { id: 'Asia/Kolkata', label: 'India (IST)' },
  { id: 'Asia/Singapore', label: 'Singapore (SGT)' },
  { id: 'Asia/Tokyo', label: 'Tokyo (JST)' },
  { id: 'Australia/Sydney', label: 'Sydney (AEST/AEDT)' },
  { id: 'Pacific/Auckland', label: 'Auckland (NZST)' },
  { id: 'UTC', label: 'UTC' },
];

const TODOBAR_VISIBLE_FALLBACK_KEY = 'woozy.todobar.visible';

function readTodoBarFallback(): boolean {
  try {
    if (typeof window === 'undefined') return true;
    return window.localStorage.getItem(TODOBAR_VISIBLE_FALLBACK_KEY) !== 'false';
  } catch {
    return true;
  }
}

function writeTodoBarFallback(visible: boolean): void {
  try {
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(TODOBAR_VISIBLE_FALLBACK_KEY, String(visible));
    }
  } catch {
    // Ignore storage errors
  }
}

/** Converts multi-line sign-off (`"Cheers,\nAlex"`) to single-line comma display (`"Cheers, Alex"`). */
export function signOffToSingleLine(raw: string): string {
  const lines = raw
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);
  if (lines.length <= 1) return lines[0] ?? '';
  const first = lines[0].endsWith(',') ? lines[0] : `${lines[0]},`;
  return `${first} ${lines.slice(1).join(' ')}`;
}

/** Normalizes single-line comma sign-off (`"Cheers, Alex"`) to two-line stored format (`"Cheers,\nAlex"`). */
export function normalizeSignOffForSave(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return '';
  if (trimmed.includes('\n')) {
    return trimmed
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter(Boolean)
      .slice(0, 2)
      .join('\n');
  }
  const commaIdx = trimmed.indexOf(',');
  if (commaIdx > 0 && commaIdx < trimmed.length - 1) {
    const head = trimmed.slice(0, commaIdx + 1).trim();
    const tail = trimmed.slice(commaIdx + 1).trim();
    if (tail) return `${head}\n${tail}`;
  }
  return trimmed;
}

export function defaultCasualSignOffForName(fullName: string): string {
  const first = fullName.trim().split(/\s+/)[0] || '';
  return first ? `Cheers, ${first}` : '';
}

export function defaultFormalSignOffForName(fullName: string): string {
  const clean = fullName.trim();
  return clean ? `Kind Regards, ${clean}` : '';
}

function useV14Preferences(): {
  v14Prefs: V14ExtendedPreferences;
  patchV14: (patch: Partial<V14ExtendedPreferences>) => Promise<void>;
} {
  const { bridge, preferences, updatePreferences } = useApp();
  const [, setTick] = useState(0);

  useEffect(() => {
    const unsubDemo = subscribeDemoV14Store(bridge, () => setTick((t) => t + 1));
    const unsubAny = bridge.onAny((n) => {
      const m = n.method as string;
      if (m === 'ai.configChanged' || m === 'settings.updated') {
        setTick((t) => t + 1);
      }
    });
    return () => {
      unsubDemo();
      unsubAny();
    };
  }, [bridge]);

  const v14Prefs = readV14Preferences(bridge, preferences);

  const patchV14 = useCallback(
    async (patch: Partial<V14ExtendedPreferences>) => {
      applyDemoV14Preferences(bridge, patch);
      try {
        await updatePreferences(patch as Partial<Preferences>);
      } catch {
        await updateV14Preferences(bridge, patch).catch(() => {});
      }
      setTick((t) => t + 1);
    },
    [bridge, updatePreferences]
  );

  return { v14Prefs, patchV14 };
}

export interface SettingsTabNavCallbacks {
  readonly onNavigateTab?: (tab: VisualSettingsTab) => void;
  readonly onReplayFtue?: () => void;
}

// ---------------------------------------------------------------------------
// 1. General Tab (Readiness, Workspace/Startup, Notifications + 24h Quiet Bar, Clock, Updates)
// ---------------------------------------------------------------------------

export function GeneralTab({
  onNavigateTab,
  onReplayFtue,
}: SettingsTabNavCallbacks = {}): React.ReactElement {
  const ink = useInk();
  const {
    bridge,
    hello,
    bridgeMode,
    accounts,
    profileConfigured,
    activePlace,
    setActivePlace,
    preferences,
    uiSettings,
    updatePreferences,
    updateUiSettings,
    resetSettingsTab,
    updateState,
    isCheckingUpdates,
    currentAppVersion,
    latestAppVersion,
    updateDownloadUrl,
    checkForUpdates,
    openUpdateDownload,
    setAutoUpdateCheck,
  } = useApp();

  const [todoBarState, setTodoBarState] = useState<TodoBarState | null>(null);
  const [todoBarFallbackOn, setTodoBarFallbackOn] = useState<boolean>(() => readTodoBarFallback());
  const [launchAtLogin, setLaunchAtLogin] = useState<boolean>(false);
  const [hasLaunchAtLoginApi, setHasLaunchAtLoginApi] = useState<boolean>(false);
  const [appVersion, setAppVersion] = useState<string>(currentAppVersion || hello?.bridgeVersion || '0.14.3');
  const [aiReadyCount, setAiReadyCount] = useState<number>(1);
  const [aiBrokenCount, setAiBrokenCount] = useState<number>(0);

  // Updates panel state (`updater:check`, synced with AppContext.updateState)
  const [checkingUpdatesLocal, setCheckingUpdatesLocal] = useState(false);
  const [updateResult, setUpdateResult] = useState<UpdaterCheckResult | null>(null);
  const checkingUpdates = checkingUpdatesLocal || isCheckingUpdates;

  useEffect(() => {
    if (currentAppVersion) {
      setAppVersion(currentAppVersion);
    }
  }, [currentAppVersion]);

  useEffect(() => {
    if (updateState.available && latestAppVersion) {
      setUpdateResult({
        status: 'updateAvailable',
        currentVersion: currentAppVersion,
        latestVersion: latestAppVersion,
        releaseNotesUrl: updateState.release?.releaseUrl ?? null,
        downloadUrl: updateDownloadUrl,
        publishedAt: updateState.release?.publishedAt ?? null,
        error: null,
      });
    } else if (updateState.status === 'up-to-date') {
      setUpdateResult({
        status: 'upToDate',
        currentVersion: currentAppVersion,
        latestVersion: latestAppVersion ?? currentAppVersion,
        releaseNotesUrl: null,
        downloadUrl: null,
        publishedAt: null,
        error: null,
      });
    } else if (updateState.status === 'error') {
      setUpdateResult({
        status: 'error',
        currentVersion: currentAppVersion,
        latestVersion: latestAppVersion,
        releaseNotesUrl: null,
        downloadUrl: null,
        publishedAt: null,
        error: updateState.error ?? 'Could not check for updates.',
      });
    }
  }, [updateState, currentAppVersion, latestAppVersion, updateDownloadUrl]);

  useEffect(() => {
    const tb = window.woozy?.todoBar;
    if (tb) {
      void tb
        .getState()
        .then((s) => setTodoBarState(s))
        .catch(() => {});
      const unsub = tb.onStateChange?.((s) => setTodoBarState(s));
      return () => unsub?.();
    }
    return undefined;
  }, []);

  useEffect(() => {
    const plat = window.woozy?.platform;
    if (plat && typeof plat !== 'string') {
      if (typeof plat.getLaunchAtLogin === 'function') {
        setHasLaunchAtLoginApi(true);
        void plat
          .getLaunchAtLogin()
          .then((res) => setLaunchAtLogin(Boolean(res.enabled)))
          .catch(() => {});
      }
      if (typeof plat.getPlatformInfo === 'function') {
        void plat
          .getPlatformInfo()
          .then((info) => {
            if (info?.appVersion) setAppVersion(info.appVersion);
          })
          .catch(() => {});
      }
    }
  }, []);

  useEffect(() => {
    if (hello?.bridgeVersion) {
      setAppVersion((prev) => (prev === '0.10.0' || !prev ? hello.bridgeVersion : prev));
    }
  }, [hello?.bridgeVersion]);

  useEffect(() => {
    let active = true;
    const loadAI = async (): Promise<void> => {
      try {
        const [list, health] = await Promise.all([
          rpcAIConnectionsList(bridge),
          rpcAIHealthGet(bridge),
        ]);
        if (!active) return;
        setAiReadyCount(list.connections.filter((c) => c.enabled).length);
        setAiBrokenCount(health.brokenCount);
      } catch {
        // Ignore
      }
    };
    void loadAI();
    const unsub = subscribeDemoV14Store(bridge, () => void loadAI());
    return () => {
      active = false;
      unsub();
    };
  }, [bridge]);

  const todoBarOn = todoBarState ? todoBarState.visible : todoBarFallbackOn;
  const todoBarShortcut = todoBarState?.shortcut ?? 'Alt+Space';

  const handleToggleTodoBar = async (next: boolean): Promise<void> => {
    const tb = window.woozy?.todoBar;
    if (tb) {
      const updated = next ? await tb.show() : await tb.hide();
      setTodoBarState(updated);
      return;
    }
    setTodoBarFallbackOn(next);
    writeTodoBarFallback(next);
  };

  const handleToggleLaunchAtLogin = async (next: boolean): Promise<void> => {
    setLaunchAtLogin(next);
    const plat = window.woozy?.platform;
    if (plat && typeof plat !== 'string' && typeof plat.setLaunchAtLogin === 'function') {
      const res = await plat.setLaunchAtLogin(next);
      setLaunchAtLogin(res.enabled);
    }
  };

  const handleCheckUpdates = async (): Promise<void> => {
    setCheckingUpdatesLocal(true);
    try {
      const ctxRes = await checkForUpdates({ userInitiated: true });
      if (ctxRes.status === 'disabled') {
        const res = await checkWindowsUpdates(appVersion);
        setUpdateResult(res);
      }
    } finally {
      setCheckingUpdatesLocal(false);
    }
  };

  const quietHoursOptions = useMemo(
    () => buildHourOptions(0, 23, preferences.clock),
    [preferences.clock]
  );
  const allDayHourOptions = useMemo(
    () => buildHourOptions(5, 12, preferences.clock),
    [preferences.clock]
  );

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {/* Setup Readiness Card + Replay Setup Wizard */}
      <SetupReadinessCard
        items={[
          {
            id: 'accounts',
            label: 'Mail Accounts',
            detail:
              accounts.length > 0
                ? `${accounts.length} connected`
                : 'Connect Gmail, Outlook or IMAP',
            ready: accounts.length > 0,
            onFix: () => onNavigateTab?.('accounts'),
          },
          {
            id: 'ai',
            label: 'AI Connections',
            detail:
              aiBrokenCount > 0
                ? `${aiBrokenCount} provider needs attention`
                : aiReadyCount > 0
                  ? `${aiReadyCount} active provider${aiReadyCount === 1 ? '' : 's'}`
                  : 'Set up Groq, Gemini, Jev or Ollama',
            ready: aiReadyCount > 0 && aiBrokenCount === 0,
            onFix: () => onNavigateTab?.('ai'),
          },
          {
            id: 'voice',
            label: 'Writing Voice',
            detail: profileConfigured ? 'Name & sign-offs saved' : 'Set your name & tone',
            ready: profileConfigured,
            onFix: () => onNavigateTab?.('writing'),
          },
        ]}
        onReplayTour={() => onReplayFtue?.()}
      />

      {/* Workspace & Startup */}
      <SettingsCardSection
        icon="home"
        title="Workspace & Windows startup"
        subtitle="Pick where Woozy Mail opens, which places live in your rail, and Windows login/tray basics."
      >
        <VisualChoiceCardGrid<Preferences['opensOn']>
          label="Opens on"
          value={preferences.opensOn}
          columns={3}
          options={[
            {
              value: 'home',
              label: 'Home',
              subtitle: 'Daily overview',
              disabled: !uiSettings.homeShown,
              graphic: <OpensOnMiniDiagram kind="home" />,
            },
            {
              value: 'mail',
              label: 'Mail',
              subtitle: 'Straight to inbox',
              graphic: <OpensOnMiniDiagram kind="mail" />,
            },
            {
              value: 'calendar',
              label: 'Calendar',
              subtitle: 'Schedule first',
              disabled: !preferences.showsCalendar,
              graphic: <OpensOnMiniDiagram kind="calendar" />,
            },
            {
              value: 'tasks',
              label: 'Tasks',
              subtitle: 'Project trees',
              disabled: !preferences.showsTasks,
              graphic: <OpensOnMiniDiagram kind="tasks" />,
            },
            {
              value: 'lastUsed',
              label: 'Where you left off',
              subtitle: 'Last open place',
              graphic: <OpensOnMiniDiagram kind="lastUsed" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ opensOn: val })}
        />

        <VisualCardDivider />

        <VisualToggleRow
          icon="home"
          title="Home screen"
          switchTitle="Show Home screen"
          subtitle="A calm screen of today's top emails, schedule, and tasks at the top of the rail."
          checked={uiSettings.homeShown}
          onChange={(checked) => {
            void updateUiSettings({ homeShown: checked });
            if (!checked && activePlace === 'home') setActivePlace('mail');
          }}
        />
        <VisualToggleRow
          icon="calendar"
          title="Calendar"
          switchTitle="Show Calendar"
          subtitle="Turn off to hide Calendar from the rail, menus, and command bar."
          checked={preferences.showsCalendar}
          onChange={(checked) => void updatePreferences({ showsCalendar: checked })}
        />
        <VisualToggleRow
          icon="tasks"
          title="Tasks"
          switchTitle="Show Tasks"
          subtitle="Turn off to hide Tasks & project trees from the rail."
          checked={preferences.showsTasks}
          onChange={(checked) => void updatePreferences({ showsTasks: checked })}
        />
        <VisualToggleRow
          icon="layoutGrid"
          title="Active projects in rail"
          switchTitle="Show projects in rail"
          subtitle="Quick jump to each active project tree right under Tasks."
          checked={preferences.railProjects}
          disabled={!preferences.showsTasks}
          onChange={(checked) => void updatePreferences({ railProjects: checked })}
        />

        <VisualCardDivider />

        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.m, flexWrap: 'wrap' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flex: 1, minWidth: 220 }}>
            <TodoBarMiniIllustration shortcut={todoBarShortcut} />
            <div style={{ display: 'flex', flexDirection: 'column', gap: 2 }}>
              <span style={{ fontSize: 13, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                Floating To-Do Bar
              </span>
              <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                {todoBarState?.shortcutConflict
                  ? `${todoBarShortcut} is claimed by another Windows app (like PowerToys Run).`
                  : `Press ${todoBarShortcut} from any Windows app to capture tasks or sticky notes.`}
              </span>
            </div>
          </div>
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
            <SwitchToggle
              title={`Show To-Do Bar (${todoBarShortcut})`}
              checked={todoBarOn}
              onChange={(checked) => void handleToggleTodoBar(checked)}
            />
            {todoBarState?.shortcutConflict && window.woozy?.todoBar && (
              <TextButton
                title="Use Ctrl+Alt+Space"
                tone="accent"
                onClick={() => {
                  void window.woozy?.todoBar
                    ?.setGlobalShortcut('Control+Alt+Space')
                    .then((s) => setTodoBarState(s));
                }}
              />
            )}
          </div>
        </div>

        <VisualToggleRow
          icon="monitor"
          title="Launch at Windows login"
          switchTitle="Launch at Windows login"
          subtitle={
            hasLaunchAtLoginApi
              ? 'Start Woozy Mail quietly in the system tray when you sign in to Windows.'
              : 'Available in the packaged Windows desktop app — keeps mail syncing in the system tray.'
          }
          checked={launchAtLogin}
          disabled={!hasLaunchAtLoginApi}
          onChange={(checked) => void handleToggleLaunchAtLogin(checked)}
        />
      </SettingsCardSection>

      {/* Notifications & Quiet Hours */}
      <SettingsCardSection
        icon="bell"
        title="Notifications, Quiet Hours & Taskbar"
        subtitle="Control Windows toast banners, night quiet hours, event reminders, and your taskbar badge."
      >
        <VisualChoiceCardGrid<Preferences['notifications']>
          label="Windows toasts for"
          value={preferences.notifications}
          columns={3}
          options={[
            {
              value: 'needsYou',
              label: 'Needs you',
              subtitle: 'Calm priority alerts',
              graphic: <NotifyBannerMiniDiagram mode="needsYou" />,
            },
            {
              value: 'allUnread',
              label: 'All unread',
              subtitle: 'Every new email',
              graphic: <NotifyBannerMiniDiagram mode="allUnread" />,
            },
            {
              value: 'off',
              label: 'Off',
              subtitle: 'No toast banners',
              graphic: <NotifyBannerMiniDiagram mode="off" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ notifications: val })}
        />

        <VisualToggleRow
          icon="moon"
          title="Quiet hours"
          switchTitle="Keep quiet at night"
          subtitle="Silence toast banners during these hours. Your taskbar badge still counts quietly."
          checked={preferences.quietHours}
          disabled={preferences.notifications === 'off'}
          onChange={(checked) => void updatePreferences({ quietHours: checked })}
        />

        {preferences.quietHours && preferences.notifications !== 'off' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            <QuietHoursBar
              fromHour={preferences.quietFrom}
              toHour={preferences.quietTo}
              clock={preferences.clock}
            />
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  From
                </span>
                <MenuWord
                  label="Quiet hours from"
                  value={String(preferences.quietFrom)}
                  options={quietHoursOptions}
                  onChange={(val) => void updatePreferences({ quietFrom: Number(val) })}
                />
              </div>
              <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                  Until
                </span>
                <MenuWord
                  label="Quiet hours until"
                  value={String(preferences.quietTo)}
                  options={quietHoursOptions}
                  onChange={(val) => void updatePreferences({ quietTo: Number(val) })}
                />
              </div>
            </div>
          </div>
        )}

        <VisualCardDivider />

        <VisualToggleRow
          icon="calendar"
          title="Event reminders"
          switchTitle="Alert before each event"
          subtitle="Alert before upcoming calendar events that don't set their own reminder."
          checked={preferences.eventAlerts}
          onChange={(checked) => void updatePreferences({ eventAlerts: checked })}
        />

        {preferences.eventAlerts && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s, paddingLeft: 38 }}>
            <VisualPillBar<string>
              label="Event alert lead time"
              value={String(preferences.eventAlertMinutes)}
              options={[
                { value: '5', label: '5 min' },
                { value: '10', label: '10 min' },
                { value: '15', label: '15 min' },
                { value: '30', label: '30 min' },
              ]}
              onChange={(val) =>
                void updatePreferences({
                  eventAlertMinutes: Number(val) as Preferences['eventAlertMinutes'],
                })
              }
            />
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
              <SwitchToggle
                title="Alert that morning for all-day events"
                checked={preferences.allDayMorning}
                onChange={(checked) => void updatePreferences({ allDayMorning: checked })}
              />
              {preferences.allDayMorning && (
                <MenuWord
                  label="All-day alert hour"
                  value={String(preferences.allDayHour)}
                  options={allDayHourOptions}
                  onChange={(val) => void updatePreferences({ allDayHour: Number(val) })}
                />
              )}
            </div>
          </div>
        )}

        <VisualToggleRow
          icon="tasks"
          title="Task due reminders"
          switchTitle="Remind me"
          subtitle="Toast alert when a task scheduled for today reaches its due time."
          checked={preferences.taskReminders}
          onChange={(checked) => void updatePreferences({ taskReminders: checked })}
        />

        <VisualCardDivider />

        <VisualChoiceCardGrid<Preferences['dockBadge']>
          label="Taskbar badge"
          value={preferences.dockBadge}
          columns={3}
          options={[
            {
              value: 'needsYou',
              label: 'Needs you',
              subtitle: 'Calm badge count',
              graphic: <TaskbarBadgeMiniDiagram mode="needsYou" />,
            },
            {
              value: 'allUnread',
              label: 'All unread',
              subtitle: 'Every unread thread',
              graphic: <TaskbarBadgeMiniDiagram mode="allUnread" />,
            },
            {
              value: 'off',
              label: 'No badge',
              subtitle: 'Clean taskbar icon',
              graphic: <TaskbarBadgeMiniDiagram mode="off" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ dockBadge: val })}
        />
      </SettingsCardSection>

      {/* Time & Clock */}
      <SettingsCardSection icon="clock" title="Time & clock format">
        <VisualChoiceCardGrid<Preferences['clock']>
          label="Clock format"
          value={preferences.clock}
          columns={2}
          options={[
            {
              value: 'twelveHour',
              label: '12-hour clock',
              subtitle: '2:30 PM',
              graphic: <ClockFormatMiniPreview clock="twelveHour" />,
            },
            {
              value: 'twentyFourHour',
              label: '24-hour clock',
              subtitle: '14:30',
              graphic: <ClockFormatMiniPreview clock="twentyFourHour" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ clock: val })}
        />
      </SettingsCardSection>

      {/* Updates Panel (GitHub Releases via `updater:check`) */}
      <SettingsCardSection
        icon="download"
        title="Updates"
        subtitle="Check GitHub Releases for new Windows builds and installers."
        trailing={
          <SettingsBadgePill
            label={`v${appVersion} · ${bridgeMode === 'electron' ? 'Live' : 'Demo'}`}
            tone="neutral"
          />
        }
        testId="settings-updates-card"
      >
        <VisualToggleRow
          icon="refresh"
          title="Check for updates automatically"
          switchTitle="Check for updates automatically"
          subtitle="Quietly checks GitHub Releases in the background on launch."
          checked={preferences.checksForUpdates}
          onChange={(checked) => {
            void setAutoUpdateCheck(checked);
          }}
        />

        <VisualActionRow
          icon="download"
          title={
            updateResult?.status === 'updateAvailable' && updateResult.latestVersion
              ? `Update v${updateResult.latestVersion} is available`
              : updateResult?.status === 'upToDate'
                ? `You're up to date (v${updateResult.currentVersion})`
                : updateResult?.status === 'error'
                  ? 'Could not check for updates'
                  : `Current Windows version: v${appVersion}`
          }
          subtitle={
            updateResult?.status === 'error'
              ? (updateResult.error ?? 'Check your internet connection and try again.')
              : updateResult?.status === 'updateAvailable'
                ? 'Download the signed Windows installer directly from GitHub Releases.'
                : 'Manual update check queries GitHub Releases safely over HTTPS.'
          }
          action={
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
              {updateResult?.status === 'updateAvailable' && updateResult.downloadUrl && (
                <MailButton
                  title={`Download v${updateResult.latestVersion}`}
                  size="compact"
                  onClick={() => {
                    void openUpdateDownload(updateResult.downloadUrl!).then((res) => {
                      if (!res.ok) openExternalSafe(updateResult.downloadUrl!);
                    });
                  }}
                />
              )}
              <TextButton
                title={checkingUpdates ? 'Checking…' : 'Check for updates'}
                tone="accent"
                busy={checkingUpdates}
                onClick={() => void handleCheckUpdates()}
              />
            </div>
          }
        />
      </SettingsCardSection>

      <ResetRow
        changed={isTabChanged(preferences, 'general') || uiSettings.homeShown !== true}
        onReset={() => {
          void resetSettingsTab('general');
          void updateUiSettings({ homeShown: true });
        }}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 2. Accounts Tab (Sync/Send Defaults + MailAccountsPanel)
// ---------------------------------------------------------------------------

export function AccountsTab(): React.ReactElement {
  const ink = useInk();
  const { accounts, preferences, updatePreferences, resetSettingsTab } = useApp();

  const fromOptions = useMemo<MenuOption[]>(() => {
    const base: MenuOption[] = [{ value: 'lastUsed', label: 'The account you last sent from' }];
    const dotCount = Math.max(1, ink.dots.length);
    for (const acc of accounts) {
      const dot = ink.dots[((acc.colorIndex % dotCount) + dotCount) % dotCount] ?? ink.accent;
      base.push({
        value: acc.id,
        label: acc.label,
        tail: `, ${acc.email}`,
        dot,
      });
    }
    return base;
  }, [accounts, ink.dots, ink.accent]);

  const effectiveFrom = fromOptions.some((o) => o.value === preferences.newMailFrom)
    ? preferences.newMailFrom
    : 'lastUsed';

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      <SettingsCardSection
        icon="send"
        title="Sending & sync defaults"
        subtitle="Replies and forwards always go from the account that received the thread."
      >
        <SettingRow label="Send new mail from">
          <MenuWord
            label="Send new mail from"
            value={effectiveFrom}
            options={fromOptions}
            onChange={(val) => void updatePreferences({ newMailFrom: val })}
          />
        </SettingRow>
        <SettingRow label="Background sync">
          <VisualPillBar<string>
            label="Sync frequency"
            value={String(preferences.refreshSeconds)}
            options={[
              { value: '30', label: '30s' },
              { value: '60', label: '1 min' },
              { value: '300', label: '5 min' },
              { value: '900', label: '15 min' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                refreshSeconds: Number(val) as Preferences['refreshSeconds'],
              })
            }
          />
        </SettingRow>
      </SettingsCardSection>

      <SettingsCardSection
        icon="accounts"
        title="Connected mail & calendar accounts"
        subtitle="Native Google OAuth connects Gmail + Google Calendar in one click. All tokens stay in Windows Credential Manager."
      >
        <MailAccountsPanel embedded />
      </SettingsCardSection>

      <ResetRow
        changed={isTabChanged(preferences, 'accounts')}
        onReset={() => void resetSettingsTab('accounts')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 3. AI Connections Tab (Two-Role Routing + 8+1 Providers + CLI Subscriptions)
// ---------------------------------------------------------------------------

export function AIConnectionsTab({
  onHealthOrConfigChanged,
}: {
  readonly onHealthOrConfigChanged?: () => void;
} = {}): React.ReactElement {
  return <SettingsAIConnectionsCard onHealthOrConfigChanged={onHealthOrConfigChanged} />;
}

// ---------------------------------------------------------------------------
// 4. Mail Tab (Smart Auto-Sort, Promo Fold, Custom Labels, Re-sort, Wireframes, Snooze, Privacy)
// ---------------------------------------------------------------------------

export function MailTab({ onNavigateTab }: SettingsTabNavCallbacks = {}): React.ReactElement {
  const ink = useInk();
  const { bridge, preferences, updatePreferences, resetSettingsTab, pushToast } = useApp();
  const { v14Prefs, patchV14 } = useV14Preferences();

  const [newLabelDraft, setNewLabelDraft] = useState('');
  const [resorting, setResorting] = useState(false);
  const [resortStatus, setResortStatus] = useState<string | null>(null);

  const morningHours = useMemo(
    () => buildHourOptions(5, 12, preferences.clock),
    [preferences.clock]
  );
  const weekendHours = useMemo(
    () => buildHourOptions(6, 14, preferences.clock),
    [preferences.clock]
  );

  const handleToggleSmartAutoSort = async (checked: boolean): Promise<void> => {
    await patchV14({ smartAutoSort: checked });
    void rpcAIRoutingSet(bridge, { smartAutoSort: checked }).catch(() => {});
  };

  const handleTogglePromoAutoFold = async (checked: boolean): Promise<void> => {
    await patchV14({ promoAutoFold: checked });
    void rpcAIRoutingSet(bridge, { promoAutoFold: checked }).catch(() => {});
  };

  const handleAddCustomLabel = async (): Promise<void> => {
    const cleaned = newLabelDraft.trim().slice(0, 40);
    if (!cleaned) return;
    if (v14Prefs.customAutoSortLabels.length >= 12) {
      pushToast({ text: 'Up to 12 custom auto-sort labels are supported.', tone: 'note' });
      return;
    }
    const exists = v14Prefs.customAutoSortLabels.some(
      (l) => l.toLowerCase() === cleaned.toLowerCase()
    );
    if (exists) {
      setNewLabelDraft('');
      return;
    }
    const next = [...v14Prefs.customAutoSortLabels, cleaned];
    setNewLabelDraft('');
    await patchV14({ customAutoSortLabels: next });
    void rpcAIRoutingSet(bridge, { customAutoSortLabels: next }).catch(() => {});
  };

  const handleRemoveCustomLabel = async (labelToRemove: string): Promise<void> => {
    const next = v14Prefs.customAutoSortLabels.filter((l) => l !== labelToRemove);
    await patchV14({ customAutoSortLabels: next });
    void rpcAIRoutingSet(bridge, { customAutoSortLabels: next }).catch(() => {});
  };

  const handleResortInbox = async (): Promise<void> => {
    setResorting(true);
    setResortStatus(null);
    try {
      const res = await rpcMailRebriefInbox(bridge);
      const msg = `Re-sorted ${res.count} inbox threads.`;
      setResortStatus(msg);
      pushToast({ text: msg, tone: 'done' });
    } catch (err) {
      const msg = err instanceof Error ? err.message : 'Could not re-sort inbox.';
      setResortStatus(msg);
      pushToast({ text: msg, tone: 'failed' });
    } finally {
      setResorting(false);
    }
  };

  const handleResetMail = async (): Promise<void> => {
    await resetSettingsTab('mail');
    await patchV14({
      smartAutoSort: DEFAULT_V14_PREFERENCES.smartAutoSort,
      promoAutoFold: DEFAULT_V14_PREFERENCES.promoAutoFold,
      customAutoSortLabels: [...DEFAULT_V14_PREFERENCES.customAutoSortLabels],
    });
    void rpcAIRoutingSet(bridge, {
      smartAutoSort: DEFAULT_V14_PREFERENCES.smartAutoSort,
      promoAutoFold: DEFAULT_V14_PREFERENCES.promoAutoFold,
      customAutoSortLabels: [],
    }).catch(() => {});
  };

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const tinyTypo = resolveRoleTypography(ink, 'tiny', 400, 'body');
  const mailChanged = isVisualTabChanged(preferences, v14Prefs, 'mail');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {/* Smart Auto-Sort & Promo Auto-Fold Guardrail (v0.14.2/3) */}
      <SettingsCardSection
        icon="tag"
        title="Smart Auto-Sort & Promo Fold"
        subtitle="Uses your Fast Scanner AI to classify incoming mail into calm categories and keep low-signal promos folded."
        trailing={
          <SettingsBadgePill
            label={v14Prefs.smartAutoSort ? 'Active' : 'Off'}
            icon="sparkles"
            tone={v14Prefs.smartAutoSort ? 'green' : 'neutral'}
          />
        }
        testId="mail-smart-autosort-card"
      >
        <VisualToggleRow
          icon="tag"
          title="Smart Auto-Sort & labels"
          switchTitle="Enable Smart Auto-Sort"
          subtitle="Tags incoming mail with Finance, Meetings, Travel, Delivery, Personal, Updates, or Promos in a single pass."
          checked={v14Prefs.smartAutoSort}
          onChange={(checked) => void handleToggleSmartAutoSort(checked)}
        />

        <VisualToggleRow
          icon="archive"
          title="Promo Auto-Fold guardrail"
          switchTitle="Auto-fold promos and newsletters"
          subtitle="Never lets low-importance promotional emails interrupt Needs You — keeps them quietly folded."
          checked={v14Prefs.promoAutoFold}
          disabled={!v14Prefs.smartAutoSort}
          onChange={(checked) => void handleTogglePromoAutoFold(checked)}
        />

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
          {BUILT_IN_LABELS.map((lbl) => (
            <SettingsBadgePill key={lbl.id} label={lbl.displayName} tone="neutral" />
          ))}
        </div>

        <VisualCardDivider />

        {/* Custom Auto-Sort Labels Chip Editor */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
          <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
            Custom auto-sort labels
          </span>
          {v14Prefs.customAutoSortLabels.length > 0 && (
            <div data-testid="custom-autosort-labels" style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
              {v14Prefs.customAutoSortLabels.map((lbl) => (
                <span
                  key={lbl}
                  style={{
                    display: 'inline-flex',
                    alignItems: 'center',
                    gap: 6,
                    padding: '3px 9px',
                    borderRadius: ink.style.squareShapes ? 0 : 9999,
                    backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.12)),
                    border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.35))}`,
                    color: rgbaToCss(ink.accentText),
                    fontSize: 12,
                    fontWeight: 600,
                  }}
                >
                  <span>{lbl}</span>
                  <button
                    type="button"
                    aria-label={`Remove label ${lbl}`}
                    onClick={() => void handleRemoveCustomLabel(lbl)}
                    style={{
                      border: 'none',
                      background: 'transparent',
                      color: 'inherit',
                      cursor: 'pointer',
                      padding: 0,
                      lineHeight: 1,
                      fontSize: 13,
                    }}
                  >
                    ×
                  </button>
                </span>
              ))}
            </div>
          )}
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s, maxWidth: 360 }}>
            <div style={{ flex: 1 }}>
              <LineField
                label="Add custom auto-sort label"
                value={newLabelDraft}
                onChange={setNewLabelDraft}
                placeholder="Add label (e.g. Clients, Uni, Receipts)…"
                onKeyDown={(e) => {
                  if (e.key === 'Enter') {
                    e.preventDefault();
                    void handleAddCustomLabel();
                  }
                }}
              />
            </div>
            <TextButton
              title="+ Add"
              tone="accent"
              disabled={!newLabelDraft.trim()}
              onClick={() => void handleAddCustomLabel()}
            />
          </div>
        </div>

        <VisualCardDivider />

        <VisualActionRow
          icon="refresh"
          title="Re-sort inbox now"
          subtitle={
            resortStatus ??
            'Re-classifies current inbox threads using your active Fast Scanner (read-only — never moves or deletes mail).'
          }
          action={
            <MailButton
              title={resorting ? 'Re-sorting…' : 'Re-sort inbox now'}
              size="compact"
              busy={resorting}
              onClick={() => void handleResortInbox()}
            />
          }
        />
      </SettingsCardSection>

      {/* Inbox Layout Wireframe Cards */}
      <SettingsCardSection
        icon="columns"
        title="Inbox layout & list"
        subtitle="Control how threads appear in the inbox list and side panels."
      >
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: SPACE.m }}>
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : 8,
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <SecondLineWireframe enabled={preferences.secondLine} />
            <VisualToggleRow
              title="Second line summary"
              switchTitle="Show second line in the list"
              subtitle="Shows what the email asks of you under each sender."
              checked={preferences.secondLine}
              onChange={(checked) => void updatePreferences({ secondLine: checked })}
            />
          </div>

          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : 8,
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <TodayBesideMailWireframe enabled={preferences.todayBesideMail} />
            <VisualToggleRow
              title="Today strip beside Mail"
              switchTitle="Show Today strip beside Mail"
              subtitle="Shows today's events beside the open email in wide windows."
              checked={preferences.todayBesideMail}
              onChange={(checked) => void updatePreferences({ todayBesideMail: checked })}
            />
          </div>
        </div>

        <VisualChoiceCardGrid<Preferences['receiptsStartOpen']>
          label="Receipts & newsletters fold"
          value={preferences.receiptsStartOpen}
          columns={3}
          options={[
            {
              value: 'folded',
              label: 'Folded away',
              subtitle: 'Quiet by default',
              graphic: <ReceiptsFoldDiagram mode="folded" />,
            },
            {
              value: 'lastUsed',
              label: 'As you left them',
              subtitle: 'Remembers fold state',
              graphic: <ReceiptsFoldDiagram mode="lastUsed" />,
            },
            {
              value: 'open',
              label: 'Always open',
              subtitle: 'Show inline',
              graphic: <ReceiptsFoldDiagram mode="open" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ receiptsStartOpen: val })}
        />

        <SettingRow label="Opening filter">
          <VisualPillBar<Preferences['openingFilter']>
            label="Opening filter"
            value={preferences.openingFilter}
            options={[
              { value: 'lastUsed', label: 'Last used' },
              { value: 'all', label: 'All' },
              { value: 'unread', label: 'Unread' },
              { value: 'important', label: 'Important' },
            ]}
            onChange={(val) => void updatePreferences({ openingFilter: val })}
          />
        </SettingRow>
      </SettingsCardSection>

      {/* Replying & Sending */}
      <SettingsCardSection
        icon="send"
        title="Replying, Undo Send & Archiving"
        subtitle="Explicit send only — Woozy Mail never deletes or trashes mail."
      >
        <SettingRow
          label="Undo send delay"
          note="How long you can pull an email back after clicking Send."
        >
          <VisualPillBar<string>
            label="Undo send duration"
            value={String(preferences.undoSendSeconds)}
            options={[
              { value: '0', label: 'Off' },
              { value: '5', label: '5s' },
              { value: '8', label: '8s' },
              { value: '15', label: '15s' },
              { value: '30', label: '30s' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                undoSendSeconds: Number(val) as Preferences['undoSendSeconds'],
              })
            }
          />
        </SettingRow>

        <SettingRow label="Undo toast stays for">
          <VisualPillBar<string>
            label="Undo toast duration"
            value={String(preferences.undoSeconds)}
            options={[
              { value: '5', label: '5s' },
              { value: '7', label: '7s' },
              { value: '10', label: '10s' },
              { value: '15', label: '15s' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                undoSeconds: Number(val) as Preferences['undoSeconds'],
              })
            }
          />
        </SettingRow>

        <VisualChoiceCardGrid<Preferences['replyDefault']>
          label="Reply default"
          value={preferences.replyDefault}
          columns={2}
          options={[
            {
              value: 'replyAll',
              label: 'Reply all',
              subtitle: 'Everyone on the thread when pressing R',
              graphic: <ReplyDefaultDiagram mode="replyAll" />,
            },
            {
              value: 'reply',
              label: 'Sender only',
              subtitle: 'Just the sender when pressing R',
              graphic: <ReplyDefaultDiagram mode="reply" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ replyDefault: val })}
        />

        <VisualChoiceCardGrid<Preferences['afterArchive']>
          label="After archiving"
          value={preferences.afterArchive}
          columns={3}
          options={[
            {
              value: 'automatic',
              label: 'Automatic',
              subtitle: 'Next wide, list narrow',
              graphic: <AfterArchiveFlowDiagram mode="automatic" />,
            },
            {
              value: 'nextEmail',
              label: 'Next email',
              subtitle: 'Keep flowing',
              graphic: <AfterArchiveFlowDiagram mode="nextEmail" />,
            },
            {
              value: 'backToList',
              label: 'Back to inbox',
              subtitle: 'Return to list',
              graphic: <AfterArchiveFlowDiagram mode="backToList" />,
            },
          ]}
          onChange={(val) => void updatePreferences({ afterArchive: val })}
        />

        {onNavigateTab && (
          <VisualActionRow
            icon="accounts"
            title="Per-account signatures"
            subtitle="Edit custom email signatures for each connected account."
            action={
              <TextButton
                title="Manage signatures →"
                tone="accent"
                onClick={() => onNavigateTab('accounts')}
              />
            }
          />
        )}
      </SettingsCardSection>

      {/* Snooze Presets */}
      <SettingsCardSection icon="clock" title="Snooze defaults">
        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(165px, 1fr))', gap: SPACE.s }}>
          <SnoozeSlotCard icon="sun" title="Tomorrow morning" subtitle="Default morning wake">
            <MenuWord
              label="Tomorrow morning hour"
              value={String(preferences.snoozeMorningHour)}
              options={morningHours}
              onChange={(val) => void updatePreferences({ snoozeMorningHour: Number(val) })}
            />
          </SnoozeSlotCard>
          <SnoozeSlotCard icon="calendar" title="This weekend" subtitle="Saturday morning">
            <MenuWord
              label="This weekend hour"
              value={String(preferences.snoozeWeekendHour)}
              options={weekendHours}
              onChange={(val) => void updatePreferences({ snoozeWeekendHour: Number(val) })}
            />
          </SnoozeSlotCard>
          <SnoozeSlotCard icon="clock" title="Later today" subtitle="Hours from now">
            <MenuWord
              label="Later today offset"
              value={String(preferences.snoozeLaterHours)}
              options={[
                { value: '1', label: '1 hour on' },
                { value: '2', label: '2 hours on' },
                { value: '3', label: '3 hours on' },
                { value: '4', label: '4 hours on' },
                { value: '6', label: '6 hours on' },
              ]}
              onChange={(val) =>
                void updatePreferences({
                  snoozeLaterHours: Number(val) as Preferences['snoozeLaterHours'],
                })
              }
            />
          </SnoozeSlotCard>
        </div>
      </SettingsCardSection>

      {/* Privacy & Reading Details */}
      <VisualDisclosureCard
        icon="shield"
        title="Privacy shields, remote images & quoted text"
        summary={
          preferences.remoteImages === 'block'
            ? 'Remote images blocked · Trackers stripped'
            : 'Remote images loaded · Trackers stripped'
        }
        defaultOpen
      >
        <VisualChoiceCardGrid<Preferences['remoteImages']>
          label="Remote images policy"
          value={preferences.remoteImages}
          columns={2}
          options={[
            {
              value: 'block',
              label: 'Block remote images',
              subtitle: 'Ask before loading external pictures (recommended)',
              graphic: <KitIcon name="shieldCheck" size={20} color={rgbaToCss(ink.green)} />,
            },
            {
              value: 'load',
              label: 'Always load images',
              subtitle: 'Load remote HTML images automatically',
              graphic: <KitIcon name="eye" size={20} color={rgbaToCss(ink.secondary)} />,
            },
          ]}
          onChange={(val) => void updatePreferences({ remoteImages: val })}
        />

        <VisualToggleRow
          icon="shield"
          title="Block tracking pixels"
          switchTitle="Block tracking pixels"
          subtitle="Strips 1×1 open-tracking pixels before HTML messages render."
          checked={preferences.blockTrackers}
          onChange={(checked) => void updatePreferences({ blockTrackers: checked })}
        />
        <VisualToggleRow
          icon="mail"
          title="Mark read on open"
          switchTitle="Mark email as read when opened"
          subtitle="Automatically marks a thread read when you open it."
          checked={preferences.marksReadOnOpen}
          onChange={(checked) => void updatePreferences({ marksReadOnOpen: checked })}
        />
        <VisualToggleRow
          icon="fileText"
          title="Plain text & collapsed quotes first"
          switchTitle="Open designed emails as plain text first"
          subtitle="Shows crisp plain text and hides noisy quoted thread history by default."
          checked={preferences.plainTextFirst}
          onChange={(checked) => void updatePreferences({ plainTextFirst: checked })}
        />
        <span style={{ fontFamily: tinyTypo.fontFamily, fontSize: tinyTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
          Quoted replies are automatically folded when viewing multi-message threads and can be expanded per message.
        </span>
      </VisualDisclosureCard>

      <ResetRow changed={mailChanged} onReset={() => void handleResetMail()} />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 5. Calendar Tab (Live Mini Calendar, Schedule, Dual Clock Second TZ, Synced Calendars)
// ---------------------------------------------------------------------------

export function CalendarTab({ onNavigateTab }: SettingsTabNavCallbacks = {}): React.ReactElement {
  const ink = useInk();
  const { bridge, calendars, calendarSets, preferences, updatePreferences, resetSettingsTab } =
    useApp();
  const [lastPickedZone, setLastPickedZone] = useState<string>(
    preferences.secondTimeZone !== 'off' ? preferences.secondTimeZone : 'America/New_York'
  );
  const [tzFilter, setTzFilter] = useState('');
  const [bridgeSetsCount, setBridgeSetsCount] = useState<number>(calendarSets.length);

  useEffect(() => {
    void rpcCalendarSetsList(bridge)
      .then((sets) => {
        if (sets.length > 0) setBridgeSetsCount(sets.length);
      })
      .catch(() => {});
  }, [bridge]);

  const dayStartHours = useMemo(
    () => buildHourOptions(0, 12, preferences.clock),
    [preferences.clock]
  );
  const newEventHours = useMemo(
    () => buildHourOptions(6, 20, preferences.clock),
    [preferences.clock]
  );

  const calendarOptions = useMemo<MenuOption[]>(() => {
    const base: MenuOption[] = [{ value: 'lastUsed', label: 'Your main calendar' }];
    for (const cal of calendars.filter((c) => c.canEdit)) {
      base.push({ value: cal.id, label: cal.title, dot: cal.colorHex });
    }
    return base;
  }, [calendars]);

  const effectiveCal = calendarOptions.some((o) => o.value === preferences.newEventCalendar)
    ? preferences.newEventCalendar
    : 'lastUsed';

  const secondZoneEnabled =
    preferences.secondTimeZone !== 'off' && preferences.secondTimeZone.trim().length > 0;

  const zoneOptions = useMemo<MenuOption[]>(() => {
    const q = tzFilter.trim().toLowerCase();
    const list: MenuOption[] = SECOND_TIME_ZONES.map((z) => ({ value: z.id, label: z.label }));
    // Include Intl supported IANA zones when searching
    if (q.length >= 2 && typeof Intl !== 'undefined' && 'supportedValuesOf' in Intl) {
      try {
        const allIana = (Intl as unknown as { supportedValuesOf: (k: string) => string[] }).supportedValuesOf(
          'timeZone'
        );
        for (const tz of allIana) {
          if (tz.toLowerCase().includes(q) && !list.some((o) => o.value === tz)) {
            list.push({ value: tz, label: tz.replace(/_/g, ' ') });
            if (list.length >= 28) break;
          }
        }
      } catch {
        // Ignore on environments without supportedValuesOf
      }
    }
    const filtered = q
      ? list.filter(
          (o) => o.label.toLowerCase().includes(q) || o.value.toLowerCase().includes(q)
        )
      : list;
    if (secondZoneEnabled && !filtered.some((o) => o.value === preferences.secondTimeZone)) {
      filtered.unshift({ value: preferences.secondTimeZone, label: preferences.secondTimeZone });
    }
    return filtered;
  }, [tzFilter, secondZoneEnabled, preferences.secondTimeZone]);

  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      {/* Live Mini Calendar Preview */}
      <LiveMiniCalendarPreview
        opensOn={preferences.calendarOpensOn}
        weekStart={preferences.weekStart}
        showsWeekends={preferences.showsWeekends}
        dayStartsHour={preferences.dayStartsHour}
        clock={preferences.clock}
      />

      {/* View & Working Hours */}
      <SettingsCardSection
        icon="calendar"
        title="Calendar view & working hours"
        subtitle="Changes update the live preview above immediately."
      >
        <VisualChoiceCardGrid<Preferences['calendarOpensOn']>
          label="Calendar opens on"
          value={preferences.calendarOpensOn}
          columns={4}
          options={[
            { value: 'day', label: 'Day', graphic: <CalendarViewDiagram view="day" /> },
            { value: 'week', label: 'Week', graphic: <CalendarViewDiagram view="week" /> },
            { value: 'month', label: 'Month', graphic: <CalendarViewDiagram view="month" /> },
            { value: 'lastUsed', label: 'Last used', graphic: <CalendarViewDiagram view="lastUsed" /> },
          ]}
          onChange={(val) => void updatePreferences({ calendarOpensOn: val })}
        />

        <SettingRow label="Week starts on">
          <VisualPillBar<Preferences['weekStart']>
            label="Week starts on"
            value={preferences.weekStart}
            options={[
              { value: 'monday', label: 'Monday' },
              { value: 'sunday', label: 'Sunday' },
              { value: 'saturday', label: 'Saturday' },
            ]}
            onChange={(val) => void updatePreferences({ weekStart: val })}
          />
        </SettingRow>

        <VisualToggleRow
          icon="sun"
          title="Show weekends"
          switchTitle="Show Saturday and Sunday"
          subtitle="Off shows Monday to Friday in Week view; Month view still keeps all seven days."
          checked={preferences.showsWeekends}
          onChange={(checked) => void updatePreferences({ showsWeekends: checked })}
        />

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))', gap: SPACE.m }}>
          <SettingRow label="Day starts at">
            <MenuWord
              label="Days start at"
              value={String(preferences.dayStartsHour)}
              options={dayStartHours}
              onChange={(val) => void updatePreferences({ dayStartsHour: Number(val) })}
            />
          </SettingRow>
          <SettingRow label="New events start at">
            <MenuWord
              label="New events start at"
              value={String(preferences.newEventHour)}
              options={newEventHours}
              onChange={(val) => void updatePreferences({ newEventHour: Number(val) })}
            />
          </SettingRow>
        </div>

        <SettingRow label="Default event length">
          <VisualPillBar<Preferences['eventLength']>
            label="Default event length"
            value={preferences.eventLength}
            options={[
              { value: 'lastUsed', label: 'Last picked' },
              { value: '30', label: '30m' },
              { value: '60', label: '1h' },
              { value: '90', label: '1.5h' },
              { value: '120', label: '2h' },
            ]}
            onChange={(val) => void updatePreferences({ eventLength: val })}
          />
        </SettingRow>

        <SettingRow
          label="Default calendar"
          note={
            calendars.length === 0
              ? 'Connect Google or Outlook to sync your calendars here.'
              : `${calendars.length} synced calendar${calendars.length === 1 ? '' : 's'} · ${bridgeSetsCount} focus set${bridgeSetsCount === 1 ? '' : 's'}.`
          }
        >
          <MenuWord
            label="New events go in"
            value={effectiveCal}
            options={calendarOptions}
            onChange={(val) => void updatePreferences({ newEventCalendar: val })}
          />
        </SettingRow>
      </SettingsCardSection>

      {/* Time Zones & Dual Clock */}
      <SettingsCardSection
        icon="globe"
        title="Second time zone & dual clock"
        subtitle="Displayed beside day and week hours, and included automatically when you share free times."
      >
        <DualClockBadgePreview
          secondTimeZone={preferences.secondTimeZone}
          clock={preferences.clock}
        />

        <VisualToggleRow
          icon="globe"
          title="Show second time zone"
          switchTitle="Show second time zone"
          checked={secondZoneEnabled}
          onChange={(checked) => {
            if (checked) {
              void updatePreferences({ secondTimeZone: lastPickedZone });
            } else {
              if (preferences.secondTimeZone !== 'off') {
                setLastPickedZone(preferences.secondTimeZone);
              }
              void updatePreferences({ secondTimeZone: 'off' });
            }
          }}
        />

        {secondZoneEnabled && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.m, flexWrap: 'wrap' }}>
              <MenuWord
                label="Pick second time zone"
                value={preferences.secondTimeZone}
                options={zoneOptions}
                onChange={(zoneId) => {
                  setLastPickedZone(zoneId);
                  void updatePreferences({ secondTimeZone: zoneId });
                }}
              />
              <div style={{ width: 220 }}>
                <LineField
                  label="Filter time zones"
                  value={tzFilter}
                  onChange={setTzFilter}
                  placeholder="Search IANA zone (e.g. Tokyo, Berlin)…"
                />
              </div>
            </div>
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
              Google Calendar and Outlook Calendar sync automatically from your connected accounts.{' '}
              {onNavigateTab && (
                <TextButton
                  title="Manage accounts →"
                  tone="accent"
                  onClick={() => onNavigateTab('accounts')}
                />
              )}
            </span>
          </div>
        )}
      </SettingsCardSection>

      <ResetRow
        changed={isTabChanged(preferences, 'calendar')}
        onReset={() => void resetSettingsTab('calendar')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 6. Tasks Tab (Visual View/Tree Diagrams + Floating To-Do Bar Card)
// ---------------------------------------------------------------------------

export function TasksTab(): React.ReactElement {
  const ink = useInk();
  const {
    preferences,
    updatePreferences,
    resetSettingsTab,
    setTasksView,
    setFlowAxis,
    setTableSort,
  } = useApp();

  const [todoBarState, setTodoBarState] = useState<TodoBarState | null>(null);
  const [todoBarFallbackOn, setTodoBarFallbackOn] = useState<boolean>(() => readTodoBarFallback());

  useEffect(() => {
    const tb = window.woozy?.todoBar;
    if (tb) {
      void tb.getState().then((s) => setTodoBarState(s)).catch(() => {});
      return tb.onStateChange?.((s) => setTodoBarState(s));
    }
    return undefined;
  }, []);

  const todoBarOn = todoBarState ? todoBarState.visible : todoBarFallbackOn;
  const todoBarShortcut = todoBarState?.shortcut ?? 'Alt+Space';
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const handleToggleTodoBar = async (next: boolean): Promise<void> => {
    const tb = window.woozy?.todoBar;
    if (tb) {
      const updated = next ? await tb.show() : await tb.hide();
      setTodoBarState(updated);
      return;
    }
    setTodoBarFallbackOn(next);
    writeTodoBarFallback(next);
  };

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}>
      <SettingsCardSection
        icon="tasks"
        title="Projects & task views"
        subtitle="Pick how your project trees, boards, and tables open by default."
      >
        <VisualChoiceCardGrid<Preferences['tasksOpenOn']>
          label="Tasks opens on"
          value={preferences.tasksOpenOn}
          columns={4}
          options={[
            { value: 'tree', label: 'Tree', graphic: <TasksViewModeDiagram mode="tree" /> },
            { value: 'board', label: 'Board', graphic: <TasksViewModeDiagram mode="board" /> },
            { value: 'table', label: 'Table', graphic: <TasksViewModeDiagram mode="table" /> },
            { value: 'lastUsed', label: 'Last used', graphic: <TasksViewModeDiagram mode="lastUsed" /> },
          ]}
          onChange={(next) => {
            void updatePreferences({ tasksOpenOn: next });
            if (next === 'tree' || next === 'board' || next === 'table') {
              setTasksView(next);
            }
          }}
        />

        <VisualChoiceCardGrid<Preferences['treeDirection']>
          label="Trees run"
          value={preferences.treeDirection}
          columns={3}
          options={[
            {
              value: 'horizontal',
              label: 'Left to right',
              subtitle: 'Wide dependency flow',
              graphic: <TreeFlowDiagram direction="horizontal" />,
            },
            {
              value: 'vertical',
              label: 'Top to bottom',
              subtitle: 'Stacked stages',
              graphic: <TreeFlowDiagram direction="vertical" />,
            },
            {
              value: 'lastUsed',
              label: 'Last picked',
              subtitle: 'Per-project memory',
              graphic: <TreeFlowDiagram direction="lastUsed" />,
            },
          ]}
          onChange={(next) => {
            void updatePreferences({ treeDirection: next });
            if (next === 'horizontal' || next === 'vertical') {
              void setFlowAxis(next);
            }
          }}
        />

        <SettingRow label="Table default sort">
          <VisualPillBar<TableSortField>
            label="Table default sort"
            value={preferences.tableSort}
            options={[
              { value: 'treeOrder', label: 'Tree order' },
              { value: 'due', label: 'Due date' },
              { value: 'priority', label: 'Priority' },
              { value: 'title', label: 'Title' },
            ]}
            onChange={(next) => {
              void updatePreferences({ tableSort: next });
              setTableSort(next);
            }}
          />
        </SettingRow>

        <VisualToggleRow
          icon="layoutGrid"
          title="Active projects in sidebar rail"
          switchTitle="Show active projects in rail"
          checked={preferences.railProjects}
          onChange={(checked) => void updatePreferences({ railProjects: checked })}
        />
      </SettingsCardSection>

      {/* Floating To-Do Bar Card */}
      <SettingsCardSection
        icon="zap"
        title="Floating To-Do Bar & Sticky Notes"
        subtitle="Stay on top of today's tasks from any Windows app without switching windows."
        trailing={
          <SettingsBadgePill
            label={todoBarOn ? 'Shown' : 'Hidden'}
            tone={todoBarOn ? 'green' : 'neutral'}
          />
        }
        testId="tasks-todobar-card"
      >
        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', flexWrap: 'wrap', gap: SPACE.m }}>
          <TodoBarMiniIllustration shortcut={todoBarShortcut} />
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
            <SwitchToggle
              title="Enable Floating To-Do Bar"
              checked={todoBarOn}
              onChange={(checked) => void handleToggleTodoBar(checked)}
            />
            {todoBarState?.shortcutConflict && window.woozy?.todoBar && (
              <TextButton
                title="Use Ctrl+Alt+Space"
                tone="accent"
                onClick={() => {
                  void window.woozy?.todoBar
                    ?.setGlobalShortcut('Control+Alt+Space')
                    .then((s) => setTodoBarState(s));
                }}
              />
            )}
          </div>
        </div>

        <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: SPACE.s }}>
          <div style={{ padding: SPACE.s + 2, borderRadius: 8, backgroundColor: rgbaToCss(ink.paper), border: `1px solid ${rgbaToCss(ink.rule)}` }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: 6, marginBottom: 4 }}>
              <KeyCap text={todoBarShortcut} />
              <span style={{ fontSize: 12.5, fontWeight: 600, color: rgbaToCss(ink.primary) }}>Smart capture</span>
            </div>
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: 11.5, color: rgbaToCss(ink.secondary) }}>
              Natural date parsing (e.g. &ldquo;Call dentist tomorrow 3pm&rdquo;). Press Ctrl+Enter to force Today.
            </span>
          </div>
          <div style={{ padding: SPACE.s + 2, borderRadius: 8, backgroundColor: rgbaToCss(ink.paper), border: `1px solid ${rgbaToCss(ink.rule)}` }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: 6, marginBottom: 4 }}>
              <KeyCap text="Shift+Enter" />
              <span style={{ fontSize: 12.5, fontWeight: 600, color: rgbaToCss(ink.primary) }}>Daily sticky notes</span>
            </div>
            <span style={{ fontFamily: smallTypo.fontFamily, fontSize: 11.5, color: rgbaToCss(ink.secondary) }}>
              Appends quick scratchpad notes directly to your synced daily sticky journal with 3-way merge.
            </span>
          </div>
        </div>
      </SettingsCardSection>

      <ResetRow
        changed={isTabChanged(preferences, 'tasks')}
        onReset={() => void resetSettingsTab('tasks')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 7. Writing & Voice Tab (Tone Chips, Live Reply Preview, Sent-Mail Voice Matching, Bridge Snippets — ZERO localStorage AI!)
// ---------------------------------------------------------------------------

export function WritingLiveReplyPreview({
  fullName,
  casualSignOff,
  formalSignOff,
  toneStarter,
}: {
  readonly fullName: string;
  readonly casualSignOff: string;
  readonly formalSignOff: string;
  readonly toneStarter: WritingToneStarter;
}): React.ReactElement {
  const ink = useInk();
  const [register, setRegister] = useState<'casual' | 'formal'>('casual');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const tinySemi = resolveRoleTypography(ink, 'tiny', 600, 'label');

  const signOffText =
    register === 'casual'
      ? normalizeSignOffForSave(casualSignOff || defaultCasualSignOffForName(fullName || 'Alex'))
      : normalizeSignOffForSave(formalSignOff || defaultFormalSignOffForName(fullName || 'Alex Chen'));
  const body = register === 'casual' ? toneStarter.sampleCasual : toneStarter.sampleFormal;

  return (
    <div
      data-testid="writing-live-reply-preview"
      style={{
        display: 'flex',
        flexDirection: 'column',
        gap: SPACE.s,
        padding: SPACE.m,
        borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
        backgroundColor: rgbaToCss(ink.paper),
        border: `1px solid ${rgbaToCss(ink.rule)}`,
      }}
    >
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s }}>
        <span style={{ fontFamily: tinySemi.fontFamily, fontSize: tinySemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.secondary) }}>
          LIVE REPLY PREVIEW · {toneStarter.title.toUpperCase()}
        </span>
        <VisualPillBar<'casual' | 'formal'>
          label="Preview formality"
          value={register}
          options={[
            { value: 'casual', label: 'Casual' },
            { value: 'formal', label: 'Formal' },
          ]}
          onChange={setRegister}
        />
      </div>
      <div
        style={{
          whiteSpace: 'pre-line',
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: 1.5,
          color: rgbaToCss(ink.primary),
        }}
      >
        {`${body}\n\n${signOffText}`}
      </div>
    </div>
  );
}

export function WritingTab({ onNavigateTab }: SettingsTabNavCallbacks = {}): React.ReactElement {
  const ink = useInk();
  const {
    bridge,
    voiceProfile,
    preferences,
    saveVoiceProfile,
    updatePreferences,
    resetSettingsTab,
    pushToast,
  } = useApp();
  const { v14Prefs, patchV14 } = useV14Preferences();

  // Explicit Save/Cancel profile state with macOS nameChanged() untouched sign-off auto-fill (BUG-7)
  const [fullName, setFullName] = useState(voiceProfile.fullName);
  const [casualSignOff, setCasualSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.casualSignOff)
  );
  const [formalSignOff, setFormalSignOff] = useState(() =>
    signOffToSingleLine(voiceProfile.formalSignOff)
  );
  const [casualTouched, setCasualTouched] = useState(false);
  const [formalTouched, setFormalTouched] = useState(false);
  const [styleNotes, setStyleNotes] = useState(voiceProfile.style);
  const [savingProfile, setSavingProfile] = useState(false);

  // Tone starters + active AI summary + bridge-backed snippets (BUG-2)
  const [toneStarters, setToneStarters] = useState<readonly WritingToneStarter[]>(
    WRITING_TONE_STARTERS
  );
  const [aiList, setAiList] = useState<AIConnectionsListResult | null>(null);
  const [snippets, setSnippets] = useState<ReplySnippet[]>([]);
  const [editingSnippetId, setEditingSnippetId] = useState<string | null>(null);
  const [addingSnippet, setAddingSnippet] = useState(false);
  const [snipName, setSnipName] = useState('');
  const [snipShortcut, setSnipShortcut] = useState('');
  const [snipBody, setSnipBody] = useState('');
  const [savingSnippet, setSavingSnippet] = useState(false);

  useEffect(() => {
    setFullName(voiceProfile.fullName);
    setCasualSignOff(signOffToSingleLine(voiceProfile.casualSignOff));
    setFormalSignOff(signOffToSingleLine(voiceProfile.formalSignOff));
    setStyleNotes(voiceProfile.style);
    setCasualTouched(false);
    setFormalTouched(false);
  }, [voiceProfile]);

  const loadWritingBridgeData = useCallback(async () => {
    try {
      const [tonesRes, snipRes, aiRes] = await Promise.all([
        rpcWritingTones(bridge),
        rpcSnippetsList(bridge),
        rpcAIConnectionsList(bridge),
      ]);
      if (tonesRes.tones.length > 0) setToneStarters(tonesRes.tones);
      setSnippets(snipRes);
      setAiList(aiRes);
    } catch {
      // Keep fallback data
    }
  }, [bridge]);

  useEffect(() => {
    void loadWritingBridgeData();
    const unsubDemo = subscribeDemoV14Store(bridge, () => void loadWritingBridgeData());
    const unsubBridge = bridge.onAny((n) => {
      if (n.method === 'ai.configChanged' || n.method === 'ai.healthChanged' || n.method === 'settings.updated') {
        void loadWritingBridgeData();
      }
    });
    return () => {
      unsubDemo();
      unsubBridge();
    };
  }, [bridge, loadWritingBridgeData]);

  // BUG-7 FIX: Auto-update untouched casual & formal sign-offs as fullName changes
  const handleFullNameChange = (nextName: string): void => {
    const prevAutoCasual = defaultCasualSignOffForName(fullName);
    const prevAutoFormal = defaultFormalSignOffForName(fullName);
    setFullName(nextName);
    if (!casualTouched && (!casualSignOff.trim() || casualSignOff.trim() === prevAutoCasual)) {
      setCasualSignOff(defaultCasualSignOffForName(nextName));
    }
    if (!formalTouched && (!formalSignOff.trim() || formalSignOff.trim() === prevAutoFormal)) {
      setFormalSignOff(defaultFormalSignOffForName(nextName));
    }
  };

  const baselineCasual = signOffToSingleLine(voiceProfile.casualSignOff);
  const baselineFormal = signOffToSingleLine(voiceProfile.formalSignOff);
  const profileDirty =
    fullName !== voiceProfile.fullName ||
    casualSignOff !== baselineCasual ||
    formalSignOff !== baselineFormal ||
    styleNotes !== voiceProfile.style;
  const canSaveProfile =
    fullName.trim().length > 0 &&
    casualSignOff.trim().length > 0 &&
    formalSignOff.trim().length > 0 &&
    profileDirty &&
    !savingProfile;

  const handleSaveProfile = async (): Promise<void> => {
    if (!canSaveProfile) return;
    setSavingProfile(true);
    try {
      const firstName = fullName.trim().split(/\s+/)[0] || fullName.trim();
      await saveVoiceProfile({
        ...voiceProfile,
        name: firstName,
        fullName: fullName.trim(),
        casualSignOff: normalizeSignOffForSave(casualSignOff),
        formalSignOff: normalizeSignOffForSave(formalSignOff),
        style: styleNotes.trim(),
      });
    } finally {
      setSavingProfile(false);
    }
  };

  const handleCancelProfile = (): void => {
    setFullName(voiceProfile.fullName);
    setCasualSignOff(baselineCasual);
    setFormalSignOff(baselineFormal);
    setStyleNotes(voiceProfile.style);
    setCasualTouched(false);
    setFormalTouched(false);
  };

  const handlePickTone = async (starter: WritingToneStarter): Promise<void> => {
    setStyleNotes(starter.styleText);
    await patchV14({ writingTonePreset: starter.id });
    if (fullName.trim() && casualSignOff.trim() && formalSignOff.trim()) {
      const firstName = fullName.trim().split(/\s+/)[0] || fullName.trim();
      await saveVoiceProfile({
        ...voiceProfile,
        name: firstName,
        fullName: fullName.trim(),
        casualSignOff: normalizeSignOffForSave(casualSignOff),
        formalSignOff: normalizeSignOffForSave(formalSignOff),
        style: starter.styleText,
      });
    }
  };

  const handleSaveSnippet = async (): Promise<void> => {
    if (!snipName.trim() || !snipBody.trim() || savingSnippet) return;
    setSavingSnippet(true);
    try {
      await rpcSnippetsSave(bridge, {
        ...(editingSnippetId ? { id: editingSnippetId } : {}),
        name: snipName.trim(),
        shortcut: snipShortcut.trim(),
        body: snipBody.trim(),
      });
      setSnipName('');
      setSnipShortcut('');
      setSnipBody('');
      setEditingSnippetId(null);
      setAddingSnippet(false);
      await loadWritingBridgeData();
      pushToast({
        text: editingSnippetId ? 'Snippet updated' : 'Snippet saved',
        tone: 'done',
      });
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not save snippet.',
        tone: 'failed',
      });
    } finally {
      setSavingSnippet(false);
    }
  };

  const handleStartEditSnippet = (snippet: ReplySnippet): void => {
    setEditingSnippetId(snippet.id);
    setSnipName(snippet.name);
    setSnipShortcut(snippet.shortcut);
    setSnipBody(snippet.body);
    setAddingSnippet(true);
  };

  const handleDeleteSnippet = async (id: string): Promise<void> => {
    try {
      await rpcSnippetsDelete(bridge, id);
      if (editingSnippetId === id) {
        setEditingSnippetId(null);
        setAddingSnippet(false);
      }
      await loadWritingBridgeData();
    } catch (err) {
      pushToast({
        text: err instanceof Error ? err.message : 'Could not delete snippet.',
        tone: 'failed',
      });
    }
  };

  const activeToneStarter = useMemo(
    () =>
      toneStarters.find((t) => t.id === v14Prefs.writingTonePreset) ??
      toneStarters[0] ??
      WRITING_TONE_STARTERS[0],
    [toneStarters, v14Prefs.writingTonePreset]
  );

  const activeWriterLabel = useMemo(() => {
    const target = aiList?.routing.writer;
    if (target?.kind === 'connection') {
      const conn = aiList?.connections.find((c) => c.id === target.connectionId);
      if (conn) return `${conn.name} · ${conn.writerModel}`;
    }
    return 'Automatic (Subscription CLI / Built-in)';
  }, [aiList]);

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');
  const writingChanged = isVisualTabChanged(preferences, v14Prefs, 'writing');

  return (
    <div
      style={{ display: 'flex', flexDirection: 'column', gap: SPACE.l }}
      onKeyDown={(e) => {
        if ((e.ctrlKey || e.metaKey) && e.key === 'Enter' && canSaveProfile) {
          e.preventDefault();
          void handleSaveProfile();
        }
      }}
    >
      {/* Active AI Engine Summary Strip */}
      <div
        data-testid="writing-active-ai-strip"
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          gap: SPACE.m,
          flexWrap: 'wrap',
          padding: `${SPACE.s + 2}px ${SPACE.m}px`,
          borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
          backgroundColor: rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.14 : 0.08)),
          border: `1px solid ${rgbaToCss(withAlpha(ink.accent, 0.28))}`,
        }}
      >
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
          <KitIcon name="ai" size={15} color={rgbaToCss(ink.accentText)} />
          <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.primary) }}>
            Active AI Writer: <strong>{activeWriterLabel}</strong>
          </span>
        </div>
        {onNavigateTab && (
          <TextButton
            title="Configure AI →"
            tone="accent"
            onClick={() => onNavigateTab('ai')}
          />
        )}
      </div>

      {/* Tone Starter Chips & Live Reply Preview */}
      <SettingsCardSection
        icon="sparkles"
        title="Writing tone & live preview"
        subtitle="Pick a tone starter or customize your style notes below. Nothing is ever sent without your click."
      >
        <div
          data-testid="writing-tone-chips"
          role="radiogroup"
          aria-label="Writing tone starter"
          style={{ display: 'flex', flexWrap: 'wrap', gap: SPACE.s }}
        >
          {toneStarters.map((starter) => {
            const active = v14Prefs.writingTonePreset === starter.id;
            return (
              <button
                key={starter.id}
                type="button"
                role="radio"
                aria-checked={active}
                onClick={() => void handlePickTone(starter)}
                className="woozy-focusable"
                style={{
                  display: 'inline-flex',
                  alignItems: 'center',
                  gap: 6,
                  padding: '6px 12px',
                  borderRadius: ink.style.squareShapes ? 0 : 9999,
                  border: active
                    ? `1.5px solid ${rgbaToCss(ink.accent)}`
                    : `1px solid ${rgbaToCss(ink.rule)}`,
                  backgroundColor: active
                    ? rgbaToCss(withAlpha(ink.accent, ink.isDark ? 0.2 : 0.12))
                    : rgbaToCss(ink.paper),
                  color: rgbaToCss(active ? ink.accentText : ink.primary),
                  fontSize: 12.5,
                  fontWeight: active ? 600 : 500,
                  cursor: 'pointer',
                }}
              >
                <span>{starter.title}</span>
              </button>
            );
          })}
        </div>

        <WritingLiveReplyPreview
          fullName={fullName}
          casualSignOff={casualSignOff}
          formalSignOff={formalSignOff}
          toneStarter={activeToneStarter}
        />

        <VisualCardDivider />

        <VisualToggleRow
          icon="userCheck"
          title="Sent-mail voice matching"
          switchTitle="Enable sent-mail voice matching"
          subtitle="Samples your real sent emails locally from mail.db so drafted replies match your phrasing."
          checked={v14Prefs.sentMailVoiceMatching}
          onChange={(checked) => {
            void patchV14({ sentMailVoiceMatching: checked });
            void rpcAIRoutingSet(bridge, { sentMailVoiceMatching: checked }).catch(() => {});
          }}
        />

        {v14Prefs.sentMailVoiceMatching && (
          <SettingRow label="Voice sample count">
            <VisualPillBar<string>
              label="Sent-mail voice samples"
              value={String(v14Prefs.voiceSampleCount)}
              options={[
                { value: '0', label: 'Off (0)' },
                { value: '2', label: '2 emails' },
                { value: '3', label: '3 emails' },
                { value: '5', label: '5 emails' },
              ]}
              onChange={(val) => {
                const count = Number(val);
                void patchV14({ voiceSampleCount: count });
                void rpcAIRoutingSet(bridge, { voiceSampleCount: count }).catch(() => {});
              }}
            />
          </SettingRow>
        )}

        <VisualToggleRow
          icon="message"
          title="Cross-thread context"
          switchTitle="Include cross-thread context"
          subtitle="References up to 4 recent threads with the same sender when drafting replies."
          checked={v14Prefs.includeCrossThreadContext}
          onChange={(checked) => {
            void patchV14({ includeCrossThreadContext: checked });
            void rpcAIRoutingSet(bridge, { includeCrossThreadContext: checked }).catch(() => {});
          }}
        />

        <VisualToggleRow
          icon="zap"
          title="Pre-draft replies ahead"
          switchTitle="Write replies ahead"
          subtitle="Prepares a draft when an email needs you. Never sends anything automatically."
          checked={preferences.draftsAhead}
          onChange={(checked) => void updatePreferences({ draftsAhead: checked })}
        />
      </SettingsCardSection>

      {/* Your Identity Card */}
      <SettingsCardSection
        icon="writing"
        title="Whose mail is this?"
        subtitle="Replies are drafted in your name and signed the way you sign."
      >
        <SettingRow label="Your name">
          <LineField
            label="Your name"
            value={fullName}
            onChange={handleFullNameChange}
            placeholder="First and last name"
          />
        </SettingRow>

        <SettingRow label="Casual sign-off" note="Comma separates closing and name into two lines on save.">
          <LineField
            label="Casual sign-off"
            value={casualSignOff}
            onChange={(val) => {
              setCasualTouched(true);
              setCasualSignOff(val);
            }}
            placeholder="Cheers, Alex"
          />
        </SettingRow>

        <SettingRow label="Formal sign-off">
          <LineField
            label="Formal sign-off"
            value={formalSignOff}
            onChange={(val) => {
              setFormalTouched(true);
              setFormalSignOff(val);
            }}
            placeholder="Kind Regards, Alex Chen"
          />
        </SettingRow>

        <SettingRow
          label="Writing style notes"
          note="In your own words. Drafts are written to sound like this."
        >
          <LineField
            label="Writing style notes"
            value={styleNotes}
            onChange={(val) => {
              setStyleNotes(val);
              if (!toneStarters.some((t) => t.styleText === val)) {
                void patchV14({ writingTonePreset: 'custom' as WritingTonePreset });
              }
            }}
            typeStyle="note"
            maxLines={6}
            placeholder="A few lines on how your emails sound"
          />
        </SettingRow>

        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, paddingTop: SPACE.xs }}>
          <MailButton
            title={savingProfile ? 'Saving…' : 'Save'}
            busy={savingProfile}
            disabled={!canSaveProfile}
            help="Save writing profile, Ctrl+Enter"
            onClick={() => void handleSaveProfile()}
          />
          {profileDirty && (
            <TextButton
              title="Cancel"
              tone="quiet"
              size="regular"
              help="Revert unsaved profile changes"
              onClick={handleCancelProfile}
            />
          )}
        </div>
      </SettingsCardSection>

      {/* Bridge-Backed Reply Snippets Card (BUG-2 fix — supports Add, Inline Edit, Delete) */}
      <SettingsCardSection
        icon="message"
        title="Reply snippets"
        subtitle="Stored in snippets.json via WoozyMailBridge. Type a shortcut like ;cal while composing or pick from Ctrl+K."
        testId="writing-snippets-card"
      >
        {snippets.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            {snippets.map((s) => (
              <div
                key={s.id}
                data-testid={`snippet-row-${s.id}`}
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: SPACE.m,
                  padding: SPACE.m,
                  borderRadius: ink.style.squareShapes ? 0 : ink.radius.card,
                  backgroundColor: rgbaToCss(ink.paper),
                  border: `1px solid ${rgbaToCss(ink.rule)}`,
                }}
              >
                <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                    <span style={{ fontFamily: noteSemi.fontFamily, fontSize: noteSemi.fontSizePx, fontWeight: 600, color: rgbaToCss(ink.primary) }}>
                      {s.name}
                    </span>
                    {s.shortcut && (
                      <code style={{ fontFamily: 'var(--font-mono)', fontSize: 12, color: rgbaToCss(ink.accentText) }}>
                        {s.shortcut}
                      </code>
                    )}
                  </div>
                  <span style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
                    {s.body}
                  </span>
                </div>
                <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                  <TextButton
                    title="Edit"
                    tone="accent"
                    onClick={() => handleStartEditSnippet(s)}
                  />
                  <TextButton
                    title="Remove"
                    tone="quiet"
                    onClick={() => void handleDeleteSnippet(s.id)}
                  />
                </div>
              </div>
            ))}
          </div>
        )}

        {addingSnippet ? (
          <div
            data-testid="snippet-editor-form"
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              padding: SPACE.m,
              borderRadius: ink.style.squareShapes ? 0 : ink.radius.card,
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <div style={{ display: 'flex', gap: SPACE.m }}>
              <div style={{ flex: 1 }}>
                <LineField
                  label="Snippet name"
                  value={snipName}
                  onChange={setSnipName}
                  placeholder="Snippet name"
                />
              </div>
              <div style={{ width: 130 }}>
                <LineField
                  label="Shortcut"
                  value={snipShortcut}
                  onChange={setSnipShortcut}
                  placeholder=";thanks"
                />
              </div>
            </div>
            <BoxField
              label="Snippet text"
              value={snipBody}
              onChange={setSnipBody}
              multiline
              rows={2}
              placeholder="Text to insert when expanded"
            />
            <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l }}>
              <MailButton
                title={editingSnippetId ? 'Save snippet' : 'Add snippet'}
                size="compact"
                busy={savingSnippet}
                disabled={!snipName.trim() || !snipBody.trim() || savingSnippet}
                onClick={() => void handleSaveSnippet()}
              />
              <TextButton
                title="Cancel"
                tone="quiet"
                onClick={() => {
                  setAddingSnippet(false);
                  setEditingSnippetId(null);
                  setSnipName('');
                  setSnipShortcut('');
                  setSnipBody('');
                }}
              />
            </div>
          </div>
        ) : (
          <div>
            <TextButton
              title="Add snippet"
              tone="accent"
              icon="plus"
              onClick={() => {
                setEditingSnippetId(null);
                setSnipName('');
                setSnipShortcut('');
                setSnipBody('');
                setAddingSnippet(true);
              }}
            />
          </div>
        )}
      </SettingsCardSection>

      <ResetRow
        changed={writingChanged}
        onReset={() => {
          void resetSettingsTab('writing');
          void patchV14({
            writingTonePreset: DEFAULT_V14_PREFERENCES.writingTonePreset,
            sentMailVoiceMatching: DEFAULT_V14_PREFERENCES.sentMailVoiceMatching,
            voiceSampleCount: DEFAULT_V14_PREFERENCES.voiceSampleCount,
            includeCrossThreadContext: DEFAULT_V14_PREFERENCES.includeCrossThreadContext,
          });
        }}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 8. Shortcuts Tab (Searchable Windows Reference with Modifier Aliases & Category Pills — ZERO ⌘!)
// ---------------------------------------------------------------------------

type ShortcutCategory = 'all' | 'everywhere' | 'home' | 'mail' | 'calendar' | 'tasks' | 'todobar';

interface ShortcutGroupDef {
  readonly category: Exclude<ShortcutCategory, 'all'>;
  readonly title: string;
  readonly rows: ReadonlyArray<{ readonly keys: readonly string[]; readonly action: string }>;
}

const WINDOWS_SHORTCUT_GROUPS: readonly ShortcutGroupDef[] = [
  {
    category: 'everywhere',
    title: 'Everywhere',
    rows: [
      { keys: ['Ctrl+,'], action: 'Settings' },
      { keys: ['Ctrl+N'], action: 'New email, or a new event while Calendar is on show' },
      { keys: ['Ctrl+Shift+N'], action: 'New event, or a new email while Calendar is on show' },
      { keys: ['Ctrl+K'], action: 'Command bar' },
      { keys: ['Ctrl+F'], action: 'Find: mail, an event or a project, by what is on show' },
      { keys: ['Ctrl+R'], action: 'Refresh what is on show' },
      { keys: ['Ctrl+Z'], action: 'Undo, while a toast offers it' },
      { keys: ['Ctrl+0'], action: 'Show Home, when Home is on' },
      { keys: ['Ctrl+1'], action: 'Show Mail' },
      { keys: ['Ctrl+2'], action: 'Show Calendar' },
      { keys: ['Ctrl+3'], action: 'Show Tasks' },
      { keys: ['Ctrl+['], action: 'Previous day, week or month in Calendar' },
      { keys: ['Ctrl+]'], action: 'Next day, week or month in Calendar' },
      { keys: ['Ctrl+P'], action: 'Print open email' },
      { keys: ['?'], action: 'Show keyboard shortcuts for what is on show' },
      { keys: ['Alt+Space'], action: 'Show or hide the Floating To-Do Bar, from any app' },
      { keys: ['Alt+F4'], action: 'Close Woozy Mail window' },
    ],
  },
  {
    category: 'home',
    title: 'Home',
    rows: [
      { keys: ['J', 'K'], action: 'Move through Needs you cards (or ↑ / ↓)' },
      { keys: ['Enter'], action: 'Open focused card in Mail' },
      { keys: ['Esc'], action: 'Clear focus, then switch to Mail' },
    ],
  },
  {
    category: 'mail',
    title: 'Mail list & Open email',
    rows: [
      { keys: ['J', 'K'], action: 'Select next or previous thread (or ↑ / ↓)' },
      { keys: ['Enter'], action: 'Open selected thread' },
      { keys: ['/'], action: 'Focus inbox search' },
      { keys: ['N'], action: 'Open next email needing you' },
      { keys: ['E'], action: 'Archive thread (never deletes)' },
      { keys: ['S'], action: 'Star or remove star' },
      { keys: ['U'], action: 'Mark as unread' },
      { keys: ['B'], action: 'Snooze thread' },
      { keys: ['H'], action: 'Mark as handled' },
      { keys: ['W'], action: 'Remind me if no reply' },
      { keys: ['R'], action: 'Reply to thread' },
      { keys: ['F'], action: 'Forward thread' },
      { keys: ['T'], action: 'Add task from email (Alt+Click edits first)' },
      { keys: ['Ctrl+Enter'], action: 'Send reply or new email' },
      { keys: ['Ctrl+Shift+Enter'], action: 'Open Send later menu' },
      { keys: ['Esc'], action: 'Close reply pane or close thread' },
    ],
  },
  {
    category: 'calendar',
    title: 'Calendar',
    rows: [
      { keys: ['J', 'K'], action: 'Next or previous period' },
      { keys: ['←', '→'], action: 'Move focused day backward or forward' },
      { keys: ['↑', '↓'], action: 'Previous or next event (or week in Month)' },
      { keys: ['T'], action: 'Jump to Today' },
      { keys: ['D', 'W', 'M'], action: 'Switch to Day, Week, or Month view' },
      { keys: ['N'], action: 'New event' },
      { keys: ['Enter'], action: 'Edit selected event' },
      { keys: ['Ctrl+Enter'], action: 'Save open event form' },
      { keys: ['Ctrl+D'], action: 'Duplicate selected event' },
      { keys: ['Del'], action: 'Delete selected editable event' },
      { keys: ['Esc'], action: 'Close event card or form' },
    ],
  },
  {
    category: 'tasks',
    title: 'Tasks',
    rows: [{ keys: ['Esc'], action: 'Close step card or sort preview' }],
  },
  {
    category: 'todobar',
    title: 'Floating To-Do Bar',
    rows: [
      { keys: ['Alt+Space'], action: 'Toggle To-Do Bar and focus Quick Add' },
      { keys: ['Enter'], action: 'Add typed task (Today or Later by date)' },
      { keys: ['Ctrl+Enter'], action: 'Force-add to Today (or promote Sticky line)' },
      { keys: ['Shift+Enter'], action: 'Append line to Daily Sticky Journal' },
      { keys: ['Tab', 'Shift+Tab'], action: 'Nest or un-nest focused task as subtask' },
      { keys: ['Ctrl+[', 'Ctrl+]'], action: 'Step Daily Sticky Journal backward or forward' },
      { keys: ['Esc'], action: 'Collapse panel back to compact pill' },
    ],
  },
];

const SHORTCUT_ALIASES: Record<string, readonly string[]> = {
  ctrl: ['ctrl', 'control', 'cmd', 'command'],
  alt: ['alt', 'opt', 'option'],
  shift: ['shift'],
  enter: ['enter', 'return'],
  esc: ['esc', 'escape'],
  del: ['del', 'delete', 'backspace'],
  space: ['space', 'spacebar'],
};

function expandShortcutToken(tok: string): readonly string[] {
  for (const group of Object.values(SHORTCUT_ALIASES)) {
    if (group.includes(tok)) return group;
  }
  return [tok];
}

export function ShortcutsTab(): React.ReactElement {
  const ink = useInk();
  const [filterText, setFilterText] = useState('');
  const [category, setCategory] = useState<ShortcutCategory>('all');
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const smallTypo = resolveRoleTypography(ink, 'small', 400, 'body');

  const totalCount = useMemo(
    () => WINDOWS_SHORTCUT_GROUPS.reduce((sum, g) => sum + g.rows.length, 0),
    []
  );

  const filteredGroups = useMemo(() => {
    const tokens = filterText
      .trim()
      .toLowerCase()
      .split(/\s+/)
      .filter(Boolean);

    return WINDOWS_SHORTCUT_GROUPS.filter(
      (g) => category === 'all' || g.category === category
    )
      .map((g) => {
        if (tokens.length === 0) return g;
        const matchedRows = g.rows.filter((row) => {
          const hay = `${g.title} ${row.keys.join(' ')} ${row.action}`.toLowerCase();
          return tokens.every((tok) =>
            expandShortcutToken(tok).some((variant) => hay.includes(variant))
          );
        });
        return { ...g, rows: matchedRows };
      })
      .filter((g) => g.rows.length > 0);
  }, [filterText, category]);

  const shownCount = useMemo(
    () => filteredGroups.reduce((sum, g) => sum + g.rows.length, 0),
    [filteredGroups]
  );

  return (
    <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>
      {/* Filter input + category pills */}
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
        <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
          <div
            style={{
              flex: 1,
              display: 'flex',
              alignItems: 'center',
              gap: SPACE.s,
              padding: '6px 10px',
              borderRadius: ink.style.squareShapes ? 0 : Math.max(ink.radius.compact, 8),
              backgroundColor: rgbaToCss(ink.paper),
              border: `1px solid ${rgbaToCss(ink.rule)}`,
            }}
          >
            <KitIcon name="search" size={14} color={rgbaToCss(ink.secondary)} />
            <input
              data-testid="shortcuts-filter-input"
              type="text"
              aria-label="Filter keyboard shortcuts"
              value={filterText}
              onChange={(e) => setFilterText(e.target.value)}
              placeholder="Filter shortcuts or keys (e.g. ctrl, alt+space, snooze, del)…"
              style={{
                flex: 1,
                border: 'none',
                outline: 'none',
                background: 'transparent',
                fontFamily: smallTypo.fontFamily,
                fontSize: smallTypo.fontSizePx,
                color: rgbaToCss(ink.primary),
              }}
            />
            {filterText && (
              <TextButton title="×" tone="quiet" onClick={() => setFilterText('')} />
            )}
          </div>
          <SettingsBadgePill label="Custom remapping coming soon" tone="neutral" />
        </div>

        <VisualPillBar<ShortcutCategory>
          label="Shortcut categories"
          value={category}
          options={[
            { value: 'all', label: 'All' },
            { value: 'everywhere', label: 'Everywhere' },
            { value: 'home', label: 'Home' },
            { value: 'mail', label: 'Mail' },
            { value: 'calendar', label: 'Calendar' },
            { value: 'tasks', label: 'Tasks' },
            { value: 'todobar', label: 'To-Do Bar' },
          ]}
          onChange={setCategory}
        />

        <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: SPACE.s }}>
          <span style={{ fontFamily: smallTypo.fontFamily, fontSize: smallTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
            Showing {shownCount} of {totalCount} Windows shortcuts. Shortcuts can&apos;t be changed yet.
          </span>
          {(filterText || category !== 'all') && (
            <TextButton
              title="Clear filter"
              tone="accent"
              onClick={() => {
                setFilterText('');
                setCategory('all');
              }}
            />
          )}
        </div>
      </div>

      {filteredGroups.length === 0 ? (
        <SettingsCardSection title="No matching shortcuts">
          <span style={{ fontFamily: noteTypo.fontFamily, fontSize: noteTypo.fontSizePx, color: rgbaToCss(ink.secondary) }}>
            Try searching for Ctrl, Alt+Space, Archive, Reply, or Del.
          </span>
        </SettingsCardSection>
      ) : (
        filteredGroups.map((group) => (
          <SettingsCardSection
            key={group.title}
            title={group.title}
            trailing={<SettingsBadgePill label={String(group.rows.length)} tone="neutral" />}
          >
            {group.rows.map((row) => (
              <div
                key={`${group.title}-${row.keys.join('-')}-${row.action}`}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: SPACE.l,
                }}
              >
                <div
                  style={{
                    width: 158,
                    flexShrink: 0,
                    display: 'flex',
                    alignItems: 'center',
                    gap: SPACE.xs + 2,
                    flexWrap: 'wrap',
                  }}
                >
                  {row.keys.map((k) => (
                    <KeyCap key={k} text={k} variant="badge" />
                  ))}
                </div>
                <span
                  style={{
                    flex: 1,
                    minWidth: 0,
                    fontFamily: noteTypo.fontFamily,
                    fontSize: noteTypo.fontSizePx,
                    lineHeight: noteTypo.lineHeightCss,
                    color: rgbaToCss(ink.primary),
                  }}
                >
                  {row.action}
                </span>
              </div>
            ))}
          </SettingsCardSection>
        ))
      )}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Router component for the active Settings tab
// ---------------------------------------------------------------------------

export function SettingsTabBody({
  tab,
  onNavigateTab,
  onReplayFtue,
  onAiStateChanged,
}: {
  readonly tab: VisualSettingsTab;
  readonly onNavigateTab?: (tab: VisualSettingsTab) => void;
  readonly onReplayFtue?: () => void;
  readonly onAiStateChanged?: () => void;
}): React.ReactElement {
  switch (tab) {
    case 'general':
      return <GeneralTab onNavigateTab={onNavigateTab} onReplayFtue={onReplayFtue} />;
    case 'accounts':
      return <AccountsTab />;
    case 'ai':
      return <AIConnectionsTab onHealthOrConfigChanged={onAiStateChanged} />;
    case 'mail':
      return <MailTab onNavigateTab={onNavigateTab} />;
    case 'calendar':
      return <CalendarTab onNavigateTab={onNavigateTab} />;
    case 'tasks':
      return <TasksTab />;
    case 'writing':
      return <WritingTab onNavigateTab={onNavigateTab} />;
    case 'appearance':
      return <AppearanceTab />;
    case 'shortcuts':
      return <ShortcutsTab />;
  }
}
