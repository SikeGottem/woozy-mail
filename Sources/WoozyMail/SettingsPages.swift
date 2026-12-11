// Settings' pages: General (where the app opens, Home, notifications, the Dock badge, the to-do bar, the clock, updates), Accounts (Mail Accounts itself, and the account new mail starts from), Mail, Calendar, Tasks, Writing (whose mail this is, with Save, and replies written ahead) and Appearance (theme, accent, the Look, Home's picture).
import AppKit
import SwiftUI
import WoozyMailCore

// MARK: - General

struct GeneralSettings: View {
    @Bindable var model: AppModel
    @Environment(\.isSnapshot) private var isSnapshot
    /// macOS has banners from Woozy Mail turned off: the Notifications row says where to turn them on.
    @State private var bannersDenied = false

    /// Flips an alert switch; turning one on asks macOS for permission if nobody has decided yet.
    private func turn(_ on: inout Bool) {
        on.toggle()
        guard on else { return }
        Task { bannersDenied = await model.requestNotificationPermission() == .denied }
    }

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Opening") {
                SettingRow(label: "Opens on", key: .opensOn) {
                    ChoiceMenu(opensOn, label: "Opens on", only: opensOnChoices) { prefs.opensOn = $0 }
                }
                SettingRow(label: "Home", note: "A screen of the day's top things, first in the places at the left.") {
                    HomeShownRow(model: model)
                }
            }
            SettingsSection(title: "Places") {
                SettingRow(label: "Calendar", note: "Off, Calendar leaves the places at the left, the View menu and the command bar.", key: .showsCalendar) {
                    SwitchToggle(title: "Show Calendar", on: prefs.showsCalendar, help: nil) { prefs.showsCalendar.toggle() }
                }
                SettingRow(label: "Tasks", note: model.projects.isOn ? "Off, Tasks leaves the same places." : "Comes with Woozy Todo.",
                           key: .showsTasks, enabled: model.projects.isOn) {
                    SwitchToggle(title: "Show Tasks", on: prefs.showsTasks, help: nil) { prefs.showsTasks.toggle() }
                }
                SettingRow(label: "Projects in the places", note: "Your active projects under Tasks, a click from each one's tree.", key: .railProjects,
                           enabled: model.projects.isOn && prefs.showsTasks) {
                    SwitchToggle(title: "List active projects", on: prefs.railProjects, help: nil) { prefs.railProjects.toggle() }
                }
            }
            SettingsSection(title: "Notifications") {
                SettingRow(label: "Banners for", note: bannersDenied ? "Banners are off for Woozy Mail in System Settings, Notifications." : nil,
                           key: .notifications) {
                    ChoiceMenu(prefs.notifications, label: "Banners for") { scope in
                        prefs.notifications = scope
                        guard scope != .off else { return }
                        Task { bannersDenied = await model.requestNotificationPermission() == .denied }
                    }
                }
                SettingRow(label: "Quiet hours", note: "No banners in these hours. The Dock badge still counts.", key: .quietHours,
                           enabled: prefs.notifications != .off) {
                    SwitchToggle(title: "Keep quiet at night", on: prefs.quietHours, help: nil) { prefs.quietHours.toggle() }
                }
                if prefs.quietHours && prefs.notifications != .off {
                    SettingRow(label: "From", key: .quietFrom) {
                        ChoiceMenu.hours(prefs.quietFrom, in: 0...23, label: "Quiet from") { prefs.quietFrom = $0 }
                    }
                    SettingRow(label: "Until", key: .quietTo) {
                        ChoiceMenu.hours(prefs.quietTo, in: 0...23, label: "Quiet until") { prefs.quietTo = $0 }
                    }
                }
                SettingRow(label: "Events", key: .eventAlerts) {
                    SwitchToggle(title: "Alert before each event", on: prefs.eventAlerts, help: nil) { turn(&prefs.eventAlerts) }
                }
                if prefs.eventAlerts {
                    SettingRow(label: "Alert", note: "For events that set no alert of their own.", key: .eventAlertMinutes) {
                        ChoiceMenu(value: prefs.eventAlertMinutes, options: AlertSettings.eventMinuteChoices.map { .init(value: $0, title: "\($0) min before") },
                                   label: "Alert before an event") { prefs.eventAlertMinutes = $0 }
                    }
                    SettingRow(label: "All-day events", key: .allDayMorning) {
                        SwitchToggle(title: "Alert that morning", on: prefs.allDayMorning, help: nil) { prefs.allDayMorning.toggle() }
                    }
                    if prefs.allDayMorning {
                        SettingRow(label: "At", key: .allDayHour) {
                            ChoiceMenu.hours(prefs.allDayHour, in: 5...12, label: "Morning alert at") { prefs.allDayHour = $0 }
                        }
                    }
                }
                SettingRow(label: "Tasks", note: "At the time a task for today is due.", key: .taskReminders) {
                    SwitchToggle(title: "Remind me", on: prefs.taskReminders, help: nil) { turn(&prefs.taskReminders) }
                }
            }
            .task { if !isSnapshot { bannersDenied = await model.notificationPermission() == .denied } }
            SettingsSection(title: "Dock and menu bar") {
                SettingRow(label: "Dock badge", key: .dockBadge) {
                    ChoiceMenu(prefs.dockBadge, label: "Dock badge") { prefs.dockBadge = $0 }
                }
                SettingRow(label: "To-do bar",
                           note: todoBarAvailable ? "Your tasks in a small bar at the top of the screen. Option-Space opens it from any app."
                                                  : "Comes with the installed app.",
                           enabled: todoBarAvailable) {
                    SwitchToggle(title: "Show the to-do bar", on: todoBarOn, help: "Option-Space opens it from any app") {
                        TodoBarLauncher.shared.setOn(!TodoBarLauncher.shared.isOn)
                    }
                }
            }
            SettingsSection(title: "Time and updates") {
                SettingRow(label: "Clock", key: .clock) {
                    ChoiceMenu(prefs.clock, label: "Clock") { prefs.clock = $0 }
                }
                SettingRow(label: "Updates", note: "Check for updates… in the app menu looks at once.", key: .checksForUpdates) {
                    SwitchToggle(title: "Check for updates by itself", on: prefs.checksForUpdates, help: "New versions come from GitHub") {
                        prefs.checksForUpdates.toggle()
                    }
                }
            }
            ResetRow(preferences: prefs, page: .general)
        }
    }

    /// Only the places there are: Home while it is shown, Calendar and Tasks while they are on (Tasks with projects to show);
    /// what is kept is shown as it acts.
    private var opensOnChoices: [OpensOn] {
        OpensOn.allCases.filter {
            ($0 != .home || model.showsHome) && ($0 != .calendar || model.calendarIsOn) && ($0 != .tasks || model.tasksIsOn)
        }
    }

    private var opensOn: OpensOn {
        let kept = model.preferences.opensOn
        return opensOnChoices.contains(kept) ? kept : .mail
    }

    /// Pictures draw the switch as the installed app has it, so they never depend on this Mac.
    private var todoBarAvailable: Bool { isSnapshot || TodoBarLauncher.shared.helperPresent }
    private var todoBarOn: Bool { isSnapshot || TodoBarLauncher.shared.isOn }
}

