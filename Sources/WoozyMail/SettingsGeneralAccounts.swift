// Visual Settings pages for General and Accounts, built on SettingsVisualKit.swift.
// - GeneralSettings: Setup readiness & Restart Setup Tour, Workspace & Places (miniature Opens-on diagrams + Places toggles),
//   Notifications & Calm Schedule (visual banner scope cards, interactive 24-hour quiet hours timeline, event & task alerts),
//   Dock badge previews, To-Do Bar showcase, Clock format cards, and automatic updates.
// - AccountsSettings: Connected Mail Accounts card (embedding MailAccountsContent) and Default Sending Account card.
import AppKit
import SwiftUI
import WoozyMailCore

// MARK: - General Settings

struct GeneralSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// macOS has banners from Woozy Mail turned off: the Notifications card explains where to turn them back on.
    @State private var bannersDenied = false

    /// Flips an alert switch; turning one on asks macOS for permission if nobody has decided yet.
    private func turn(_ on: inout Bool) {
        on.toggle()
        guard on else { return }
        Task { bannersDenied = await model.requestNotificationPermission() == .denied }
    }

    var body: some View {
        let prefs = model.preferences
        let health = SetupHealthSummary.evaluate(model: model)

        VStack(alignment: .leading, spacing: Space.l) {
            setupReadinessCard(health: health)
            workspaceAndPlacesCard(prefs: prefs)
            notificationsCard(prefs: prefs)
            dockAndSystemCard(prefs: prefs)
            ResetRow(preferences: prefs, page: .general)
        }
    }

    // MARK: 1. Setup Readiness & Onboarding

    private func setupReadinessCard(health: SetupHealthSummary) -> some View {
        SettingsCardSection(
            icon: "sparkles",
            title: "Setup Readiness & Tour",
            subtitle: "See what's configured at a glance, or replay the guided onboarding tour anytime."
        ) {
            MailButton(
                title: "Restart Setup Tour",
                icon: "arrow.counterclockwise",
                size: .compact,
                help: "Replay the 7-step first-time setup guide"
            ) {
                model.restartFTUE()
            }
        } content: {
            SetupHealthBanner(summary: health, compact: false) {
                if let attention = health.items.first(where: { $0.status == .needsAttention }) {
                    model.settingsPage = attention.settingsPage
                }
            }
        }
    }

    // MARK: 2. Workspace & Places

    private func workspaceAndPlacesCard(prefs: Preferences) -> some View {
        SettingsCardSection(
            icon: "square.grid.2x2",
            title: "Workspace & Places",
            subtitle: "Choose where Woozy Mail opens and which places stay in your sidebar."
        ) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("Opens on")
                        .type(.note, .semibold)
                        .foregroundStyle(ink.primary)
                    Spacer(minLength: Space.s)
                    Text(opensOn.title)
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                }

                VisualChoiceCardGrid(
                    selection: opensOn,
                    options: opensOnOptions,
                    columns: min(max(opensOnChoices.count, 2), 3),
                    previewHeight: 58,
                    enabled: Preferences.isWired(.opensOn)
                ) { choice in
                    prefs.opensOn = choice
                } graphic: { choice in
                    OpensOnMiniDiagram(choice: choice, active: choice == opensOn)
                }
            }

            VisualCardDivider()

            VStack(alignment: .leading, spacing: Space.m) {
                Text("Places in your sidebar")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                VisualToggleRow(
                    icon: "house",
                    title: "Home Dashboard",
                    subtitle: "A screen of the day's top things, first in the places at the left.",
                    on: model.showsHome,
                    help: "Home is a screen of the day's top things, first in the places at the left"
                ) {
                    model.setShowsHome(!model.showsHome)
                }

                VisualCardDivider(inset: 40)

                VisualToggleRow(
                    icon: "calendar",
                    title: "Calendar",
                    subtitle: "Off, Calendar leaves the places at the left, the View menu, and the command bar.",
                    on: prefs.showsCalendar,
                    key: .showsCalendar
                ) {
                    prefs.showsCalendar.toggle()
                }

                VisualCardDivider(inset: 40)

                VisualToggleRow(
                    icon: "checklist",
                    title: "Tasks",
                    subtitle: model.projects.isOn ? "Off, Tasks leaves the same places." : "Comes with Woozy Todo.",
                    on: prefs.showsTasks,
                    key: .showsTasks,
                    enabled: model.projects.isOn
                ) {
                    prefs.showsTasks.toggle()
                }

                VisualCardDivider(inset: 40)

                VisualToggleRow(
                    icon: "sidebar.left",
                    title: "Active projects in rail",
                    subtitle: "Your active projects under Tasks, a click from each one's tree.",
                    on: prefs.railProjects,
                    key: .railProjects,
                    enabled: model.projects.isOn && prefs.showsTasks
                ) {
                    prefs.railProjects.toggle()
                }
            }
        }
    }

    // MARK: 3. Notifications & Calm Schedule

    private func notificationsCard(prefs: Preferences) -> some View {
        let statusPill = notificationStatusPill(prefs: prefs)

        return SettingsCardSection(
            icon: "bell.badge",
            title: "Notifications & Calm Schedule",
            subtitle: "Stay notified on what matters without breaking your flow."
        ) {
            SettingsBadgePill(statusPill.text, icon: statusPill.icon, tone: statusPill.tone)
        } content: {
            // Mail banner scope tiles
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Mail banners")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                VisualChoiceCardGrid(
                    selection: prefs.notifications,
                    options: notifyScopeOptions,
                    columns: 3,
                    previewHeight: 60,
                    enabled: Preferences.isWired(.notifications)
                ) { scope in
                    prefs.notifications = scope
                    guard scope != .off else { return }
                    Task { bannersDenied = await model.requestNotificationPermission() == .denied }
                } graphic: { scope in
                    NotifyBannerMiniDiagram(scope: scope, active: scope == prefs.notifications)
                }

                if bannersDenied {
                    bannersDeniedNotice
                }
            }

            VisualCardDivider()

            // Interactive Quiet Hours
            VStack(alignment: .leading, spacing: Space.m) {
                VisualToggleRow(
                    icon: "moon.zzz",
                    title: "Quiet hours",
                    subtitle: "No mail banners during these hours. The Dock badge still counts.",
                    on: prefs.quietHours,
                    key: .quietHours,
                    enabled: prefs.notifications != .off
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        prefs.quietHours.toggle()
                    }
                }

                if prefs.quietHours && prefs.notifications != .off {
                    QuietHoursPanel(
                        from: prefs.quietFrom,
                        to: prefs.quietTo,
                        fromEnabled: Preferences.isWired(.quietFrom),
                        toEnabled: Preferences.isWired(.quietTo),
                        onChangeFrom: { prefs.quietFrom = $0 },
                        onChangeTo: { prefs.quietTo = $0 }
                    )
                    .transition(Moves.view(reduce: reduceMotion))
                }
            }

            VisualCardDivider()

            // Calendar & Task Alerts
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Calendar & task alerts")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                VisualToggleRow(
                    icon: "calendar.badge.clock",
                    title: "Event alerts",
                    subtitle: "Alert before each timed calendar event.",
                    on: prefs.eventAlerts,
                    key: .eventAlerts
                ) {
                    withAnimation(Moves.snappy(reduce: reduceMotion)) {
                        turn(&prefs.eventAlerts)
                    }
                }

                if prefs.eventAlerts {
                    eventAlertDetails(prefs: prefs)
                        .transition(Moves.view(reduce: reduceMotion))
                }

                VisualCardDivider(inset: 40)

                VisualToggleRow(
                    icon: "checkmark.circle",
                    title: "Task due reminders",
                    subtitle: "Remind you at the time a task for today is due.",
                    on: prefs.taskReminders,
                    key: .taskReminders
                ) {
                    turn(&prefs.taskReminders)
                }
            }
        }
        .task { if !isSnapshot { bannersDenied = await model.notificationPermission() == .denied } }
    }

    private func eventAlertDetails(prefs: Preferences) -> some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Text("Default alert timing")
                        .type(.small, .semibold)
                        .foregroundStyle(ink.primary)
                    Text("· For events with no alert of their own")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                VisualPillBar(
                    selection: prefs.eventAlertMinutes,
                    options: AlertSettings.eventMinuteChoices.map {
                        VisualPillOption(value: $0, title: "\($0) min", icon: "bell", help: "\($0) min before")
                    },
                    label: "Alert before an event",
                    enabled: Preferences.isWired(.eventAlertMinutes)
                ) { minutes in
                    prefs.eventAlertMinutes = minutes
                }
            }

            VisualCardDivider()

            VisualToggleRow(
                icon: "sunrise",
                title: "All-day events",
                subtitle: "Alert that morning on the first day of an all-day event.",
                on: prefs.allDayMorning,
                key: .allDayMorning
            ) {
                withAnimation(Moves.snappy(reduce: reduceMotion)) {
                    prefs.allDayMorning.toggle()
                }
            }

            if prefs.allDayMorning {
                VisualActionRow(
                    icon: "clock",
                    title: "Morning alert time",
                    subtitle: "When to show all-day event reminders.",
                    key: .allDayHour
                ) {
                    ChoiceMenu.hours(prefs.allDayHour, in: 5...12, label: "Morning alert at") {
                        prefs.allDayHour = $0
                    }
                }
                .transition(Moves.view(reduce: reduceMotion))
            }
        }
        .padding(Space.m)
        .background {
            if ink.style.cards != .ruled {
                shape.fill(ink.paper.opacity(ink.isDark ? 0.5 : 0.72))
            }
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
    }

    private var bannersDeniedNotice: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return HStack(alignment: .center, spacing: Space.s) {
            Image(systemName: "exclamationmark.triangle.fill")
                .icon(IconSize.control, .semibold)
                .foregroundStyle(ink.amber)
                .accessibilityHidden(true)
            Text("Banners are off for Woozy Mail in System Settings → Notifications.")
                .type(.small)
                .foregroundStyle(ink.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.s)
            if !isSnapshot {
                TextButton(title: "Open Settings", tone: .accent, leaves: true, help: "Open macOS Notification settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.amber.opacity(ink.isDark ? 0.16 : 0.10))
            }
        }
        .overlay {
            shape.strokeBorder(ink.amber.opacity(0.45), lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
    }

    // MARK: 4. Dock, To-Do Bar & System

    private func dockAndSystemCard(prefs: Preferences) -> some View {
        SettingsCardSection(
            icon: "menubar.dock.rectangle",
            title: "Dock, To-Do Bar & System",
            subtitle: "App badge count, floating quick-task bar, clock format, and updates."
        ) {
            // Dock badge tiles
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Dock badge")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                VisualChoiceCardGrid(
                    selection: prefs.dockBadge,
                    options: dockBadgeOptions,
                    columns: 3,
                    previewHeight: 62,
                    enabled: Preferences.isWired(.dockBadge)
                ) { badge in
                    prefs.dockBadge = badge
                } graphic: { badge in
                    DockBadgeMiniDiagram(badge: badge, active: badge == prefs.dockBadge)
                }
            }

            VisualCardDivider()

            // To-Do Bar showcase card
            todoBarShowcase

            VisualCardDivider()

            // Clock format 2-card preview
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Clock format")
                    .type(.note, .semibold)
                    .foregroundStyle(ink.primary)

                VisualChoiceCardGrid(
                    selection: prefs.clock,
                    options: clockOptions,
                    columns: 2,
                    previewHeight: 56,
                    enabled: Preferences.isWired(.clock)
                ) { style in
                    prefs.clock = style
                } graphic: { style in
                    ClockFormatMiniPreview(style: style, active: style == prefs.clock)
                }
            }

            VisualCardDivider()

            // Automatic updates
            VisualToggleRow(
                icon: "arrow.down.circle",
                title: "Check for updates automatically",
                subtitle: "New versions come from GitHub. Check for updates… in the app menu looks at once.",
                on: prefs.checksForUpdates,
                key: .checksForUpdates,
                help: "New versions come from GitHub"
            ) {
                prefs.checksForUpdates.toggle()
            }
        }
    }

    private var todoBarShowcase: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let active = todoBarAvailable && todoBarOn

        return VStack(alignment: .leading, spacing: Space.m) {
            // Miniature floating pill illustration header
            HStack(alignment: .center, spacing: Space.m) {
                TodoBarMiniIllustration(active: active)
                    .frame(width: 118, height: 48)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: Space.s) {
                        Text("To-Do Bar")
                            .type(.note, .semibold)
                            .foregroundStyle(ink.primary)
                        FramedKeyCap(text: "⌥Space")
                        SettingsBadgePill(
                            todoBarAvailable ? (todoBarOn ? "Active" : "Off") : "Installed app",
                            tone: active ? .green : .neutral
                        )
                    }
                    Text(todoBarAvailable
                         ? "Your tasks in a small bar at the top of the screen. Option-Space opens it from any app."
                         : "Comes with the installed app.")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(todoBarAvailable ? 1 : Opacity.disabled)
            }

            VisualToggleRow(
                icon: "menubar.rectangle",
                title: "Show the to-do bar",
                subtitle: todoBarAvailable ? "Runs quietly alongside Woozy Mail." : "Available in the installed Woozy Mail app bundle.",
                on: todoBarOn,
                enabled: todoBarAvailable,
                help: "Option-Space opens it from any app"
            ) {
                TodoBarLauncher.shared.setOn(!TodoBarLauncher.shared.isOn)
            }
        }
        .padding(Space.m)
        .background {
            if ink.style.cards != .ruled {
                shape.fill(ink.paper.opacity(ink.isDark ? 0.5 : 0.72))
            }
        }
        .overlay {
            shape.strokeBorder(active ? ink.choiceMark.opacity(0.45) : ink.rule,
                               lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
    }

    // MARK: Preserved Logic & Option Builders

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

    private var opensOnOptions: [VisualChoiceOption<OpensOn>] {
        opensOnChoices.map { choice in
            let subtitle: String = {
                switch choice {
                case .home: "Daily overview"
                case .mail: "Straight to inbox"
                case .calendar: "Schedule first"
                case .tasks: "Projects & to-dos"
                case .lastUsed: "Resume last screen"
                }
            }()
            return VisualChoiceOption(value: choice, title: choice.title, subtitle: subtitle)
        }
    }

    private var notifyScopeOptions: [VisualChoiceOption<NotifyScope>] {
        NotifyScope.allCases.map { scope in
            switch scope {
            case .needsYou:
                VisualChoiceOption(value: scope, title: "Needs you", subtitle: "Only important mail", help: scope.title)
            case .allUnread:
                VisualChoiceOption(value: scope, title: "All mail", subtitle: "Every new email", help: scope.title)
            case .off:
                VisualChoiceOption(value: scope, title: "Off", subtitle: "No mail banners", help: scope.title)
            }
        }
    }

    private var dockBadgeOptions: [VisualChoiceOption<DockBadge>] {
        DockBadge.allCases.map { badge in
            switch badge {
            case .needsYou:
                VisualChoiceOption(value: badge, title: "Needs you", subtitle: "Unread mail needing you", help: badge.title)
            case .allUnread:
                VisualChoiceOption(value: badge, title: "All unread", subtitle: "Every unread message", help: badge.title)
            case .off:
                VisualChoiceOption(value: badge, title: "No badge", subtitle: "Keep the Dock calm", help: badge.title)
            }
        }
    }

    private var clockOptions: [VisualChoiceOption<ClockStyle>] {
        ClockStyle.allCases.map { style in
            switch style {
            case .twelveHour:
                VisualChoiceOption(value: style, title: "12-hour", subtitle: "e.g. 2:30 pm", help: style.title)
            case .twentyFourHour:
                VisualChoiceOption(value: style, title: "24-hour", subtitle: "e.g. 14:30", help: style.title)
            }
        }
    }

    private func notificationStatusPill(prefs: Preferences) -> (text: String, icon: String?, tone: SettingsBadgePill.Tone) {
        if bannersDenied {
            return ("Off in macOS", "exclamationmark.circle.fill", .amber)
        }
        if prefs.notifications == .off {
            return ("Banners off", "bell.slash", .neutral)
        }
        if prefs.quietHours {
            return ("Quiet hours on", "moon.fill", .accent)
        }
        return ("Active", "checkmark.circle.fill", .green)
    }
}

