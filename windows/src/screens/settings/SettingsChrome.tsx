// Shared Settings layout primitives, deep array-safe preference diffing (BUG-3 fix), SetupHealthSummary & Banner, and per-tab metadata across all 9 tabs.
import React, { type ReactNode } from 'react';
import { SectionHeader, TextButton } from '../../components/ui';
import { rgbaToCss, withAlpha } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, OPACITY, SPACE } from '../../theme/types';
import {
  DEFAULT_PREFERENCES,
  type Preferences,
  type SettingsTab,
} from '../../types/models';
import { KitIcon } from './SettingsVisualKit';
import {
  DEFAULT_V14_PREFERENCES,
  type V14ExtendedPreferences,
} from './v14Bridge';

export type VisualSettingsTab = SettingsTab | 'ai';

export const SETTING_LABEL_WIDTH = 176;

export const PREFERENCE_KEYS_BY_TAB: Record<SettingsTab, ReadonlyArray<keyof Preferences>> = {
  general: [
    'opensOn',
    'dockBadge',
    'clock',
    'checksForUpdates',
    'showsCalendar',
    'showsTasks',
    'railProjects',
    'notifications',
    'quietHours',
    'quietFrom',
    'quietTo',
    'eventAlerts',
    'eventAlertMinutes',
    'allDayMorning',
    'allDayHour',
    'taskReminders',
  ],
  accounts: ['newMailFrom'],
  mail: [
    'undoSendSeconds',
    'undoSeconds',
    'afterArchive',
    'marksReadOnOpen',
    'replyDefault',
    'remoteImages',
    'blockTrackers',
    'plainTextFirst',
    'refreshSeconds',
    'openingFilter',
    'receiptsStartOpen',
    'snoozeMorningHour',
    'snoozeWeekendHour',
    'snoozeLaterHours',
    'todayBesideMail',
    'secondLine',
  ],
  calendar: [
    'weekStart',
    'calendarOpensOn',
    'eventLength',
    'newEventHour',
    'dayStartsHour',
    'showsWeekends',
    'newEventCalendar',
    'secondTimeZone',
  ],
  tasks: ['tasksOpenOn', 'treeDirection', 'tableSort'],
  writing: ['draftsAhead', 'draftWriter'],
  appearance: [
    'appearance',
    'font',
    'textSize',
    'corners',
    'surface',
    'selection',
    'depth',
    'dividers',
    'increaseContrast',
  ],
  shortcuts: [],
};

export const V14_KEYS_BY_VISUAL_TAB: Record<
  VisualSettingsTab,
  ReadonlyArray<keyof V14ExtendedPreferences>
> = {
  general: [],
  accounts: [],
  ai: ['aiScannerRole', 'aiWriterRole', 'draftWriter'],
  mail: ['smartAutoSort', 'promoAutoFold', 'customAutoSortLabels'],
  calendar: [],
  tasks: [],
  writing: ['writingTonePreset', 'sentMailVoiceMatching', 'voiceSampleCount', 'includeCrossThreadContext'],
  appearance: [],
  shortcuts: [],
};

/**
 * Deep value comparison for preferences so array values like `customAutoSortLabels: string[]`
 * never falsely show as customized due to reference inequality (BUG-3).
 */
export function isPreferenceValueEqual(a: unknown, b: unknown): boolean {
  if (a === b) return true;
  if (Array.isArray(a) && Array.isArray(b)) {
    return a.length === b.length && a.every((item, idx) => item === b[idx]);
  }
  return false;
}

export function formatHourLabel(hour: number, clock: Preferences['clock']): string {
  const normalized = ((hour % 24) + 24) % 24;
  if (clock === 'twentyFourHour') {
    return `${String(normalized).padStart(2, '0')}:00`;
  }
  const h12 = normalized % 12 === 0 ? 12 : normalized % 12;
  return `${h12} ${normalized < 12 ? 'am' : 'pm'}`;
}

export function buildHourOptions(
  fromHour: number,
  toHour: number,
  clock: Preferences['clock']
): Array<{ value: string; label: string }> {
  const result: Array<{ value: string; label: string }> = [];
  for (let h = fromHour; h <= toHour; h += 1) {
    result.push({ value: String(h), label: formatHourLabel(h, clock) });
  }
  return result;
}

