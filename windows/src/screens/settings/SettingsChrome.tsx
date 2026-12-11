// Shared Settings layout primitives: SettingsSection, 176px-label SettingRow, ResetRow, and per-tab preference key metadata.
import React, { type ReactNode } from 'react';
import { SectionHeader, TextButton } from '../../components/ui';
import { rgbaToCss } from '../../theme/contrast';
import { resolveRoleTypography } from '../../theme/themes';
import { useInk } from '../../theme/ThemeProvider';
import { HEIGHT, OPACITY, SPACE } from '../../theme/types';
import {
  DEFAULT_PREFERENCES,
  type Preferences,
  type SettingsTab,
} from '../../types/models';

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
  return keys.some((key) => preferences[key] !== DEFAULT_PREFERENCES[key]);
}

// ---------------------------------------------------------------------------
// SettingsSection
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
    <div style={{ paddingTop: SPACE.xl }}>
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
