// All 8 Settings tab bodies (General, Accounts, Mail, Calendar, Tasks, Writing, Appearance, Shortcuts) wired to AppContext & Windows desktop APIs.
import React, { useEffect, useMemo, useState } from 'react';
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
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { SPACE, STROKE } from '../../theme/types';
import type { Preferences, SettingsTab, TableSortField } from '../../types/models';
import { MailAccountsPanel } from '../accounts/MailAccountsPanel';
import { AppearanceTab } from './AppearanceTab';
import {
  buildHourOptions,
  isTabChanged,
  ResetRow,
  SETTING_LABEL_WIDTH,
  SettingRow,
  SettingsSection,
} from './SettingsChrome';

// ---------------------------------------------------------------------------
// Constants
// ---------------------------------------------------------------------------

const SECOND_TIME_ZONES: ReadonlyArray<{ id: string; label: string }> = [
  { id: 'America/Los_Angeles', label: 'San Francisco (SF)' },
  { id: 'America/New_York', label: 'New York (NYC)' },
  { id: 'Europe/London', label: 'London (LON)' },
  { id: 'Europe/Berlin', label: 'Berlin / Paris (CET)' },
  { id: 'Asia/Dubai', label: 'Dubai (DXB)' },
  { id: 'Asia/Kolkata', label: 'India (IST)' },
  { id: 'Asia/Singapore', label: 'Singapore (SGP)' },
  { id: 'Asia/Tokyo', label: 'Tokyo (TYO)' },
  { id: 'Australia/Sydney', label: 'Sydney (SYD)' },
  { id: 'Pacific/Auckland', label: 'Auckland (AKL)' },
  { id: 'UTC', label: 'UTC' },
];

type AiEngineChoice = 'claude' | 'local' | 'plain';

const AI_ENGINE_KEY = 'woozy.aiEngine';
const LOCAL_AI_ENDPOINT_KEY = 'woozy.localAiEndpoint';
const LOCAL_AI_MODEL_KEY = 'woozy.localAiModel';
const DEFAULT_LOCAL_AI_ENDPOINT = 'http://127.0.0.1:11434/v1';
const DEFAULT_LOCAL_AI_MODEL = 'qwen2.5:7b';
const TODOBAR_VISIBLE_FALLBACK_KEY = 'woozy.todobar.visible';

function readStorage(key: string, fallback: string): string {
  try {
    if (typeof window === 'undefined') return fallback;
    return window.localStorage.getItem(key) ?? fallback;
  } catch {
    return fallback;
  }
}

function writeStorage(key: string, value: string): void {
  try {
    if (typeof window !== 'undefined') window.localStorage.setItem(key, value);
  } catch {
    // Ignore storage errors
  }
}

function removeStorage(key: string): void {
  try {
    if (typeof window !== 'undefined') window.localStorage.removeItem(key);
  } catch {
    // Ignore storage errors
  }
}

function isLocalhostEndpoint(raw: string): boolean {
  try {
    const u = new URL(raw.trim());
    const h = u.hostname.toLowerCase();
    return (
      (u.protocol === 'http:' || u.protocol === 'https:') &&
      (h === 'localhost' || h === '127.0.0.1' || h === '::1')
    );
  } catch {
    return false;
  }
}

// ---------------------------------------------------------------------------
// 1. General Tab
// ---------------------------------------------------------------------------