export function isTabChanged(preferences: Preferences, tab: SettingsTab): boolean {
  const keys = PREFERENCE_KEYS_BY_TAB[tab];
  return keys.some((key) => !isPreferenceValueEqual(preferences[key], DEFAULT_PREFERENCES[key]));
}

export function isVisualTabChanged(
  preferences: Preferences,
  v14Prefs: V14ExtendedPreferences,
  tab: VisualSettingsTab,
  extraChanged = false
): boolean {
  if (extraChanged) return true;
  if (tab !== 'ai') {
    const baseChanged = PREFERENCE_KEYS_BY_TAB[tab].some(
      (key) => !isPreferenceValueEqual(preferences[key], DEFAULT_PREFERENCES[key])
    );
    if (baseChanged) return true;
  }
  const v14Keys = V14_KEYS_BY_VISUAL_TAB[tab];
  return v14Keys.some(
    (key) => !isPreferenceValueEqual(v14Prefs[key], DEFAULT_V14_PREFERENCES[key])
  );
}

export function countCustomizedPreferences(
  preferences: Preferences,
  v14Prefs: V14ExtendedPreferences,
  homeShown: boolean
): number {
  let total = 0;
  const seen = new Set<string>();
  const tabs: SettingsTab[] = [
    'general',
    'accounts',
    'mail',
    'calendar',
    'tasks',
    'writing',
    'appearance',
  ];
  for (const tab of tabs) {
    for (const key of PREFERENCE_KEYS_BY_TAB[tab]) {
      if (seen.has(key)) continue;
      seen.add(key);
      if (!isPreferenceValueEqual(preferences[key], DEFAULT_PREFERENCES[key])) {
        total += 1;
      }
    }
  }
  const v14Keys: ReadonlyArray<keyof V14ExtendedPreferences> = [
    'smartAutoSort',
    'promoAutoFold',
    'customAutoSortLabels',
    'writingTonePreset',
    'sentMailVoiceMatching',
    'voiceSampleCount',
    'includeCrossThreadContext',
    'aiScannerRole',
    'aiWriterRole',
  ];
  for (const key of v14Keys) {
    if (seen.has(key)) continue;
    seen.add(key);
    if (!isPreferenceValueEqual(v14Prefs[key], DEFAULT_V14_PREFERENCES[key])) {
      total += 1;
    }
  }
  if (homeShown !== true) total += 1;
  return total;
}

// ---------------------------------------------------------------------------
// SetupHealthSummary & SetupHealthBanner (Sidebar Pill)
// ---------------------------------------------------------------------------

export interface SetupHealthSummary {
  readonly accountsConnected: number;
  readonly profileReady: boolean;
  readonly aiReady: boolean;
  readonly hasAiAlert: boolean;
  readonly allCoreReady: boolean;
  readonly attentionLabel: string;
  readonly attentionTab: VisualSettingsTab;
}

export function evaluateSetupHealth(input: {
  readonly accountsConnected: number;
  readonly profileReady: boolean;
  readonly aiReady: boolean;
  readonly hasAiAlert: boolean;
}): SetupHealthSummary {
  if (input.accountsConnected === 0) {
    return {
      ...input,
      allCoreReady: false,
      attentionLabel: 'Connect a mail account',
      attentionTab: 'accounts',
    };
  }
  if (input.hasAiAlert) {
    return {
      ...input,
      allCoreReady: false,
      attentionLabel: 'AI connection issue',
      attentionTab: 'ai',
    };
  }
  if (!input.aiReady) {
    return {
      ...input,
      allCoreReady: false,
      attentionLabel: 'Set up AI models',
      attentionTab: 'ai',
    };
  }
  if (!input.profileReady) {
    return {
      ...input,
      allCoreReady: false,
      attentionLabel: 'Finish writing profile',
      attentionTab: 'writing',
    };
  }
  return {
    ...input,
    allCoreReady: true,
    attentionLabel: 'Setup ready',
    attentionTab: 'general',
  };
}