// MARK: - Accounts Settings

struct AccountsSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink

    var body: some View {
        let prefs = model.preferences
        let connectedCount = model.accounts.count

        VStack(alignment: .leading, spacing: Space.l) {
            // 1. Your Mail Accounts Card
            SettingsCardSection(
                icon: "at",
                title: "Your Mail Accounts",
                subtitle: "Add Gmail, Outlook, iCloud, Fastmail, or IMAP. Each account's dot marks its mail in your unified inbox."
            ) {
                SettingsBadgePill(
                    connectedCount == 0
                        ? "None connected"
                        : (connectedCount == 1 ? "1 connected" : "\(connectedCount) connected"),
                    icon: connectedCount == 0 ? "exclamationmark.circle" : "checkmark.circle.fill",
                    tone: connectedCount == 0 ? .amber : .green
                )
            } content: {
                if let accounts = model.accountsSettings {
                    MailAccountsContent(model: accounts, showsIntro: false, compactSignatures: true)
                } else {
                    unavailableAccountsNotice
                }
            }

            // 2. Default Sending Account Card
            SettingsCardSection(
                icon: "paperplane",
                title: "Default Sending Account",
                subtitle: "Choose which address brand-new emails start from."
            ) {
                VisualActionRow(
                    icon: "envelope.arrow.triangle.branch",
                    title: "New emails are sent from",
                    subtitle: "Replies and forwards always match the account the email came to.",
                    key: .newMailFrom
                ) {
                    ChoiceMenu(value: shownFrom, options: fromOptions, label: "New emails are sent from") {
                        prefs.newMailFrom = $0
                    }
                }

                if !model.newMailAccounts.isEmpty && model.newMailAccounts.count <= 5 {
                    VisualCardDivider()
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text("Quick pick")
                            .type(.tiny, .semibold, role: .label)
                            .foregroundStyle(ink.secondary)
                        VisualPillBar(
                            selection: shownFrom,
                            options: quickFromPillOptions,
                            label: "New emails are sent from",
                            enabled: Preferences.isWired(.newMailFrom)
                        ) { picked in
                            prefs.newMailFrom = picked
                        }
                    }
                }
            }

            // 3. Reset Row
            ResetRow(preferences: prefs, page: .accounts)
        }
    }

    private var unavailableAccountsNotice: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return HStack(alignment: .center, spacing: Space.m) {
            Image(systemName: "tray.2")
                .icon(18, .medium)
                .foregroundStyle(ink.secondary)
                .frame(width: 34, height: 34)
                .background {
                    if ink.style.controls != .lined {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                            .fill(ink.wash)
                    }
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Accounts are added and removed in the installed app.")
                    .type(.note, .medium)
                    .foregroundStyle(ink.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("In sample or preview mode, your real accounts are never modified.")
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .background {
            if ink.style.cards != .ruled {
                shape.fill(ink.paper.opacity(ink.isDark ? 0.5 : 0.72))
            }
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
    }

    private var fromOptions: [ChoiceMenu<LastOrPicked>.Option] {
        [.init(value: .lastUsed, title: "The one you last sent from")]
            + model.newMailAccounts.map { .init(value: .picked($0.id), title: "\($0.label), \($0.email)", dot: ink.accountDot($0)) }
    }

    private var quickFromPillOptions: [VisualPillOption<LastOrPicked>] {
        [VisualPillOption(value: .lastUsed, title: "Last sent from", icon: "clock.arrow.circlepath", help: "The one you last sent from")]
            + model.newMailAccounts.map { account in
                VisualPillOption(
                    value: .picked(account.id),
                    title: account.label.isEmpty ? account.email : account.label,
                    dot: ink.accountDot(account),
                    help: account.email
                )
            }
    }

    /// An account picked and since removed reads as "last sent from", which is what a new email then does.
    private var shownFrom: LastOrPicked {
        let kept = model.preferences.newMailFrom
        return fromOptions.contains { $0.value == kept } ? kept : .lastUsed
    }
}

// MARK: - Quiet Hours Interactive 24-Hour Timeline Panel

private struct QuietHoursPanel: View {
    var from: Int
    var to: Int
    var fromEnabled: Bool
    var toEnabled: Bool
    var onChangeFrom: (Int) -> Void
    var onChangeTo: (Int) -> Void
    @Environment(\.ink) private var ink

    private var durationHours: Int {
        let start = ((from % 24) + 24) % 24
        let end = ((to % 24) + 24) % 24
        guard start != end else { return 0 }
        return start < end ? (end - start) : (24 - start + end)
    }

    private func isQuietHour(_ hour: Int) -> Bool {
        let start = ((from % 24) + 24) % 24
        let end = ((to % 24) + 24) % 24
        guard start != end else { return false }
        return start < end ? (hour >= start && hour < end) : (hour >= start || hour < end)
    }

    private func hourLabel(_ hour: Int) -> String {
        let normalized = ((hour % 24) + 24) % 24
        return readableTime(String(format: "%02d:00", normalized)) ?? "\(normalized):00"
    }

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(alignment: .leading, spacing: Space.m) {
            // Header summary
            HStack(alignment: .center, spacing: Space.s) {
                Image(systemName: durationHours > 0 ? "moon.stars.fill" : "sun.max")
                    .icon(IconSize.inline, .semibold)
                    .foregroundStyle(durationHours > 0 ? ink.accentGlyph : ink.secondary)
                    .accessibilityHidden(true)
                Text(durationHours > 0
                     ? "Quiet from \(hourLabel(from)) until \(hourLabel(to))"
                     : "Same start and end hour — banners stay on")
                    .type(.small, .medium)
                    .foregroundStyle(ink.primary)
                Spacer(minLength: Space.s)
                SettingsBadgePill(
                    durationHours > 0 ? "\(durationHours)h quiet" : "0h",
                    tone: durationHours > 0 ? .accent : .neutral
                )
            }

            // Visual 24-hour day/night bar
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(0..<24, id: \.self) { hour in
                        let quiet = isQuietHour(hour)
                        let isNight = hour < 6 || hour >= 20
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
                            .fill(segmentColour(quiet: quiet, isNight: isNight))
                            .frame(maxWidth: .infinity)
                            .frame(height: quiet ? 16 : 12)
                            .overlay {
                                if quiet && ink.increaseContrast {
                                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
                                        .strokeBorder(ink.choiceMark, lineWidth: 1)
                                }
                            }
                            .help("\(hourLabel(hour)) — \(quiet ? "Quiet" : "Banners allowed")")
                    }
                }
                .frame(height: 18, alignment: .center)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(durationHours > 0
                                    ? "24-hour schedule: quiet from \(hourLabel(from)) until \(hourLabel(to)), \(durationHours) hours"
                                    : "24-hour schedule: no quiet hours active")

                // Day/night markers across the 24h bar
                HStack {
                    tickLabel(icon: "moon.fill", text: hourLabel(0))
                    Spacer(minLength: 0)
                    tickLabel(icon: "sunrise.fill", text: hourLabel(6))
                    Spacer(minLength: 0)
                    tickLabel(icon: "sun.max.fill", text: hourLabel(12))
                    Spacer(minLength: 0)
                    tickLabel(icon: "sunset.fill", text: hourLabel(18))
                    Spacer(minLength: 0)
                    tickLabel(icon: "moon.fill", text: hourLabel(0))
                }
            }

            // Crisp From / Until pickers
            HStack(spacing: Space.m) {
                pickerChip(title: "From", icon: "moon") {
                    ChoiceMenu.hours(from, in: 0...23, label: "Quiet from", pick: onChangeFrom)
                        .disabled(!fromEnabled)
                }
                pickerChip(title: "Until", icon: "sunrise") {
                    ChoiceMenu.hours(to, in: 0...23, label: "Quiet until", pick: onChangeTo)
                        .disabled(!toEnabled)
                }
            }
        }
        .padding(Space.m)
        .background {
            if ink.style.cards != .ruled {
                shape.fill(ink.paper.opacity(ink.isDark ? 0.5 : 0.72))
            }
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline)
        }
    }

    private func segmentColour(quiet: Bool, isNight: Bool) -> Color {
        if quiet {
            return ink.accent.opacity(ink.isDark ? 0.85 : 0.78)
        }
        if isNight {
            return ink.secondary.opacity(ink.isDark ? 0.24 : 0.16)
        }
        return ink.amber.opacity(ink.isDark ? 0.28 : 0.22)
    }

    private func tickLabel(icon: String, text: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(ink.secondary.opacity(0.85))
                .accessibilityHidden(true)
            Text(text)
                .type(.tiny)
                .foregroundStyle(ink.secondary)
                .monospacedDigit()
        }
    }

    private func pickerChip<Control: View>(title: String, icon: String, @ViewBuilder control: () -> Control) -> some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        return HStack(spacing: Space.s) {
            Image(systemName: icon)
                .icon(IconSize.inline, .medium)
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
            Text(title)
                .type(.small, .medium)
                .foregroundStyle(ink.secondary)
            Spacer(minLength: Space.xs)
            control()
        }
        .padding(.horizontal, Space.s + Space.hair)
        .frame(minHeight: Height.compact + 2)
        .frame(maxWidth: .infinity)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.wash.opacity(0.65))
            }
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
        }
    }
}

