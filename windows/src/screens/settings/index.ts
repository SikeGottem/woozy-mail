// Barrel exports for the redesigned 9-tab Visual Settings modal, Visual Kit, Search Catalog, Multi-Provider AI Connections, and v0.14.3 Bridge Adapter.
export { SETTINGS_TABS, SettingsModal } from './SettingsModal';
export type { SettingsModalProps } from './SettingsModal';

export {
  AccountsTab,
  AIConnectionsTab,
  CalendarTab,
  GeneralTab,
  MailTab,
  SettingsTabBody,
  ShortcutsTab,
  TasksTab,
  WritingLiveReplyPreview,
  WritingTab,
} from './SettingsTabs';

export {
  AccentPickerSection,
  AppearanceLivePreview,
  AppearanceTab,
  MoodPresetStrip,
  ThemeGalleryGrid,
} from './AppearanceTab';

export { SettingsAIConnectionsCard } from './SettingsAIConnectionsCard';
export type { SettingsAIConnectionsCardProps } from './SettingsAIConnectionsCard';

export { AIWriterPicker } from './AIWriterPicker';
export type { AIWriterPickerProps } from './AIWriterPicker';

export {
  buildHourOptions,
  countCustomizedPreferences,
  evaluateSetupHealth,
  formatHourLabel,
  isPreferenceValueEqual,
  isTabChanged,
  isVisualTabChanged,
  PREFERENCE_KEYS_BY_TAB,
  ResetRow,
  SETTING_LABEL_WIDTH,
  SettingRow,
  SettingsSection,
  SetupHealthBanner,
  V14_KEYS_BY_VISUAL_TAB,
} from './SettingsChrome';
export type {
  ResetRowProps,
  SettingRowProps,
  SettingsSectionProps,
  SetupHealthSummary,
  VisualSettingsTab,
} from './SettingsChrome';

export {
  SETTINGS_SEARCH_CATALOG,
  searchSettingsCatalog,
} from './SettingsSearchCatalog';
export type { SettingsSearchEntry } from './SettingsSearchCatalog';

export {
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
  SettingsPageHeader,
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

export {
  AI_PROVIDER_CATALOG,
  BUILT_IN_LABELS,
  checkWindowsUpdates,
  DEFAULT_V14_PREFERENCES,
  FTUE_STEP_DESCRIPTORS,
  safeGoogleOAuthUrl,
  validateAIBaseUrl,
  WRITING_TONE_STARTERS,
} from './v14Bridge';