// MARK: - Accounts

struct AccountsSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Sending") {
                SettingRow(label: "New emails are sent from", note: "Replies and forwards go from the account the email came to.", key: .newMailFrom) {
                    ChoiceMenu(value: shownFrom, options: fromOptions, label: "New emails are sent from") { prefs.newMailFrom = $0 }
                }
            }
            SettingsSection(title: "Your accounts") {
                if let accounts = model.accountsSettings {
                    MailAccountsContent(model: accounts)
                } else {
                    Text("Accounts are added and removed in the installed app.")
                        .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            ResetRow(preferences: prefs, page: .accounts)
        }
    }

    private var fromOptions: [ChoiceMenu<LastOrPicked>.Option] {
        [.init(value: .lastUsed, title: "The one you last sent from")]
            + model.newMailAccounts.map { .init(value: .picked($0.id), title: "\($0.label), \($0.email)", dot: ink.accountDot($0)) }
    }

    /// An account picked and since removed reads as "last sent from", which is what a new email then does.
    private var shownFrom: LastOrPicked {
        let kept = model.preferences.newMailFrom
        return fromOptions.contains { $0.value == kept } ? kept : .lastUsed
    }
}

// MARK: - Mail

struct MailSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Sending and replying") {
                SettingRow(label: "Undo send", note: "How long you have to take an email back after Send.", key: .undoSendSeconds) {
                    ChoiceMenu(value: prefs.undoSendSeconds, options: seconds(Preferences.Key.undoSendSeconds, off: true), label: "Undo send") {
                        prefs.undoSendSeconds = $0
                    }
                }
                SettingRow(label: "Reply goes to", note: "What R and Reply do.", key: .replyDefault) {
                    ChoiceMenu(prefs.replyDefault, label: "Reply goes to") { prefs.replyDefault = $0 }
                }
                SettingRow(label: "Undo stays for", note: "After Archive, Star, Snooze and the like.", key: .undoSeconds) {
                    ChoiceMenu(value: prefs.undoSeconds, options: seconds(Preferences.Key.undoSeconds, off: false), label: "Undo stays for") {
                        prefs.undoSeconds = $0
                    }
                }
            }
            SettingsSection(title: "Reading") {
                SettingRow(label: "Opening an email", key: .marksReadOnOpen) {
                    SwitchToggle(title: "Mark it as read", on: prefs.marksReadOnOpen, help: nil) { prefs.marksReadOnOpen.toggle() }
                }
                SettingRow(label: "Pictures from the web", note: "Loading them can tell the sender you opened the email.", key: .remoteImages) {
                    ChoiceMenu(prefs.remoteImages, label: "Pictures from the web") { prefs.remoteImages = $0 }
                }
                SettingRow(label: "Trackers", note: "The tiny pictures senders use to see that you opened an email.", key: .blockTrackers) {
                    SwitchToggle(title: "Block them", on: prefs.blockTrackers, help: nil) { prefs.blockTrackers.toggle() }
                }
                SettingRow(label: "Designed emails", key: .plainTextFirst) {
                    SwitchToggle(title: "Open them as plain text", on: prefs.plainTextFirst, help: nil) { prefs.plainTextFirst.toggle() }
                }
                SettingRow(label: "After archiving", key: .afterArchive) {
                    ChoiceMenu(prefs.afterArchive, label: "After archiving") { prefs.afterArchive = $0 }
                }
            }
            SettingsSection(title: "The list") {
                SettingRow(label: "Check for new mail every", key: .refreshSeconds) {
                    ChoiceMenu(value: prefs.refreshSeconds, options: Preferences.Key.refreshSeconds.numbers!.map { .init(value: $0, title: Self.every($0)) },
                               label: "Check for new mail every") { prefs.refreshSeconds = $0 }
                }
                SettingRow(label: "The list opens on", key: .openingFilter) {
                    ChoiceMenu(prefs.openingFilter, label: "The list opens on") { prefs.openingFilter = $0 }
                }
                SettingRow(label: "Receipts and newsletters", key: .receiptsStartOpen) {
                    ChoiceMenu(prefs.receiptsStartOpen, label: "Receipts and newsletters") { prefs.receiptsStartOpen = $0 }
                }
            }
            SettingsSection(title: "Layout") {
                SettingRow(label: "Second line", note: "Under each sender: what the email asks of you, or its subject.", key: .secondLine) {
                    SwitchToggle(title: "Show it in the list", on: prefs.secondLine, help: nil) { prefs.secondLine.toggle() }
                }
                SettingRow(label: "Today beside mail", note: "In a wide window, today's calendar at the right of the open email. Off, the email takes that room.",
                           key: .todayBesideMail) {
                    SwitchToggle(title: "Show the strip of today", on: prefs.todayBesideMail, help: nil) { prefs.todayBesideMail.toggle() }
                }
            }
            SettingsSection(title: "Snooze") {
                SettingRow(label: "Tomorrow morning is", key: .snoozeMorningHour) {
                    ChoiceMenu.hours(prefs.snoozeMorningHour, in: 5...12, label: "Tomorrow morning is") { prefs.snoozeMorningHour = $0 }
                }
                SettingRow(label: "This weekend is", note: "On Saturday.", key: .snoozeWeekendHour) {
                    ChoiceMenu.hours(prefs.snoozeWeekendHour, in: 6...14, label: "This weekend is") { prefs.snoozeWeekendHour = $0 }
                }
                SettingRow(label: "Later today is", key: .snoozeLaterHours) {
                    ChoiceMenu(value: prefs.snoozeLaterHours,
                               options: Preferences.Key.snoozeLaterHours.numbers!.map { .init(value: $0, title: $0 == 1 ? "1 hour on" : "\($0) hours on") },
                               label: "Later today is") { prefs.snoozeLaterHours = $0 }
                }
            }
            ResetRow(preferences: prefs, page: .mail)
        }
    }

    private func seconds(_ key: Preferences.Key, off: Bool) -> [ChoiceMenu<Int>.Option] {
        key.numbers!.map { .init(value: $0, title: $0 == 0 && off ? "Off, send at once" : "\($0) seconds") }
    }

    /// "30 seconds", "1 minute", "5 minutes".
    static func every(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) seconds" }
        let minutes = seconds / 60
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

