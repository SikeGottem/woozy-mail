// Barrel exports for the 8-tab Settings modal and its pages.
export { SETTINGS_TABS, SettingsModal } from './SettingsModal';
export type { SettingsModalProps } from './SettingsModal';

export {
  AccountsTab,
  CalendarTab,
  GeneralTab,
  MailTab,
  SettingsTabBody,
  ShortcutsTab,
  TasksTab,
  WritingTab,
} from './SettingsTabs';

export { AppearanceLivePreview, AppearanceTab } from './AppearanceTab';

export {
  buildHourOptions,
  formatHourLabel,
  isTabChanged,
  PREFERENCE_KEYS_BY_TAB,
  ResetRow,
  SETTING_LABEL_WIDTH,
  SettingRow,
  SettingsSection,
} from './SettingsChrome';
export type { ResetRowProps, SettingRowProps, SettingsSectionProps } from './SettingsChrome';