export function SetupHealthBanner({
  summary,
  onClick,
}: {
  readonly summary: SetupHealthSummary;
  readonly onClick: () => void;
}): React.ReactElement | null {
  const ink = useInk();
  const tinySemi = resolveRoleTypography(ink, 'tiny', 600, 'label');
  if (summary.allCoreReady) return null;

  const tone = summary.hasAiAlert ? ink.red : ink.amber;
  return (
    <button
      type="button"
      data-testid="setup-health-banner"
      onClick={onClick}
      className="woozy-focusable"
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: 6,
        padding: '4px 9px',
        borderRadius: ink.style.squareShapes ? 0 : 9999,
        border: `1px solid ${rgbaToCss(withAlpha(tone, 0.45))}`,
        backgroundColor: rgbaToCss(withAlpha(tone, ink.isDark ? 0.2 : 0.12)),
        color: rgbaToCss(tone),
        fontFamily: tinySemi.fontFamily,
        fontSize: tinySemi.fontSizePx,
        fontWeight: 600,
        cursor: 'pointer',
        textAlign: 'left',
      }}
    >
      <KitIcon name="alert" size={12} color={rgbaToCss(tone)} />
      <span>{summary.attentionLabel}</span>
    </button>
  );
}

// ---------------------------------------------------------------------------
// SettingsSection (classic primitive preserved for backwards compatibility)
// ---------------------------------------------------------------------------

export interface SettingsSectionProps {
  readonly title: string;
  readonly id?: string;
  readonly children: ReactNode;
}

export function SettingsSection({
  title,
  id,
  children,
}: SettingsSectionProps): React.ReactElement {
  return (
    <section id={id} style={{ display: 'flex', flexDirection: 'column' }}>
      <SectionHeader title={title} />
      <div style={{ display: 'flex', flexDirection: 'column', gap: SPACE.m }}>{children}</div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// SettingRow (176px secondary label column + control + optional note)
// ---------------------------------------------------------------------------

export interface SettingRowProps {
  readonly label: string;
  readonly note?: string | null;
  readonly disabled?: boolean;
  readonly children: ReactNode;
}

export function SettingRow({
  label,
  note,
  disabled = false,
  children,
}: SettingRowProps): React.ReactElement {
  const ink = useInk();
  const noteTypo = resolveRoleTypography(ink, 'note', 400, 'body');

  return (
    <div
      style={{
        display: 'flex',
        alignItems: 'baseline',
        gap: SPACE.l,
        minHeight: HEIGHT.compact,
      }}
    >
      <div
        style={{
          width: SETTING_LABEL_WIDTH,
          flexShrink: 0,
          fontFamily: noteTypo.fontFamily,
          fontSize: noteTypo.fontSizePx,
          fontWeight: noteTypo.fontWeight,
          lineHeight: noteTypo.lineHeightCss,
          color: rgbaToCss(ink.secondary),
        }}
      >
        {label}
      </div>
      <div
        style={{
          flex: 1,
          minWidth: 0,
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'flex-start',
          gap: SPACE.xs,
          opacity: disabled ? OPACITY.disabled : 1,
          pointerEvents: disabled ? 'none' : undefined,
        }}
      >
        {children}
        {note && (
          <span
            style={{
              fontFamily: noteTypo.fontFamily,
              fontSize: noteTypo.fontSizePx,
              fontWeight: noteTypo.fontWeight,
              lineHeight: noteTypo.lineHeightCss,
              color: rgbaToCss(ink.secondary),
            }}
          >
            {note}
          </span>
        )}
      </div>
    </div>
  );
}

// ---------------------------------------------------------------------------
// ResetRow
// ---------------------------------------------------------------------------

export interface ResetRowProps {
  readonly changed: boolean;
  readonly onReset: () => void;
  readonly help?: string;
}

export function ResetRow({
  changed,
  onReset,
  help = 'Puts the choices on this tab back as they came',
}: ResetRowProps): React.ReactElement {
  return (
    <div style={{ paddingTop: SPACE.l }}>
      <TextButton
        title="Reset this tab"
        tone="quiet"
        disabled={!changed}
        help={help}
        onClick={onReset}
      />
    </div>
  );
}