// MARK: - Calendar

struct CalendarSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "The calendar") {
                SettingRow(label: "Week starts on", key: .weekStart) {
                    ChoiceMenu(prefs.weekStart, label: "Week starts on") { prefs.weekStart = $0 }
                }
                SettingRow(label: "Opens on", key: .calendarOpensOn) {
                    ChoiceMenu(prefs.calendarOpensOn, label: "Calendar opens on") { prefs.calendarOpensOn = $0 }
                }
                SettingRow(label: "Weekends", note: "Off, the week is Monday to Friday. The month keeps all seven days, and nothing is deleted.", key: .showsWeekends) {
                    SwitchToggle(title: "Show Saturday and Sunday", on: prefs.showsWeekends, help: nil) { prefs.showsWeekends.toggle() }
                }
                SettingRow(label: "Days start at", note: "The first hour in view when the calendar first shows a day or week without today in it.", key: .dayStartsHour) {
                    ChoiceMenu.hours(prefs.dayStartsHour, in: 0...12, label: "Days start at") { prefs.dayStartsHour = $0 }
                }
                SettingRow(label: "Second time zone", note: "Shown beside the day and week hours, and included when you share free times.", key: .secondTimeZone) {
                    ChoiceMenu(value: shownSecondTimeZone, options: secondTimeZoneOptions, label: "Second time zone") { prefs.secondTimeZone = $0 }
                }
            }
            SettingsSection(title: "New events") {
                SettingRow(label: "Length", key: .eventLength) {
                    ChoiceMenu(prefs.eventLength, label: "New event length") { prefs.eventLength = $0 }
                }
                SettingRow(label: "Starts at", note: "On a day that isn't today.", key: .newEventHour) {
                    ChoiceMenu.hours(prefs.newEventHour, in: 6...20, label: "New events start at") { prefs.newEventHour = $0 }
                }
                SettingRow(label: "Goes in", note: model.calendar.calendars.isEmpty ? Self.noCalendarsYet : "An event from an email goes in that account's calendar.", key: .newEventCalendar) {
                    ChoiceMenu(value: shownCalendar, options: calendarOptions, label: "New events go in") { prefs.newEventCalendar = $0 }
                }
            }
            ResetRow(preferences: prefs, page: .calendar)
        }
    }

    /// The line under "Goes in" until the calendars have loaded, when the menu has only "your main calendar" to offer.
    static let noCalendarsYet = "Your calendars show here once they've loaded."

    /// Only calendars an event can be written to.
    private var calendarOptions: [ChoiceMenu<LastOrPicked>.Option] {
        [.init(value: .lastUsed, title: "Your main calendar")]
            + model.calendar.calendars.filter(\.canEdit).map { .init(value: .picked($0.id), title: $0.title, dot: ink.calendarMark(Color(hex: $0.colorHex))) }
    }

    private var shownCalendar: LastOrPicked {
        let kept = model.preferences.newEventCalendar
        return calendarOptions.contains { $0.value == kept } ? kept : .lastUsed
    }

    private var secondTimeZoneOptions: [ChoiceMenu<SecondTimeZone>.Option] {
        var options: [ChoiceMenu<SecondTimeZone>.Option] = [.init(value: .off, title: "Off")]
        for preset in SecondTimeZone.presets {
            options.append(.init(value: .zone(preset.identifier), title: "\(preset.city) (\(preset.code))"))
        }
        let current = model.preferences.secondTimeZone
        if case .zone = current, !options.contains(where: { $0.value == current }) {
            options.append(.init(value: current, title: current.title))
        }
        return options
    }

    private var shownSecondTimeZone: SecondTimeZone {
        model.preferences.secondTimeZone
    }
}