// MARK: - Miniature Visual Diagrams

/// Miniature app-window preview for each "Opens on" destination.
private struct OpensOnMiniDiagram: View {
    var choice: OpensOn
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 4
        let windowShape = RoundedRectangle(cornerRadius: r, style: .continuous)
        let highlight = active ? ink.accent : ink.secondary.opacity(0.55)

        HStack(spacing: 0) {
            // Mini left rail
            VStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(railDotColour(index: index, highlight: highlight))
                        .frame(width: 9, height: 3)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(width: 17)
            .background(ink.sidebar.opacity(ink.isDark ? 0.9 : 0.75))

            Rectangle()
                .fill(ink.rule)
                .frame(width: 0.5)

            // Mini main canvas tailored to the choice
            canvas(highlight: highlight)
                .padding(5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ink.paper)
        }
        .frame(width: 88, height: 44)
        .clipShape(windowShape)
        .overlay {
            windowShape.strokeBorder(active ? ink.choiceMark.opacity(0.65) : ink.rule, lineWidth: 0.75)
        }
        .accessibilityHidden(true)
    }

    private func railDotColour(index: Int, highlight: Color) -> Color {
        switch (choice, index) {
        case (.home, 0), (.mail, 1), (.calendar, 2), (.tasks, 3):
            return highlight
        default:
            return ink.secondary.opacity(0.28)
        }
    }

    @ViewBuilder
    private func canvas(highlight: Color) -> some View {
        switch choice {
        case .home:
            VStack(spacing: 3) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(highlight.opacity(0.25))
                    .frame(height: 11)
                    .overlay(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(highlight)
                            .frame(width: 24, height: 3)
                            .padding(.leading, 4)
                    }
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(ink.wash)
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(ink.wash)
                    RoundedRectangle(cornerRadius: 2, style: .continuous).fill(ink.wash)
                }
            }
        case .mail:
            HStack(spacing: 4) {
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(highlight.opacity(0.32)).frame(height: 7)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(ink.wash).frame(height: 7)
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(ink.wash).frame(height: 7)
                    Spacer(minLength: 0)
                }
                .frame(width: 22)
                VStack(alignment: .leading, spacing: 3) {
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.primary.opacity(0.5)).frame(width: 26, height: 3)
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.secondary.opacity(0.3)).frame(height: 2.5)
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.secondary.opacity(0.22)).frame(width: 28, height: 2.5)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .calendar:
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { col in
                    VStack(spacing: 2.5) {
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(ink.secondary.opacity(0.25))
                            .frame(height: 2.5)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(col == 1 ? highlight.opacity(0.75) : ink.wash)
                            .frame(height: col == 0 ? 9 : 13)
                        if col != 1 {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(col == 2 ? highlight.opacity(0.45) : ink.wash)
                                .frame(height: 8)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        case .tasks:
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Circle().fill(highlight).frame(width: 5, height: 5)
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.primary.opacity(0.45)).frame(width: 24, height: 3)
                }
                HStack(spacing: 4) {
                    Rectangle().fill(ink.rule).frame(width: 6, height: 1)
                    Circle().fill(ink.green.opacity(0.8)).frame(width: 5, height: 5)
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.secondary.opacity(0.35)).frame(width: 26, height: 3)
                }
                .padding(.leading, 4)
                HStack(spacing: 4) {
                    Rectangle().fill(ink.rule).frame(width: 6, height: 1)
                    Circle().strokeBorder(ink.secondary.opacity(0.6), lineWidth: 1).frame(width: 5, height: 5)
                    RoundedRectangle(cornerRadius: 1, style: .continuous).fill(ink.secondary.opacity(0.3)).frame(width: 20, height: 3)
                }
                .padding(.leading, 4)
                Spacer(minLength: 0)
            }
        case .lastUsed:
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(highlight)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(ink.secondary.opacity(0.28))
                    .frame(width: 30, height: 2.5)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