export function GeneralTab(): React.ReactElement {
  const {
    activePlace,
    setActivePlace,
    preferences,
    uiSettings,
    updatePreferences,
    updateUiSettings,
    resetSettingsTab,
  } = useApp();

  const [todoBarState, setTodoBarState] = useState<TodoBarState | null>(null);
  const [todoBarFallbackOn, setTodoBarFallbackOn] = useState<boolean>(
    () => readStorage(TODOBAR_VISIBLE_FALLBACK_KEY, 'true') !== 'false'
  );
  const [launchAtLogin, setLaunchAtLogin] = useState<boolean>(false);
  const [hasLaunchAtLoginApi, setHasLaunchAtLoginApi] = useState<boolean>(false);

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
    if (plat && typeof plat !== 'string' && typeof plat.getLaunchAtLogin === 'function') {
      setHasLaunchAtLoginApi(true);
      void plat
        .getLaunchAtLogin()
        .then((res) => setLaunchAtLogin(Boolean(res.enabled)))
        .catch(() => {});
    }
  }, []);

  const opensOnOptions = useMemo<MenuOption[]>(() => {
    const all: Array<{ value: Preferences['opensOn']; label: string; enabled: boolean }> = [
      { value: 'home', label: 'Home', enabled: uiSettings.homeShown },
      { value: 'mail', label: 'Mail', enabled: true },
      { value: 'calendar', label: 'Calendar', enabled: preferences.showsCalendar },
      { value: 'tasks', label: 'Tasks', enabled: preferences.showsTasks },
      { value: 'lastUsed', label: 'Where you left off', enabled: true },
    ];
    return all.filter((o) => o.enabled).map(({ value, label }) => ({ value, label }));
  }, [uiSettings.homeShown, preferences.showsCalendar, preferences.showsTasks]);

  const effectiveOpensOn = opensOnOptions.some((o) => o.value === preferences.opensOn)
    ? preferences.opensOn
    : 'mail';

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
    writeStorage(TODOBAR_VISIBLE_FALLBACK_KEY, String(next));
  };

  const handleToggleLaunchAtLogin = async (next: boolean): Promise<void> => {
    setLaunchAtLogin(next);
    const plat = window.woozy?.platform;
    if (plat && typeof plat !== 'string' && typeof plat.setLaunchAtLogin === 'function') {
      const res = await plat.setLaunchAtLogin(next);
      setLaunchAtLogin(res.enabled);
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

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <SettingsSection title="Opening">
        <SettingRow label="Opens on">
          <MenuWord
            label="Opens on"
            value={effectiveOpensOn}
            options={opensOnOptions}
            onChange={(val) =>
              void updatePreferences({ opensOn: val as Preferences['opensOn'] })
            }
          />
        </SettingRow>
        <SettingRow
          label="Home"
          note="A screen of the day's top things, first in the places at the left."
        >
          <SwitchToggle
            title="Show Home screen"
            checked={uiSettings.homeShown}
            onChange={(checked) => {
              void updateUiSettings({ homeShown: checked });
              if (!checked && activePlace === 'home') {
                setActivePlace('mail');
              }
            }}
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Places">
        <SettingRow
          label="Calendar"
          note="Off, Calendar leaves the rail, menus and the command bar."
        >
          <SwitchToggle
            title="Show Calendar"
            checked={preferences.showsCalendar}
            onChange={(checked) => void updatePreferences({ showsCalendar: checked })}
          />
        </SettingRow>
        <SettingRow label="Tasks" note="Off, Tasks leaves the same places.">
          <SwitchToggle
            title="Show Tasks"
            checked={preferences.showsTasks}
            onChange={(checked) => void updatePreferences({ showsTasks: checked })}
          />
        </SettingRow>
        <SettingRow
          label="Projects in rail"
          note="Your active projects under Tasks, a click from each one's tree."
          disabled={!preferences.showsTasks}
        >
          <SwitchToggle
            title="Show projects in rail"
            checked={preferences.railProjects}
            disabled={!preferences.showsTasks}
            onChange={(checked) => void updatePreferences({ railProjects: checked })}
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Notifications">
        <SettingRow label="Windows toasts for">
          <MenuWord
            label="Windows toasts for"
            value={preferences.notifications}
            options={[
              { value: 'needsYou', label: 'Mail that needs you' },
              { value: 'allUnread', label: 'All unread mail' },
              { value: 'off', label: 'Off' },
            ]}
            onChange={(val) =>
              void updatePreferences({ notifications: val as Preferences['notifications'] })
            }
          />
        </SettingRow>
        <SettingRow
          label="Quiet hours"
          note="No toast banners in these hours. The taskbar badge still counts."
          disabled={preferences.notifications === 'off'}
        >
          <SwitchToggle
            title="Keep quiet at night"
            checked={preferences.quietHours}
            disabled={preferences.notifications === 'off'}
            onChange={(checked) => void updatePreferences({ quietHours: checked })}
          />
        </SettingRow>
        {preferences.quietHours && preferences.notifications !== 'off' && (
          <>
            <SettingRow label="From">
              <MenuWord
                label="Quiet hours from"
                value={String(preferences.quietFrom)}
                options={quietHoursOptions}
                onChange={(val) => void updatePreferences({ quietFrom: Number(val) })}
              />
            </SettingRow>
            <SettingRow label="Until">
              <MenuWord
                label="Quiet hours until"
                value={String(preferences.quietTo)}
                options={quietHoursOptions}
                onChange={(val) => void updatePreferences({ quietTo: Number(val) })}
              />
            </SettingRow>
          </>
        )}
        <SettingRow label="Events">
          <SwitchToggle
            title="Alert before each event"
            checked={preferences.eventAlerts}
            onChange={(checked) => void updatePreferences({ eventAlerts: checked })}
          />
        </SettingRow>
        {preferences.eventAlerts && (
          <>
            <SettingRow label="Alert" note="For events that set no alert of their own.">
              <MenuWord
                label="Alert before event"
                value={String(preferences.eventAlertMinutes)}
                options={[
                  { value: '5', label: '5 min before' },
                  { value: '10', label: '10 min before' },
                  { value: '15', label: '15 min before' },
                  { value: '30', label: '30 min before' },
                ]}
                onChange={(val) =>
                  void updatePreferences({
                    eventAlertMinutes: Number(val) as Preferences['eventAlertMinutes'],
                  })
                }
              />
            </SettingRow>
            <SettingRow label="All-day events">
              <SwitchToggle
                title="Alert that morning"
                checked={preferences.allDayMorning}
                onChange={(checked) => void updatePreferences({ allDayMorning: checked })}
              />
            </SettingRow>
            {preferences.allDayMorning && (
              <SettingRow label="At">
                <MenuWord
                  label="All-day alert hour"
                  value={String(preferences.allDayHour)}
                  options={allDayHourOptions}
                  onChange={(val) => void updatePreferences({ allDayHour: Number(val) })}
                />
              </SettingRow>
            )}
          </>
        )}
        <SettingRow label="Tasks" note="At the time a task for today is due.">
          <SwitchToggle
            title="Remind me"
            checked={preferences.taskReminders}
            onChange={(checked) => void updatePreferences({ taskReminders: checked })}
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Taskbar and To-Do Bar">
        <SettingRow label="Taskbar badge">
          <MenuWord
            label="Taskbar badge"
            value={preferences.dockBadge}
            options={[
              { value: 'needsYou', label: 'Unread mail that needs you' },
              { value: 'allUnread', label: 'All unread mail' },
              { value: 'off', label: 'No badge' },
            ]}
            onChange={(val) =>
              void updatePreferences({ dockBadge: val as Preferences['dockBadge'] })
            }
          />
        </SettingRow>
        <SettingRow
          label="To-Do Bar"
          note={
            todoBarState?.shortcutConflict
              ? `${todoBarShortcut} is claimed by another Windows app (like PowerToys Run). Open the To-Do Bar or pick a fallback shortcut.`
              : `Your tasks in a floating bar at the top of the screen. ${todoBarShortcut} opens it from any app.`
          }
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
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
        </SettingRow>
        {hasLaunchAtLoginApi && (
          <SettingRow label="Startup" note="Start Woozy Mail quietly when you sign in to Windows.">
            <SwitchToggle
              title="Launch at Windows login"
              checked={launchAtLogin}
              onChange={(checked) => void handleToggleLaunchAtLogin(checked)}
            />
          </SettingRow>
        )}
      </SettingsSection>

      <SettingsSection title="Time and updates">
        <SettingRow label="Clock">
          <MenuWord
            label="Clock"
            value={preferences.clock}
            options={[
              { value: 'twelveHour', label: '12-hour, 2:30 pm' },
              { value: 'twentyFourHour', label: '24-hour, 14:30' },
            ]}
            onChange={(val) =>
              void updatePreferences({ clock: val as Preferences['clock'] })
            }
          />
        </SettingRow>
        <SettingRow label="Updates" note="New versions come from GitHub releases.">
          <SwitchToggle
            title="Check for updates automatically"
            checked={preferences.checksForUpdates}
            onChange={(checked) => void updatePreferences({ checksForUpdates: checked })}
          />
        </SettingRow>
      </SettingsSection>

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
// 2. Accounts Tab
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
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <SettingsSection title="Sending">
        <SettingRow
          label="Send new mail from"
          note="Replies and forwards go from the account the email came to."
        >
          <MenuWord
            label="Send new mail from"
            value={effectiveFrom}
            options={fromOptions}
            onChange={(val) => void updatePreferences({ newMailFrom: val })}
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Your accounts">
        <MailAccountsPanel embedded />
      </SettingsSection>

      <ResetRow
        changed={isTabChanged(preferences, 'accounts')}
        onReset={() => void resetSettingsTab('accounts')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 3. Mail Tab
// ---------------------------------------------------------------------------

export function MailTab(): React.ReactElement {
  const { preferences, updatePreferences, resetSettingsTab } = useApp();

  const morningHours = useMemo(
    () => buildHourOptions(5, 12, preferences.clock),
    [preferences.clock]
  );
  const weekendHours = useMemo(
    () => buildHourOptions(6, 14, preferences.clock),
    [preferences.clock]
  );

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <SettingsSection title="Sending and replying">
        <SettingRow
          label="Undo send"
          note="How long you have to take an email back after clicking Send."
        >
          <MenuWord
            label="Undo send duration"
            value={String(preferences.undoSendSeconds)}
            options={[
              { value: '0', label: 'Off, send at once' },
              { value: '5', label: '5 seconds' },
              { value: '8', label: '8 seconds' },
              { value: '15', label: '15 seconds' },
              { value: '30', label: '30 seconds' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                undoSendSeconds: Number(val) as Preferences['undoSendSeconds'],
              })
            }
          />
        </SettingRow>

        <SettingRow
          label="Undo toast stays for"
          note="After Archive, Star, Snooze and other mail actions."
        >
          <MenuWord
            label="Undo toast duration"
            value={String(preferences.undoSeconds)}
            options={[
              { value: '5', label: '5 seconds' },
              { value: '7', label: '7 seconds' },
              { value: '10', label: '10 seconds' },
              { value: '15', label: '15 seconds' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                undoSeconds: Number(val) as Preferences['undoSeconds'],
              })
            }
          />
        </SettingRow>

        <SettingRow label="Reply default" note="What R and Reply do.">
          <MenuWord
            label="Reply default"
            value={preferences.replyDefault}
            options={[
              { value: 'replyAll', label: 'Reply all (everyone on the thread)' },
              { value: 'reply', label: 'Sender only' },
            ]}
            onChange={(val) =>
              void updatePreferences({ replyDefault: val as Preferences['replyDefault'] })
            }
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Reading">
        <SettingRow label="Mark read on open">
          <SwitchToggle
            title="Mark email as read when opened"
            checked={preferences.marksReadOnOpen}
            onChange={(checked) => void updatePreferences({ marksReadOnOpen: checked })}
          />
        </SettingRow>

        <SettingRow
          label="Remote images"
          note="Loading web pictures can let the sender see that you opened the email."
        >
          <MenuWord
            label="Remote images"
            value={preferences.remoteImages}
            options={[
              { value: 'block', label: 'Ask before loading' },
              { value: 'load', label: 'Always load' },
            ]}
            onChange={(val) =>
              void updatePreferences({ remoteImages: val as Preferences['remoteImages'] })
            }
          />
        </SettingRow>

        <SettingRow
          label="Trackers"
          note="Strips 1×1 tracking pixels before HTML email bodies render."
        >
          <SwitchToggle
            title="Block tracking pixels"
            checked={preferences.blockTrackers}
            onChange={(checked) => void updatePreferences({ blockTrackers: checked })}
          />
        </SettingRow>

        <SettingRow label="Plain text mode">
          <SwitchToggle
            title="Open designed emails as plain text first"
            checked={preferences.plainTextFirst}
            onChange={(checked) => void updatePreferences({ plainTextFirst: checked })}
          />
        </SettingRow>

        <SettingRow label="After archiving">
          <MenuWord
            label="After archiving"
            value={preferences.afterArchive}
            options={[
              { value: 'nextEmail', label: 'Next email' },
              { value: 'backToList', label: 'Return to list' },
              { value: 'automatic', label: 'Next when wide, return to list when narrow' },
            ]}
            onChange={(val) =>
              void updatePreferences({ afterArchive: val as Preferences['afterArchive'] })
            }
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="The list">
        <SettingRow label="Check frequency">
          <MenuWord
            label="Check for new mail every"
            value={String(preferences.refreshSeconds)}
            options={[
              { value: '30', label: '30 seconds' },
              { value: '60', label: '1 minute' },
              { value: '300', label: '5 minutes' },
              { value: '900', label: '15 minutes' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                refreshSeconds: Number(val) as Preferences['refreshSeconds'],
              })
            }
          />
        </SettingRow>

        <SettingRow label="Opening filter">
          <MenuWord
            label="Opening filter"
            value={preferences.openingFilter}
            options={[
              { value: 'lastUsed', label: 'Where you left off' },
              { value: 'all', label: 'All' },
              { value: 'unread', label: 'Unread' },
              { value: 'important', label: 'Important' },
            ]}
            onChange={(val) =>
              void updatePreferences({ openingFilter: val as Preferences['openingFilter'] })
            }
          />
        </SettingRow>

        <SettingRow label="Receipts & bulk fold">
          <MenuWord
            label="Receipts and newsletters"
            value={preferences.receiptsStartOpen}
            options={[
              { value: 'lastUsed', label: 'As you left them' },
              { value: 'folded', label: 'Folded away' },
              { value: 'open', label: 'Open' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                receiptsStartOpen: val as Preferences['receiptsStartOpen'],
              })
            }
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Layout">
        <SettingRow
          label="Second line style"
          note="Under each sender: what the email asks of you, or its subject."
        >
          <SwitchToggle
            title="Show second line in the list"
            checked={preferences.secondLine}
            onChange={(checked) => void updatePreferences({ secondLine: checked })}
          />
        </SettingRow>

        <SettingRow
          label="Today strip"
          note="In a wide window, today's schedule sits beside the open email. Off, the email takes that room."
        >
          <SwitchToggle
            title="Show Today strip beside Mail"
            checked={preferences.todayBesideMail}
            onChange={(checked) => void updatePreferences({ todayBesideMail: checked })}
          />
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="Snooze presets">
        <SettingRow label="Tomorrow morning">
          <MenuWord
            label="Tomorrow morning hour"
            value={String(preferences.snoozeMorningHour)}
            options={morningHours}
            onChange={(val) => void updatePreferences({ snoozeMorningHour: Number(val) })}
          />
        </SettingRow>
        <SettingRow label="This weekend" note="On Saturday.">
          <MenuWord
            label="This weekend hour"
            value={String(preferences.snoozeWeekendHour)}
            options={weekendHours}
            onChange={(val) => void updatePreferences({ snoozeWeekendHour: Number(val) })}
          />
        </SettingRow>
        <SettingRow label="Later today">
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
        </SettingRow>
      </SettingsSection>

      <ResetRow
        changed={isTabChanged(preferences, 'mail')}
        onReset={() => void resetSettingsTab('mail')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 4. Calendar Tab
// ---------------------------------------------------------------------------

export function CalendarTab(): React.ReactElement {
  const { calendars, preferences, updatePreferences, resetSettingsTab } = useApp();
  const [lastPickedZone, setLastPickedZone] = useState<string>(
    preferences.secondTimeZone !== 'off' ? preferences.secondTimeZone : 'America/New_York'
  );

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
      base.push({
        value: cal.id,
        label: cal.title,
        dot: cal.colorHex,
      });
    }
    return base;
  }, [calendars]);

  const effectiveCal = calendarOptions.some((o) => o.value === preferences.newEventCalendar)
    ? preferences.newEventCalendar
    : 'lastUsed';

  const secondZoneEnabled =
    preferences.secondTimeZone !== 'off' && preferences.secondTimeZone.trim().length > 0;

  const zoneOptions = useMemo<MenuOption[]>(() => {
    const list: MenuOption[] = SECOND_TIME_ZONES.map((z) => ({ value: z.id, label: z.label }));
    if (secondZoneEnabled && !list.some((o) => o.value === preferences.secondTimeZone)) {
      list.push({ value: preferences.secondTimeZone, label: preferences.secondTimeZone });
    }
    return list;
  }, [secondZoneEnabled, preferences.secondTimeZone]);

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <SettingsSection title="The calendar">
        <SettingRow label="Week starts on">
          <MenuWord
            label="Week starts on"
            value={preferences.weekStart}
            options={[
              { value: 'monday', label: 'Monday' },
              { value: 'sunday', label: 'Sunday' },
              { value: 'saturday', label: 'Saturday' },
            ]}
            onChange={(val) =>
              void updatePreferences({ weekStart: val as Preferences['weekStart'] })
            }
          />
        </SettingRow>

        <SettingRow label="Calendar opens on">
          <MenuWord
            label="Calendar opens on"
            value={preferences.calendarOpensOn}
            options={[
              { value: 'lastUsed', label: 'Where you left off' },
              { value: 'day', label: 'Day' },
              { value: 'week', label: 'Week' },
              { value: 'month', label: 'Month' },
            ]}
            onChange={(val) =>
              void updatePreferences({
                calendarOpensOn: val as Preferences['calendarOpensOn'],
              })
            }
          />
        </SettingRow>

        <SettingRow
          label="Show weekends"
          note="Off, the week is Monday to Friday. The month keeps all seven days, and nothing is deleted."
        >
          <SwitchToggle
            title="Show Saturday and Sunday"
            checked={preferences.showsWeekends}
            onChange={(checked) => void updatePreferences({ showsWeekends: checked })}
          />
        </SettingRow>

        <SettingRow
          label="Days start at"
          note="The first hour in view when the calendar shows a day or week without today in it."
        >
          <MenuWord
            label="Days start at"
            value={String(preferences.dayStartsHour)}
            options={dayStartHours}
            onChange={(val) => void updatePreferences({ dayStartsHour: Number(val) })}
          />
        </SettingRow>

        <SettingRow
          label="Second time zone"
          note="Shown beside the day and week hours, and included when you share free times."
        >
          <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.l, flexWrap: 'wrap' }}>
            <SwitchToggle
              title="Show second time zone"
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
              <MenuWord
                label="Pick second time zone"
                value={preferences.secondTimeZone}
                options={zoneOptions}
                onChange={(zoneId) => {
                  setLastPickedZone(zoneId);
                  void updatePreferences({ secondTimeZone: zoneId });
                }}
              />
            )}
          </div>
        </SettingRow>
      </SettingsSection>

      <SettingsSection title="New events">
        <SettingRow label="Default event length">
          <MenuWord
            label="Default event length"
            value={preferences.eventLength}
            options={[
              { value: 'lastUsed', label: 'The last length you picked' },
              { value: '30', label: '30 min' },
              { value: '60', label: '1 h' },
              { value: '90', label: '1 h 30 min' },
              { value: '120', label: '2 h' },
            ]}
            onChange={(val) =>
              void updatePreferences({ eventLength: val as Preferences['eventLength'] })
            }
          />
        </SettingRow>

        <SettingRow label="Starts at" note="On a day that isn't today.">
          <MenuWord
            label="New events start at"
            value={String(preferences.newEventHour)}
            options={newEventHours}
            onChange={(val) => void updatePreferences({ newEventHour: Number(val) })}
          />
        </SettingRow>

        <SettingRow
          label="Goes in"
          note={
            calendars.length === 0
              ? "Your calendars show here once they've loaded."
              : "An event from an email goes in that account's calendar."
          }
        >
          <MenuWord
            label="New events go in"
            value={effectiveCal}
            options={calendarOptions}
            onChange={(val) => void updatePreferences({ newEventCalendar: val })}
          />
        </SettingRow>
      </SettingsSection>

      <ResetRow
        changed={isTabChanged(preferences, 'calendar')}
        onReset={() => void resetSettingsTab('calendar')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 5. Tasks Tab
// ---------------------------------------------------------------------------

export function TasksTab(): React.ReactElement {
  const {
    preferences,
    updatePreferences,
    resetSettingsTab,
    setTasksView,
    setFlowAxis,
    setTableSort,
  } = useApp();

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <SettingsSection title="Projects">
        <SettingRow label="Tasks opens on">
          <MenuWord
            label="Tasks opens on"
            value={preferences.tasksOpenOn}
            options={[
              { value: 'tree', label: 'Tree' },
              { value: 'board', label: 'Board' },
              { value: 'table', label: 'Table' },
              { value: 'lastUsed', label: 'Where you left off' },
            ]}
            onChange={(val) => {
              const next = val as Preferences['tasksOpenOn'];
              void updatePreferences({ tasksOpenOn: next });
              if (next === 'tree' || next === 'board' || next === 'table') {
                setTasksView(next);
              }
            }}
          />
        </SettingRow>

        <SettingRow label="Trees run" note="For a project you haven't turned yourself.">
          <MenuWord
            label="Trees run"
            value={preferences.treeDirection}
            options={[
              { value: 'lastUsed', label: 'The last way you picked' },
              { value: 'horizontal', label: 'Left to right' },
              { value: 'vertical', label: 'Top to bottom' },
            ]}
            onChange={(val) => {
              const next = val as Preferences['treeDirection'];
              void updatePreferences({ treeDirection: next });
              if (next === 'horizontal' || next === 'vertical') {
                void setFlowAxis(next);
              }
            }}
          />
        </SettingRow>

        <SettingRow label="Table default sort">
          <MenuWord
            label="Table default sort"
            value={preferences.tableSort}
            options={[
              { value: 'treeOrder', label: 'Tree order' },
              { value: 'due', label: 'Due date' },
              { value: 'priority', label: 'Priority' },
              { value: 'title', label: 'Title' },
            ]}
            onChange={(val) => {
              const next = val as TableSortField;
              void updatePreferences({ tableSort: next });
              setTableSort(next);
            }}
          />
        </SettingRow>
      </SettingsSection>

      <ResetRow
        changed={isTabChanged(preferences, 'tasks')}
        onReset={() => void resetSettingsTab('tasks')}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 6. Writing Tab (Explicit Save + Cancel, AI Engine, Local AI, Snippets)
// ---------------------------------------------------------------------------

export function WritingTab(): React.ReactElement {
  const ink = useInk();
  const {
    voiceProfile,
    preferences,
    engineStatus,
    snippets,
    saveVoiceProfile,
    updatePreferences,
    resetSettingsTab,
    addSnippet,
    removeSnippet,
  } = useApp();

  // Explicit Save/Cancel form state per docs/DESIGN.md:197
  const [fullName, setFullName] = useState(voiceProfile.fullName);
  const [casualSignOff, setCasualSignOff] = useState(voiceProfile.casualSignOff);
  const [formalSignOff, setFormalSignOff] = useState(voiceProfile.formalSignOff);
  const [styleNotes, setStyleNotes] = useState(voiceProfile.style);
  const [savingProfile, setSavingProfile] = useState(false);

  // Sync if profile reloads externally
  useEffect(() => {
    setFullName(voiceProfile.fullName);
    setCasualSignOff(voiceProfile.casualSignOff);
    setFormalSignOff(voiceProfile.formalSignOff);
    setStyleNotes(voiceProfile.style);
  }, [voiceProfile]);

  const profileDirty =
    fullName !== voiceProfile.fullName ||
    casualSignOff !== voiceProfile.casualSignOff ||
    formalSignOff !== voiceProfile.formalSignOff ||
    styleNotes !== voiceProfile.style;
  const canSaveProfile = fullName.trim().length > 0 && profileDirty && !savingProfile;

  const handleSaveProfile = async (): Promise<void> => {
    if (!canSaveProfile) return;
    setSavingProfile(true);
    try {
      const firstName = fullName.trim().split(/\s+/)[0] || fullName.trim();
      await saveVoiceProfile({
        ...voiceProfile,
        name: firstName,
        fullName: fullName.trim(),
        casualSignOff: casualSignOff.trim(),
        formalSignOff: formalSignOff.trim(),
        style: styleNotes.trim(),
      });
    } finally {
      setSavingProfile(false);
    }
  };

  const handleCancelProfile = (): void => {
    setFullName(voiceProfile.fullName);
    setCasualSignOff(voiceProfile.casualSignOff);
    setFormalSignOff(voiceProfile.formalSignOff);
    setStyleNotes(voiceProfile.style);
  };

  // Windows AI Engine selector: Claude CLI, Local AI (Ollama / Foundry), Plain mail only
  const [aiEngine, setAiEngine] = useState<AiEngineChoice>(() => {
    const saved = readStorage(AI_ENGINE_KEY, '');
    if (saved === 'claude' || saved === 'local' || saved === 'plain') return saved;
    return preferences.draftWriter === 'onDeviceOnly' ? 'local' : 'claude';
  });
  const [localEndpoint, setLocalEndpoint] = useState<string>(() =>
    readStorage(LOCAL_AI_ENDPOINT_KEY, DEFAULT_LOCAL_AI_ENDPOINT)
  );
  const [localModel, setLocalModel] = useState<string>(() =>
    readStorage(LOCAL_AI_MODEL_KEY, DEFAULT_LOCAL_AI_MODEL)
  );

  const handleAiEngineChange = (next: AiEngineChoice): void => {
    setAiEngine(next);
    writeStorage(AI_ENGINE_KEY, next);
    if (next === 'claude') {
      void updatePreferences({ draftWriter: 'claudeWhenAvailable' });
    } else if (next === 'local') {
      void updatePreferences({ draftWriter: 'onDeviceOnly' });
    } else {
      void updatePreferences({ draftWriter: 'onDeviceOnly', draftsAhead: false });
    }
  };

  // Quick snippets form
  const [addingSnippet, setAddingSnippet] = useState(false);
  const [snipName, setSnipName] = useState('');
  const [snipShortcut, setSnipShortcut] = useState('');
  const [snipBody, setSnipBody] = useState('');

  const handleCreateSnippet = (): void => {
    if (!snipName.trim() || !snipBody.trim()) return;
    addSnippet(snipName, snipShortcut, snipBody);
    setSnipName('');
    setSnipShortcut('');
    setSnipBody('');
    setAddingSnippet(false);
  };

  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');
  const noteSemi = resolveRoleTypography(ink, 'note', 600, 'body');

  const claudeStatusNote =
    engineStatus.state === 'ready'
      ? 'Claude CLI (claude.exe) runs with zero tools and email text on stdin only.'
      : engineStatus.state === 'signedOut'
        ? `Claude CLI is signed out. ${engineStatus.fix}`
        : engineStatus.state === 'missing'
          ? 'claude.exe was not found on PATH. Install Claude CLI or switch to Local AI.'
          : engineStatus.message;

  const endpointWarning =
    localEndpoint.trim().length > 0 && !isLocalhostEndpoint(localEndpoint)
      ? 'This URL is not localhost. Email text will be sent over the network to that host.'
      : null;

  return (
    <div
      style={{ display: 'flex', flexDirection: 'column' }}
      onKeyDown={(e) => {
        if ((e.ctrlKey || e.metaKey) && e.key === 'Enter' && canSaveProfile) {
          e.preventDefault();
          void handleSaveProfile();
        }
      }}
    >
      <SettingsSection title="Whose mail is this?">
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Replies are drafted in your name and signed the way you sign. Nothing is ever sent
          without your click.
        </span>

        <SettingRow label="Your name">
          <LineField
            label="Your name"
            value={fullName}
            onChange={setFullName}
            placeholder="First and last name"
          />
        </SettingRow>

        <SettingRow label="Casual sign-off">
          <LineField
            label="Casual sign-off"
            value={casualSignOff}
            onChange={setCasualSignOff}
            placeholder="Cheers, Alex"
            maxLines={3}
          />
        </SettingRow>

        <SettingRow label="Formal sign-off">
          <LineField
            label="Formal sign-off"
            value={formalSignOff}
            onChange={setFormalSignOff}
            placeholder="Kind Regards, Alex Chen"
            maxLines={3}
          />
        </SettingRow>

        <SettingRow
          label="Writing style notes"
          note="In your own words. Drafts are written to sound like this."
        >
          <LineField
            label="Writing style notes"
            value={styleNotes}
            onChange={setStyleNotes}
            typeStyle="note"
            maxLines={6}
            placeholder="A few lines on how your emails sound"
          />
        </SettingRow>

        {/* Explicit Save (primary) + Cancel (quiet) per docs/DESIGN.md:197 */}
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: SPACE.l,
            paddingLeft: SETTING_LABEL_WIDTH + SPACE.l,
            paddingTop: SPACE.xs,
          }}
        >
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
      </SettingsSection>

      <SettingsSection title="AI & replies written ahead">
        <SettingRow
          label="Pre-draft replies"
          note="Mail that needs you has a reply waiting when you open it. Nothing is sent without your click."
          disabled={aiEngine === 'plain'}
        >
          <SwitchToggle
            title="Write replies ahead"
            checked={aiEngine !== 'plain' && preferences.draftsAhead}
            disabled={aiEngine === 'plain'}
            onChange={(checked) => void updatePreferences({ draftsAhead: checked })}
          />
        </SettingRow>

        <SettingRow
          label="AI engine"
          note={
            aiEngine === 'claude'
              ? claudeStatusNote
              : aiEngine === 'local'
                ? 'Connects to an OpenAI-compatible local runtime (Ollama or Windows AI Foundry) with zero tool access.'
                : 'No AI is called. Woozy Mail runs as a calm plain mail client.'
          }
        >
          <MenuWord
            label="AI engine"
            value={aiEngine}
            options={[
              { value: 'claude', label: 'Claude CLI' },
              { value: 'local', label: 'Local AI (Ollama / Foundry)' },
              { value: 'plain', label: 'Plain mail only' },
            ]}
            onChange={(val) => handleAiEngineChange(val as AiEngineChoice)}
          />
        </SettingRow>

        {aiEngine === 'local' && (
          <>
            <SettingRow
              label="Local AI endpoint"
              note={
                endpointWarning ??
                'Default Ollama endpoint: http://127.0.0.1:11434/v1. Foundry Local uses http://127.0.0.1:5272/v1.'
              }
            >
              <LineField
                label="Local AI endpoint"
                value={localEndpoint}
                onChange={(val) => {
                  setLocalEndpoint(val);
                  writeStorage(LOCAL_AI_ENDPOINT_KEY, val);
                }}
                placeholder="http://127.0.0.1:11434/v1"
                bad={Boolean(endpointWarning)}
              />
            </SettingRow>

            <SettingRow
              label="Local AI model"
              note="The model tag installed in Ollama or Foundry Local."
            >
              <LineField
                label="Local AI model"
                value={localModel}
                onChange={(val) => {
                  setLocalModel(val);
                  writeStorage(LOCAL_AI_MODEL_KEY, val);
                }}
                placeholder="qwen2.5:7b"
              />
            </SettingRow>
          </>
        )}
      </SettingsSection>

      <SettingsSection title="Snippets">
        <span
          style={{
            fontFamily: noteTypo.fontFamily,
            fontSize: noteTypo.fontSizePx,
            lineHeight: noteTypo.lineHeightCss,
            color: rgbaToCss(ink.secondary),
          }}
        >
          Type a shortcut like <code style={{ fontFamily: 'var(--font-mono)' }}>;ok</code> while
          composing to expand a saved phrase.
        </span>

        {snippets.length > 0 && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.s }}>
            {snippets.map((s) => (
              <div
                key={s.id}
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: SPACE.m,
                  padding: SPACE.m,
                  borderRadius: ink.radius.card,
                  backgroundColor: rgbaToCss(ink.card),
                  border: ink.increaseContrast
                    ? `${STROKE.outline}px solid ${rgbaToCss(ink.rule)}`
                    : undefined,
                }}
              >
                <div style={{ flex: 1, minWidth: 0, display: 'flex', flexDirection: 'column', gap: 2 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: SPACE.s }}>
                    <span
                      style={{
                        fontFamily: noteSemi.fontFamily,
                        fontSize: noteSemi.fontSizePx,
                        fontWeight: 600,
                        color: rgbaToCss(ink.primary),
                      }}
                    >
                      {s.name}
                    </span>
                    {s.shortcut && (
                      <code
                        style={{
                          fontFamily: 'var(--font-mono)',
                          fontSize: 12,
                          color: rgbaToCss(ink.accentText),
                        }}
                      >
                        {s.shortcut}
                      </code>
                    )}
                  </div>
                  <span
                    style={{
                      fontFamily: noteTypo.fontFamily,
                      fontSize: noteTypo.fontSizePx,
                      color: rgbaToCss(ink.secondary),
                    }}
                  >
                    {s.body}
                  </span>
                </div>
                <TextButton
                  title="Remove"
                  tone="quiet"
                  onClick={() => removeSnippet(s.id)}
                />
              </div>
            ))}
          </div>
        )}

        {addingSnippet ? (
          <div
            style={{
              display: 'flex',
              flexDirection: 'column',
              gap: SPACE.s,
              padding: SPACE.m,
              borderRadius: ink.radius.card,
              backgroundColor: rgbaToCss(ink.card),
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
              <div style={{ width: 120 }}>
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
                title="Add snippet"
                size="compact"
                disabled={!snipName.trim() || !snipBody.trim()}
                onClick={handleCreateSnippet}
              />
              <TextButton
                title="Cancel"
                tone="quiet"
                onClick={() => setAddingSnippet(false)}
              />
            </div>
          </div>
        ) : (
          <div>
            <TextButton
              title="Add snippet"
              tone="accent"
              icon="plus"
              onClick={() => setAddingSnippet(true)}
            />
          </div>
        )}
      </SettingsSection>

      <ResetRow
        changed={
          isTabChanged(preferences, 'writing') ||
          aiEngine !== 'claude' ||
          localEndpoint !== DEFAULT_LOCAL_AI_ENDPOINT ||
          localModel !== DEFAULT_LOCAL_AI_MODEL
        }
        onReset={() => {
          setAiEngine('claude');
          setLocalEndpoint(DEFAULT_LOCAL_AI_ENDPOINT);
          setLocalModel(DEFAULT_LOCAL_AI_MODEL);
          removeStorage(AI_ENGINE_KEY);
          removeStorage(LOCAL_AI_ENDPOINT_KEY);
          removeStorage(LOCAL_AI_MODEL_KEY);
          void resetSettingsTab('writing');
        }}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// 8. Shortcuts Tab (Read-Only Grouped Windows Keyboard Shortcut Table)
// ---------------------------------------------------------------------------

interface ShortcutGroupDef {
  readonly title: string;
  readonly rows: ReadonlyArray<{ readonly keys: readonly string[]; readonly action: string }>;
}

const WINDOWS_SHORTCUT_GROUPS: readonly ShortcutGroupDef[] = [
  {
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
      { keys: ['Alt+Space'], action: 'Show or hide the To-Do Bar, from any app' },
    ],
  },
  {
    title: 'Home',
    rows: [
      { keys: ['J', 'K'], action: 'Move through Needs you cards (or ↑ / ↓)' },
      { keys: ['Enter'], action: 'Open focused card in Mail' },
      { keys: ['Esc'], action: 'Clear focus, then switch to Mail' },
    ],
  },
  {
    title: 'Mail list',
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
    ],
  },
  {
    title: 'Open email',
    rows: [
      { keys: ['R'], action: 'Reply to thread' },
      { keys: ['F'], action: 'Forward thread' },
      { keys: ['T'], action: 'Add task from email (Alt+Click edits first)' },
      { keys: ['Esc'], action: 'Close reply pane or close thread' },
    ],
  },
  {
    title: 'Reply and compose',
    rows: [
      { keys: ['Ctrl+Enter'], action: 'Send reply or new email' },
      { keys: ['Ctrl+Shift+Enter'], action: 'Open Send later menu' },
      { keys: ['Esc'], action: 'Close and keep draft' },
    ],
  },
  {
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
    title: 'Tasks',
    rows: [
      { keys: ['Esc'], action: 'Close step card or sort preview' },
    ],
  },
  {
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

export function ShortcutsTab(): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div style={{ display: 'flex', flexDirection: 'column' }}>
      <span
        style={{
          paddingTop: SPACE.l,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        Shortcuts can&apos;t be changed yet.
      </span>

      {WINDOWS_SHORTCUT_GROUPS.map((group) => (
        <SettingsSection key={group.title} title={group.title}>
          {group.rows.map((row) => (
            <div
              key={`${group.title}-${row.keys.join('-')}-${row.action}`}
              style={{
                display: 'flex',
                alignItems: 'baseline',
                gap: SPACE.l,
              }}
            >
              <div
                style={{
                  width: SETTING_LABEL_WIDTH,
                  flexShrink: 0,
                  display: 'flex',
                  alignItems: 'baseline',
                  gap: SPACE.s,
                  flexWrap: 'wrap',
                }}
              >
                {row.keys.map((k) => (
                  <KeyCap key={k} text={k} />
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
        </SettingsSection>
      ))}
    </div>
  );
}

// ---------------------------------------------------------------------------
// Router component for the active Settings tab
// ---------------------------------------------------------------------------

export function SettingsTabBody({ tab }: { readonly tab: SettingsTab }): React.ReactElement {
  switch (tab) {
    case 'general':
      return <GeneralTab />;
    case 'accounts':
      return <AccountsTab />;
    case 'mail':
      return <MailTab />;
    case 'calendar':
      return <CalendarTab />;
    case 'tasks':
      return <TasksTab />;
    case 'writing':
      return <WritingTab />;
    case 'appearance':
      return <AppearanceTab />;
    case 'shortcuts':
      return <ShortcutsTab />;
  }
}