// MARK: - Tasks

struct TasksSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Projects") {
                SettingRow(label: "Tasks opens on", key: .tasksOpenOn) {
                    ChoiceMenu(prefs.tasksOpenOn, label: "Tasks opens on") { prefs.tasksOpenOn = $0 }
                }
                SettingRow(label: "Trees run", note: "For a project you haven't turned yourself.", key: .treeDirection) {
                    ChoiceMenu(prefs.treeDirection, label: "Trees run") { prefs.treeDirection = $0 }
                }
                SettingRow(label: "The table is sorted by", key: .tableSort) {
                    ChoiceMenu(prefs.tableSort, label: "The table is sorted by") { prefs.tableSort = $0 }
                }
            }
            ResetRow(preferences: prefs, page: .tasks)
        }
    }
}

// MARK: - Writing

struct WritingSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @FocusState private var focus: Field?

    enum Field: Hashable { case name, casual, formal, style }

    var body: some View {
        let prefs = model.preferences
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Whose mail is this?") {
                Text("Replies are drafted in your name and signed the way you sign. Nothing is ever sent without your click.")
                    .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                SettingRow(label: "Your name") {
                    LineField(label: "Your name", text: name, placeholder: "First and last name", focus: $focus, field: Field.name, width: nil)
                }
                SettingRow(label: "Sign-off for people you know") {
                    LineField(label: "Sign-off for people you know", text: casual, placeholder: "Cheers, Alex C", focus: $focus, field: Field.casual, width: nil)
                }
                SettingRow(label: "Sign-off for formal mail") {
                    LineField(label: "Sign-off for formal mail", text: formal, placeholder: "Kind Regards, Alex", focus: $focus, field: Field.formal, width: nil)
                }
                SettingRow(label: "How you write", note: "In your own words. The draft is written to sound like this.") {
                    LineField(label: "How you write", text: style, placeholder: "A few lines on how your emails sound", focus: $focus, field: Field.style,
                              width: nil, style: .note, lines: 4...9)
                }
                HStack(spacing: Space.s) {
                    MailButton(title: Verb.save, role: .primary, help: Verb.help(Verb.save, key: "Command Return")) { model.saveSetup() }
                        .disabled(!canSave)
                        .keyboardShortcut(.return, modifiers: .command)
                    if model.setup?.isChanged == true {
                        TextButton(title: Verb.cancel, tone: .quiet, size: .regular, help: "Back to what is saved") { model.revertSetup() }
                            .padding(.leading, Space.l - Space.s)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, SettingRow<EmptyView>.labelWidth + Space.l)
                .padding(.top, Space.xs)
            }
            SettingsSection(title: "Replies written ahead") {
                SettingRow(label: "Write ahead", note: "Mail that needs you has a reply waiting when you open it. Nothing is sent without your click.", key: .draftsAhead) {
                    SwitchToggle(title: "Write replies ahead", on: prefs.draftsAhead, help: nil) { prefs.draftsAhead.toggle() }
                }
                SettingRow(label: "Written by", key: .draftWriter) {
                    ChoiceMenu(prefs.draftWriter, label: "Replies written by") { prefs.draftWriter = $0 }
                }
            }
            SnippetsSettingsSection(model: model)
            ResetRow(preferences: prefs, page: .writing)
        }
    }

    private var canSave: Bool { (model.setup?.canSave ?? false) && (model.setup?.isChanged ?? false) }

    private var name: Binding<String> {
        Binding(get: { model.setup?.fullName ?? "" }, set: { model.setup?.fullName = $0; model.setup?.nameChanged() })
    }
    private var casual: Binding<String> {
        Binding(get: { model.setup?.casual ?? "" }, set: { model.setup?.casual = $0; model.setup?.casualTouched = true })
    }
    private var formal: Binding<String> {
        Binding(get: { model.setup?.formal ?? "" }, set: { model.setup?.formal = $0; model.setup?.formalTouched = true })
    }
    private var style: Binding<String> {
        Binding(get: { model.setup?.style ?? "" }, set: { model.setup?.style = $0 })
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Studio preview") {
                AppearanceLivePreview(model: model)
                MoodPresetStrip(model: model)
            }
            SettingsSection(title: "Themes") {
                ThemePicker(model: model)
            }
            SettingsSection(title: "Accent colour") {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("One accent colour for every theme, adjusted automatically to stay readable.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                    AccentRow(model: model)
                }
                .padding(Space.m)
                .background {
                    RoundedRectangle(cornerRadius: max(ink.radius.card, 8), style: .continuous)
                        .fill(ink.wash.opacity(0.55))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: max(ink.radius.card, 8), style: .continuous)
                        .strokeBorder(ink.rule, lineWidth: ink.hairline)
                }
                .id(AccentRow.id)
            }
            LookSettings(model: model)
            ThemeColourSettings(model: model)
            // Only where there is a folder to keep a picture in: never in the demo.
            if model.homePictures != nil, model.showsHome {
                SettingsSection(title: "Home") {
                    SettingRow(label: "Picture") { HomePictureRow(model: model) }
                    if model.homePicture == nil {
                        SettingRow(label: "Wallpaper", note: "Home lies on your Mac's desktop picture, softly blurred. Off, the theme's colour.") {
                            SwitchToggle(title: "Use my desktop wallpaper", on: model.usesWallpaper, help: nil) {
                                model.setUsesWallpaper(!model.usesWallpaper)
                            }
                        }
                    }
                }
            }
            ResetRow(preferences: model.preferences, page: .appearance)
        }
    }
}