/// Miniature macOS notification banner preview for each `NotifyScope`.
private struct NotifyBannerMiniDiagram: View {
    var scope: NotifyScope
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let highlight = active ? ink.accent : ink.secondary
        let r: CGFloat = ink.style.squareShapes ? 0 : 6
        let bannerShape = RoundedRectangle(cornerRadius: r, style: .continuous)

        Group {
            switch scope {
            case .needsYou:
                HStack(spacing: 6) {
                    ZStack {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous)
                            .fill(highlight.opacity(0.2))
                            .frame(width: 20, height: 20)
                        Image(systemName: "person.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(highlight)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(ink.primary.opacity(0.65))
                                .frame(width: 34, height: 3.5)
                            Circle()
                                .fill(highlight)
                                .frame(width: 4.5, height: 4.5)
                        }
                        RoundedRectangle(cornerRadius: 1, style: .continuous)
                            .fill(ink.secondary.opacity(0.35))
                            .frame(width: 46, height: 3)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(bannerShape.fill(ink.raised))
                .overlay(bannerShape.strokeBorder(active ? ink.choiceMark.opacity(0.6) : ink.rule, lineWidth: 0.75))

            case .allUnread:
                ZStack(alignment: .top) {
                    bannerShape
                        .fill(ink.wash)
                        .overlay(bannerShape.strokeBorder(ink.rule.opacity(0.7), lineWidth: 0.6))
                        .frame(width: 82, height: 26)
                        .offset(y: 12)

                    HStack(spacing: 6) {
                        ZStack {
                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous)
                                .fill(highlight.opacity(0.18))
                                .frame(width: 18, height: 18)
                            Image(systemName: "envelope.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(highlight)
                        }
                        VStack(alignment: .leading, spacing: 2.5) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(ink.primary.opacity(0.6))
                                .frame(width: 38, height: 3)
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(ink.secondary.opacity(0.35))
                                .frame(width: 48, height: 2.5)
                        }
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 6)
                    .background(bannerShape.fill(ink.raised))
                    .overlay(bannerShape.strokeBorder(active ? ink.choiceMark.opacity(0.6) : ink.rule, lineWidth: 0.75))
                    .offset(y: -4)
                }
                .frame(height: 40)

            case .off:
                VStack(spacing: 4) {
                    Image(systemName: "bell.slash")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(active ? ink.primary : ink.secondary.opacity(0.75))
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(ink.rule)
                        .frame(width: 34, height: 2.5)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Miniature macOS Dock app icon + badge counter illustration for each `DockBadge`.
private struct DockBadgeMiniDiagram: View {
    var badge: DockBadge
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let iconRadius: CGFloat = ink.style.squareShapes ? 0 : 9
        let iconShape = RoundedRectangle(cornerRadius: iconRadius, style: .continuous)

        ZStack(alignment: .topTrailing) {
            ZStack {
                iconShape
                    .fill(active ? ink.accent.opacity(ink.isDark ? 0.24 : 0.14) : ink.raised)
                iconShape
                    .strokeBorder(active ? ink.choiceMark.opacity(0.65) : ink.rule, lineWidth: 1)
                Image(systemName: "envelope.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(active ? ink.accentGlyph : ink.secondary)
            }
            .frame(width: 38, height: 38)

            if badge != .off {
                Text(badge == .needsYou ? "2" : "14")
                    .font(.system(size: 9, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, badge == .needsYou ? 0 : 4)
                    .frame(minWidth: 16, minHeight: 16)
                    .background {
                        Capsule().fill(ink.red)
                    }
                    .overlay {
                        Capsule().strokeBorder(ink.paper, lineWidth: 1.5)
                    }
                    .offset(x: 6, y: -5)
            }
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }
}

/// Miniature floating To-Do Bar pill illustration.
private struct TodoBarMiniIllustration: View {
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let screenRadius: CGFloat = ink.style.squareShapes ? 0 : 6
        let screenShape = RoundedRectangle(cornerRadius: screenRadius, style: .continuous)
        let pillShape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 999, style: .continuous)

        ZStack(alignment: .top) {
            screenShape
                .fill(ink.ground.base.opacity(ink.isDark ? 0.9 : 0.8))
            screenShape
                .strokeBorder(ink.rule, lineWidth: ink.hairline)

            // Tiny macOS menu bar strip
            Rectangle()
                .fill(ink.sidebar.opacity(0.8))
                .frame(height: 8)
                .clipShape(screenShape)

            // Floating To-Do Bar pill near top
            HStack(spacing: 5) {
                Circle()
                    .strokeBorder(active ? ink.accentGlyph : ink.secondary, lineWidth: 1.25)
                    .frame(width: 8, height: 8)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(active ? ink.primary.opacity(0.75) : ink.secondary.opacity(0.4))
                    .frame(width: 44, height: 3.5)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(active ? ink.amber : ink.secondary.opacity(0.35))
                    .frame(width: 14, height: 3)
            }
            .padding(.horizontal, 7)
            .frame(width: 96, height: 18)
            .background(pillShape.fill(ink.raised))
            .overlay(pillShape.strokeBorder(active ? ink.choiceMark.opacity(0.75) : ink.rule, lineWidth: 0.75))
            .offset(y: 14)
        }
        .clipShape(screenShape)
        .opacity(active ? 1 : 0.65)
        .accessibilityHidden(true)
    }
}

/// Crisp live time preview for 12-hour vs 24-hour clock format cards.
private struct ClockFormatMiniPreview: View {
    var style: ClockStyle
    var active: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock")
                .icon(IconSize.control, active ? .semibold : .regular)
                .foregroundStyle(active ? ink.accentGlyph : ink.secondary)
            Text(style == .twelveHour ? "2:30 pm" : "14:30")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(active ? ink.primary : ink.secondary)
        }
        .accessibilityHidden(true)
    }
}

/// Subtle keycap pill wrapper around `KeyCap` for inline shortcut highlights like `⌥Space`.
private struct FramedKeyCap: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : 4
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        KeyCap(text: text)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background {
                if ink.style.controls != .lined {
                    shape.fill(ink.wash)
                }
            }
            .overlay {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
            }
    }
}
