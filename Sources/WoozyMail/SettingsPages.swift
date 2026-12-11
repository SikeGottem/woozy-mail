// Settings' pages have been modularised into focused visual-settings files built on SettingsVisualKit.swift:
// - SettingsGeneralAccounts.swift: GeneralSettings, AccountsSettings
// - SettingsMailCalendarTasks.swift: MailSettings (including MailSettings.every(_:)), CalendarSettings (including CalendarSettings.noCalendarsYet), TasksSettings
// - SettingsWritingAppearance.swift: WritingSettings, AppearanceSettings, ThemeColourSettings, LookSettings (including LookSettings.fixedLine(...))
// - SettingsShortcuts.swift: ShortcutsSettings (SettingsShortcuts)
//
// SettingsPageView in Settings.swift routes each SettingsPage case to these structs.