/// Colours of your own on the theme worn: background, panels, text and accent, laid out as a crisp 2×2 visual card grid.
struct ThemeColourSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        SettingsSection(title: "\(model.theme.name)'s colours") {
            Text("Customise \(model.theme.name) in \(ink.askedDark ? "dark" : "light"). Text is nudged lighter or darker only as far as needed to stay readable.")
                .type(.small).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.m) {
                ForEach(ThemeColours.Role.allCases, id: \.self) { role in
                    ThemeColourCard(model: model, role: role)
                }
            }
            ThemeColoursReset(model: model)
        }
    }
}

/// The Look: 100% visual tactile pickers for appearance, surface, selection, depth, corners, font, text size, list dividers
/// and contrast, laid cleanly over whichever theme is worn.
struct LookSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.forceIncreaseContrast) private var forcedContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.preferences
        let name = model.theme.name
        let darkTheme = ink.fixes(.appearance)
        let ownShapes = ink.fixes(.corners)
        let ownSurface = ink.fixes(.surface)
        let ownSelection = ink.fixes(.selection)
        let macContrast = systemContrast == .increased || forcedContrast

        SettingsSection(title: "Look & Craft") {
            VStack(alignment: .leading, spacing: Space.l) {
                VisualControlGroup(title: "Appearance", fixedNote: darkTheme ? "Always dark in \(name)" : nil, enabled: !darkTheme) {
                    AppearanceVisualPicker(selection: darkTheme ? .dark : prefs.appearance) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.appearance = choice }
                    }
                }
                VisualControlGroup(title: "Surface", fixedNote: ownSurface ? "Set by \(name)" : nil, enabled: !ownSurface) {
                    SurfaceVisualPicker(selection: ownSurface ? .theme : prefs.surface) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.surface = choice }
                    }
                }
                VisualControlGroup(title: "Selection", fixedNote: ownSelection ? "Set by \(name)" : nil, enabled: !ownSelection) {
                    SelectionVisualPicker(selection: ownSelection ? .theme : prefs.selection) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.selection = choice }
                    }
                }
                VisualControlGroup(title: "Depth") {
                    DepthVisualPicker(selection: prefs.depth) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.depth = choice }
                    }
                }
                VisualControlGroup(title: "Corners", fixedNote: ownShapes ? "Square shapes in \(name)" : nil, enabled: !ownShapes) {
                    CornersVisualPicker(selection: ownShapes ? .theme : prefs.corners) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.corners = choice }
                    }
                }
                VisualControlGroup(title: "Font") {
                    FontVisualPicker(selection: prefs.font) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.font = choice }
                    }
                }
                VisualControlGroup(title: "Text size") {
                    TextSizeVisualPicker(selection: prefs.textSize) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.textSize = choice }
                    }
                }
                VisualControlGroup(title: "List dividers") {
                    DividersVisualPicker(selection: prefs.dividers) { choice in
                        withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.dividers = choice }
                    }
                }
                ContrastVisualCard(on: macContrast || prefs.increaseContrast, macForced: macContrast) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) { prefs.increaseContrast.toggle() }
                }
            }
        }
    }

    /// The one plain line saying which rows are decided elsewhere (by the theme, or the Mac's Increase Contrast), or nil.
    static func fixedLine(name: String, dark: Bool, shapes: Bool, blocks: Bool = false, macContrast: Bool) -> String? {
        var traits: [String] = []
        if dark { traits.append("is always dark") }
        if shapes { traits.append("draws its own shapes") }
        if blocks { traits.append("prints its own surfaces") }
        let theme: String? = traits.isEmpty ? nil : "\(name) \(traits.joined(separator: " and "))."
        let mac: String? = macContrast ? "Increase contrast is on for every app in the Mac's Accessibility settings." : nil
        let words = [theme, mac].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
