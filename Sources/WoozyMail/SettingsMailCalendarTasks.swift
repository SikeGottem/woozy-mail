// Visual Settings pages for Mail, Calendar, and Tasks: miniature live wireframes, tactile choice grids, pill bars,
// friendly time-slot cards, a live calendar preview, dual-clock time zone badge, and progressive disclosure for fine-tuning.
import SwiftUI
import WoozyMailCore

// MARK: - Mail

struct MailSettings: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let prefs = model.preferences

        VStack(alignment: .leading, spacing: Space.l) {
            // 1. Inbox Layout (Live Mini-Wireframes + Receipts & Opening Filter)
            SettingsCardSection(
                icon: "rectangle.split.3x1",
                title: "Inbox layout",
                subtitle: "Shape how your list, reading pane, and everyday sections appear."
            ) {
                // Side-by-side live interactive layout wireframe cards
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: Space.s, alignment: .top),
                        GridItem(.flexible(), spacing: Space.s, alignment: .top),
                    ],
                    spacing: Space.s
                ) {
                    MailLayoutWireframeCard(
                        title: "Second line in list",
                        status: prefs.secondLine ? "Showing" : "Compact",
                        subtitle: prefs.secondLine
                            ? "Preview or subject line under each sender."
                            : "Compact single-line rows for faster scanning.",
                        on: prefs.secondLine,
                        enabled: Preferences.isWired(.secondLine)
                    ) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            prefs.secondLine.toggle()
                        }
                    } wireframe: {
                        SecondLineWireframe(showsSecondLine: prefs.secondLine)
                    }

                    MailLayoutWireframeCard(
                        title: "Today beside mail",
                        status: prefs.todayBesideMail ? "3-pane" : "2-pane",
                        subtitle: prefs.todayBesideMail
                            ? "Today's calendar strip stays visible on wide screens."
                            : "Spacious reading pane takes the full width.",
                        on: prefs.todayBesideMail,
                        enabled: Preferences.isWired(.todayBesideMail)
                    ) {
                        withAnimation(Moves.snappy(reduce: reduceMotion)) {
                            prefs.todayBesideMail.toggle()
                        }
                    } wireframe: {
                        TodayBesideMailWireframe(showsTodayStrip: prefs.todayBesideMail)
                    }
                }

                VisualCardDivider()

                // Receipts & Newsletters fold
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Receipts & newsletters")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Text("Choose how low-priority receipts and newsletters start when the app opens.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VisualChoiceCardGrid(
                        selection: prefs.receiptsStartOpen,
                        options: [
                            VisualChoiceOption(value: .folded, title: "Folded", subtitle: "Tucked away cleanly", help: ReceiptsStart.folded.title),
                            VisualChoiceOption(value: .open, title: "Open", subtitle: "Expanded at launch", help: ReceiptsStart.open.title),
                            VisualChoiceOption(value: .lastUsed, title: "Remember", subtitle: "As you left them", help: ReceiptsStart.lastUsed.title),
                        ],
                        columns: 3,
                        previewHeight: 54,
                        enabled: Preferences.isWired(.receiptsStartOpen)
                    ) { choice in
                        prefs.receiptsStartOpen = choice
                    } graphic: { choice in
                        ReceiptsFoldDiagram(mode: choice)
                    }
                }

                VisualCardDivider()

                // Opening Filter
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Opening filter")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Text("Which inbox view the list starts on when you open Woozy Mail.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VisualPillBar(
                        selection: prefs.openingFilter,
                        options: [
                            VisualPillOption(value: .lastUsed, title: "Last used", icon: "clock.arrow.circlepath", help: OpeningFilter.lastUsed.title),
                            VisualPillOption(value: .all, title: "All", icon: "tray.full", help: OpeningFilter.all.title),
                            VisualPillOption(value: .unread, title: "Unread", icon: "envelope.badge", help: OpeningFilter.unread.title),
                            VisualPillOption(value: .important, title: "Important", icon: "star", help: OpeningFilter.important.title),
                        ],
                        label: "The list opens on",
                        enabled: Preferences.isWired(.openingFilter)
                    ) { choice in
                        prefs.openingFilter = choice
                    }
                }
            }

            // 2. Sending & Safety Card
            SettingsCardSection(
                icon: "paperplane",
                title: "Sending & safety",
                subtitle: "Give yourself a moment to pull an email back and set your default reply."
            ) {
                // Undo send countdown
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .center, spacing: Space.s) {
                        Text("Undo send delay")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Spacer(minLength: 0)
                        SettingsBadgePill(
                            prefs.undoSendSeconds == 0 ? "Instant send" : "\(prefs.undoSendSeconds)s safety window",
                            icon: prefs.undoSendSeconds == 0 ? "bolt.fill" : "arrow.uturn.backward",
                            tone: prefs.undoSendSeconds == 0 ? .neutral : .accent
                        )
                    }

                    VisualPillBar(
                        selection: prefs.undoSendSeconds,
                        options: undoSendOptions,
                        label: "Undo send",
                        enabled: Preferences.isWired(.undoSendSeconds)
                    ) { secs in
                        prefs.undoSendSeconds = secs
                    }

                    Text(
                        prefs.undoSendSeconds == 0
                            ? "Emails leave immediately when you click Send, with no hold window."
                            : "Holds outgoing mail for \(prefs.undoSendSeconds) seconds so you can catch typos and pull it back with Undo."
                    )
                    .type(.small)
                    .foregroundStyle(ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }

                VisualCardDivider()

                // Default Reply 2-card icon picker with R keycap hint
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack(alignment: .center, spacing: Space.s) {
                        Text("Default reply")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Spacer(minLength: 0)
                        HStack(spacing: 4) {
                            Text("Shortcut")
                                .type(.tiny)
                                .foregroundStyle(ink.secondary)
                            MiniKeycapBadge(text: "R")
                        }
                    }

                    VisualChoiceCardGrid(
                        selection: prefs.replyDefault,
                        options: [
                            VisualChoiceOption(
                                value: .replyAll,
                                title: "Everyone on the email",
                                subtitle: "Reply all to keep the whole thread in the loop",
                                help: ReplyDefault.replyAll.title
                            ),
                            VisualChoiceOption(
                                value: .reply,
                                title: "Only the sender",
                                subtitle: "Reply directly to just the person who wrote you",
                                help: ReplyDefault.reply.title
                            ),
                        ],
                        columns: 2,
                        previewHeight: 54,
                        enabled: Preferences.isWired(.replyDefault)
                    ) { choice in
                        prefs.replyDefault = choice
                    } graphic: { choice in
                        ReplyDefaultDiagram(mode: choice)
                    }
                }
            }

            // 3. Reading & Privacy Shield Card
            SettingsCardSection(
                icon: "checkmark.shield",
                title: "Reading & privacy",
                subtitle: "Block hidden tracking pixels, control web pictures, and choose triage flow."
            ) {
                VisualToggleRow(
                    icon: "checkmark.shield.fill",
                    title: "Block email trackers",
                    subtitle: "Strips hidden tracking pixels senders use to see when you opened mail.",
                    on: prefs.blockTrackers,
                    key: .blockTrackers
                ) {
                    prefs.blockTrackers.toggle()
                }

                VisualCardDivider()

                VStack(alignment: .leading, spacing: Space.s) {
                    VisualActionRow(
                        icon: "photo",
                        title: "Remote web pictures",
                        subtitle: "Loading web images can tell the sender you opened the email.",
                        key: .remoteImages
                    ) {
                        VisualPillBar(
                            selection: prefs.remoteImages,
                            options: [
                                VisualPillOption(value: .load, title: "Load", icon: "photo", help: RemoteImages.load.title),
                                VisualPillOption(value: .block, title: "Don't load", icon: "eye.slash", help: RemoteImages.block.title),
                            ],
                            label: "Pictures from the web",
                            enabled: Preferences.isWired(.remoteImages)
                        ) { choice in
                            prefs.remoteImages = choice
                        }
                    }
                }

                VisualCardDivider()

                // After Archiving mini-flow tiles
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("After archiving")
                            .type(.note, .medium)
                            .foregroundStyle(ink.primary)
                        Text("Where Woozy Mail takes you right after you archive an open email.")
                            .type(.small)
                            .foregroundStyle(ink.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    VisualChoiceCardGrid(
                        selection: prefs.afterArchive,
                        options: [
                            VisualChoiceOption(value: .nextEmail, title: "Next email", subtitle: "Keep moving through triage", help: AfterArchive.nextEmail.title),
                            VisualChoiceOption(value: .backToList, title: "Back to list", subtitle: "Return to your inbox", help: AfterArchive.backToList.title),
                            VisualChoiceOption(value: .automatic, title: "Automatic", subtitle: "Next when wide, list narrow", help: AfterArchive.automatic.title),
                        ],
                        columns: 3,
                        previewHeight: 54,
                        enabled: Preferences.isWired(.afterArchive)
                    ) { choice in
                        prefs.afterArchive = choice
                    } graphic: { choice in
                        AfterArchiveFlowDiagram(mode: choice)
                    }
                }
            }

            // 4. Snooze Schedule Card (3-column time-slot cards)
            SettingsCardSection(
                icon: "zzz",
                title: "Snooze schedule",
                subtitle: "Personalise the quick presets offered whenever you snooze an email."
            ) {
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: Space.s, alignment: .top), count: 3),
                    spacing: Space.s
                ) {
                    SnoozeSlotCard(
                        icon: "sunrise.fill",
                        tint: ink.amber,
                        title: "Tomorrow morning",
                        detail: "Also for Next week",
                        enabled: Preferences.isWired(.snoozeMorningHour)
                    ) {
                        ChoiceMenu.hours(prefs.snoozeMorningHour, in: 5...12, label: "Tomorrow morning is") {
                            prefs.snoozeMorningHour = $0
                        }
                    }

                    SnoozeSlotCard(
                        icon: "sun.max.fill",
                        tint: ink.accentGlyph,
                        title: "This weekend",
                        detail: "On Saturday",
                        enabled: Preferences.isWired(.snoozeWeekendHour)
                    ) {
                        ChoiceMenu.hours(prefs.snoozeWeekendHour, in: 6...14, label: "This weekend is") {
                            prefs.snoozeWeekendHour = $0
                        }
                    }

                    SnoozeSlotCard(
                        icon: "clock.fill",
                        tint: ink.green,
                        title: "Later today",
                        detail: "Hours from now",
                        enabled: Preferences.isWired(.snoozeLaterHours)
                    ) {
                        ChoiceMenu(
                            value: prefs.snoozeLaterHours,
                            options: (Preferences.Key.snoozeLaterHours.numbers ?? [1, 2, 3, 4, 6]).map {
                                .init(value: $0, title: $0 == 1 ? "1 hour on" : "\($0) hours on")
                            },
                            label: "Later today is"
                        ) {
                            prefs.snoozeLaterHours = $0
                        }
                    }
                }
            }

            // 5. More Mail Details (Progressive Disclosure)
            VisualDisclosureCard(
                icon: "slider.horizontal.3",
                title: "More mail details",
                subtitle: "Read status, plain text reading, background sync cadence, and undo toast duration.",
                initiallyExpanded: isSnapshot
            ) {
                VisualToggleRow(
                    icon: "envelope.open",
                    title: "Mark as read on open",
                    subtitle: "Automatically mark unread emails as read as soon as you view them.",
                    on: prefs.marksReadOnOpen,
                    key: .marksReadOnOpen
                ) {
                    prefs.marksReadOnOpen.toggle()
                }

                VisualCardDivider()

                VisualToggleRow(
                    icon: "doc.plaintext",
                    title: "Open designed emails as plain text",
                    subtitle: "Show clean plain text first for styled newsletters and HTML messages.",
                    on: prefs.plainTextFirst,
                    key: .plainTextFirst
                ) {
                    prefs.plainTextFirst.toggle()
                }

                VisualCardDivider()

                VisualActionRow(
                    icon: "arrow.clockwise",
                    title: "Check for new mail every",
                    subtitle: "How often Woozy Mail checks your accounts in the background.",
                    key: .refreshSeconds
                ) {
                    ChoiceMenu(
                        value: prefs.refreshSeconds,
                        options: (Preferences.Key.refreshSeconds.numbers ?? [30, 60, 300, 900]).map {
                            .init(value: $0, title: Self.every($0))
                        },
                        label: "Check for new mail every"
                    ) {
                        prefs.refreshSeconds = $0
                    }
                }

                VisualCardDivider()

                VisualActionRow(
                    icon: "clock.arrow.circlepath",
                    title: "Undo toast duration",
                    subtitle: "How long Undo stays offered after Archive, Star, Snooze, and the like.",
                    key: .undoSeconds
                ) {
                    ChoiceMenu(
                        value: prefs.undoSeconds,
                        options: (Preferences.Key.undoSeconds.numbers ?? [5, 7, 10, 15]).map {
                            .init(value: $0, title: "\($0) seconds")
                        },
                        label: "Undo stays for"
                    ) {
                        prefs.undoSeconds = $0
                    }
                }
            }

            ResetRow(preferences: prefs, page: .mail)
        }
    }

    private var undoSendOptions: [VisualPillOption<Int>] {
        (Preferences.Key.undoSendSeconds.numbers ?? [0, 5, 8, 15, 30]).map { secs in
            if secs == 0 {
                return VisualPillOption(value: 0, title: "0s Off", icon: "bolt.fill", help: "Off, send at once")
            }
            return VisualPillOption(value: secs, title: "\(secs)s", help: "\(secs) seconds")
        }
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
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let prefs = model.preferences

        VStack(alignment: .leading, spacing: Space.l) {
            // 1. Live Mini-Calendar Preview & View Card
            SettingsCardSection(
                icon: "calendar",
                title: "Calendar view & week rhythm",
                subtitle: "See your week columns and opening layout update live as you tune them."
            ) {
                LiveMiniCalendarPreview(
                    opensOn: prefs.calendarOpensOn,
                    weekStart: prefs.weekStart,
                    showsWeekends: prefs.showsWeekends,
                    dayStartsHour: prefs.dayStartsHour
                )

                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Opens on")
                        .type(.note, .medium)
                        .foregroundStyle(ink.primary)
                    VisualChoiceCardGrid(
                        selection: prefs.calendarOpensOn,
                        options: [
                            VisualChoiceOption(value: .day, title: "Day", subtitle: "Focused timeline", help: CalendarOpensOn.day.title),
                            VisualChoiceOption(value: .week, title: "Week", subtitle: "Full week grid", help: CalendarOpensOn.week.title),
                            VisualChoiceOption(value: .month, title: "Month", subtitle: "Big picture", help: CalendarOpensOn.month.title),
                            VisualChoiceOption(value: .lastUsed, title: "Last used", subtitle: "Where you left off", help: CalendarOpensOn.lastUsed.title),
                        ],
                        columns: 4,
                        previewHeight: 52,
                        enabled: Preferences.isWired(.calendarOpensOn)
                    ) { choice in
                        prefs.calendarOpensOn = choice
                    } graphic: { choice in
                        CalendarViewDiagram(mode: choice)
                    }
                }

                VisualCardDivider()

                VisualActionRow(
                    icon: "calendar.day.timeline.left",
                    title: "Week starts on",
                    subtitle: "First day column in week and month views.",
                    key: .weekStart
                ) {
                    VisualPillBar(
                        selection: prefs.weekStart,
                        options: [
                            VisualPillOption(value: .monday, title: "Monday"),
                            VisualPillOption(value: .sunday, title: "Sunday"),
                            VisualPillOption(value: .saturday, title: "Saturday"),
                        ],
                        label: "Week starts on",
                        enabled: Preferences.isWired(.weekStart)
                    ) { choice in
                        prefs.weekStart = choice
                    }
                }

                VisualCardDivider()

                VisualToggleRow(
                    icon: "sun.max",
                    title: "Show weekends",
                    subtitle: "Off shows Monday to Friday in week view. Month view always keeps all seven days.",
                    on: prefs.showsWeekends,
                    key: .showsWeekends
                ) {
                    prefs.showsWeekends.toggle()
                }
            }

            // 2. Schedule & Time Zones Card
            SettingsCardSection(
                icon: "globe",
                title: "Schedule & time zones",
                subtitle: "Choose when your day begins and add a companion time zone beside the hour gutter."
            ) {
                VisualActionRow(
                    icon: "sunrise",
                    title: "Day starts at",
                    subtitle: "First hour scrolled into view on days other than today.",
                    key: .dayStartsHour
                ) {
                    ChoiceMenu.hours(prefs.dayStartsHour, in: 0...12, label: "Days start at") {
                        prefs.dayStartsHour = $0
                    }
                }

                VisualCardDivider()

                VStack(alignment: .leading, spacing: Space.s) {
                    VisualActionRow(
                        icon: "globe",
                        title: "Second time zone",
                        subtitle: "Shown beside day and week hours, and included when sharing free times.",
                        key: .secondTimeZone
                    ) {
                        ChoiceMenu(
                            value: shownSecondTimeZone,
                            options: secondTimeZoneOptions,
                            label: "Second time zone"
                        ) {
                            prefs.secondTimeZone = $0
                        }
                    }

                    if let secondTZ = prefs.secondTimeZone.timeZone {
                        DualClockBadgePreview(
                            localZone: LocalTime.timeZone,
                            secondZone: secondTZ,
                            secondCity: prefs.secondTimeZone.title,
                            sampleHour: max(prefs.dayStartsHour, 9),
                            referenceDate: isSnapshot ? Self.snapshotReferenceDate : Date()
                        )
                    }
                }
            }

            // 3. New Events Defaults Card
            SettingsCardSection(
                icon: "calendar.badge.plus",
                title: "New events",
                subtitle: "Defaults filled in whenever you schedule a new event."
            ) {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Default length")
                        .type(.note, .medium)
                        .foregroundStyle(ink.primary)
                    VisualPillBar(
                        selection: prefs.eventLength,
                        options: EventLength.allCases.map { length in
                            VisualPillOption(
                                value: length,
                                title: length == .lastUsed ? "Last picked" : length.title,
                                icon: length == .lastUsed ? "clock.arrow.circlepath" : nil,
                                help: length.title
                            )
                        },
                        label: "New event length",
                        enabled: Preferences.isWired(.eventLength)
                    ) { choice in
                        prefs.eventLength = choice
                    }
                }

                VisualCardDivider()

                VisualActionRow(
                    icon: "clock.badge.plus",
                    title: "Starts at",
                    subtitle: "Default start hour on a day that isn't today.",
                    key: .newEventHour
                ) {
                    ChoiceMenu.hours(prefs.newEventHour, in: 6...20, label: "New events start at") {
                        prefs.newEventHour = $0
                    }
                }

                VisualCardDivider()

                VisualActionRow(
                    icon: "calendar.circle",
                    title: "Goes in",
                    subtitle: model.calendar.calendars.isEmpty
                        ? Self.noCalendarsYet
                        : "An event from an email goes in that account's calendar.",
                    key: .newEventCalendar
                ) {
                    ChoiceMenu(
                        value: shownCalendar,
                        options: calendarOptions,
                        label: "New events go in"
                    ) {
                        prefs.newEventCalendar = $0
                    }
                }
            }

            ResetRow(preferences: prefs, page: .calendar)
        }
    }

    /// The line under "Goes in" until the calendars have loaded, when the menu has only "your main calendar" to offer.
    static let noCalendarsYet = "Your calendars show here once they've loaded."

    /// Deterministic reference date used in snapshots so the dual-clock badge never depends on wall-clock DST drift.
    private static let snapshotReferenceDate: Date = {
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 6
        comps.day = 15
        comps.hour = 9
        comps.timeZone = LocalTime.sampleZone
        return Calendar(identifier: .gregorian).date(from: comps) ?? Date()
    }()

    /// Only calendars an event can be written to.
    private var calendarOptions: [ChoiceMenu<LastOrPicked>.Option] {
        [.init(value: .lastUsed, title: "Your main calendar")]
            + model.calendar.calendars.filter(\.canEdit).map {
                .init(value: .picked($0.id), title: $0.title, dot: ink.calendarMark(Color(hex: $0.colorHex)))
            }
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

        VStack(alignment: .leading, spacing: Space.l) {
            // 1. Default View Mode Card
            SettingsCardSection(
                icon: "square.grid.2x2",
                title: "Default view mode",
                subtitle: "Choose how a project opens when you switch to Tasks."
            ) {
                VisualChoiceCardGrid(
                    selection: prefs.tasksOpenOn,
                    options: [
                        VisualChoiceOption(value: .tree, title: "Tree", subtitle: "Connected nodes", help: TasksOpenOn.tree.title),
                        VisualChoiceOption(value: .table, title: "Table", subtitle: "Rows & columns", help: TasksOpenOn.table.title),
                        VisualChoiceOption(value: .board, title: "Board", subtitle: "Kanban columns", help: TasksOpenOn.board.title),
                        VisualChoiceOption(value: .lastUsed, title: "Last used", subtitle: "Where you left off", help: TasksOpenOn.lastUsed.title),
                    ],
                    columns: 4,
                    previewHeight: 60,
                    enabled: Preferences.isWired(.tasksOpenOn)
                ) { choice in
                    prefs.tasksOpenOn = choice
                } graphic: { choice in
                    TasksViewModeDiagram(mode: choice)
                }
            }

            // 2. Project Tree Flow Card
            SettingsCardSection(
                icon: "arrow.triangle.branch",
                title: "Project tree flow",
                subtitle: "Default orientation for projects you haven't rotated yourself."
            ) {
                VisualChoiceCardGrid(
                    selection: prefs.treeDirection,
                    options: [
                        VisualChoiceOption(value: .horizontal, title: "Left to right", subtitle: "Horizontal branches", help: TreeDirection.horizontal.title),
                        VisualChoiceOption(value: .vertical, title: "Top to bottom", subtitle: "Vertical hierarchy", help: TreeDirection.vertical.title),
                        VisualChoiceOption(value: .lastUsed, title: "Last picked", subtitle: "Match last rotation", help: TreeDirection.lastUsed.title),
                    ],
                    columns: 3,
                    previewHeight: 58,
                    enabled: Preferences.isWired(.treeDirection)
                ) { choice in
                    prefs.treeDirection = choice
                } graphic: { choice in
                    TreeFlowDiagram(direction: choice)
                }
            }

            // 3. Table Sorting Card
            SettingsCardSection(
                icon: "arrow.up.arrow.down",
                title: "Table sorting",
                subtitle: "Default order for tasks when viewing a project as a table."
            ) {
                VisualPillBar(
                    selection: prefs.tableSort,
                    options: ProjectsModel.TableSort.allCases.map { sort in
                        VisualPillOption(value: sort, title: sort.title, icon: sortIcon(sort))
                    },
                    label: "The table is sorted by",
                    enabled: Preferences.isWired(.tableSort)
                ) { choice in
                    prefs.tableSort = choice
                }
            }

            ResetRow(preferences: prefs, page: .tasks)
        }
    }

    private func sortIcon(_ sort: ProjectsModel.TableSort) -> String {
        switch sort {
        case .treeOrder: "list.bullet.indent"
        case .due: "calendar"
        case .priority: "flag"
        case .title: "textformat.abc"
        }
    }
}

// MARK: - Mail Miniature Wireframes & Visual Components

/// Interactive toggle card with a live miniature wireframe preview at the top and a clear status pill underneath.
private struct MailLayoutWireframeCard<Wireframe: View>: View {
    var title: String
    var status: String
    var subtitle: String
    var on: Bool
    var enabled: Bool
    var toggle: () -> Void
    @ViewBuilder var wireframe: Wireframe
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let outerRadius: CGFloat = ink.style.squareShapes ? 0 : max(ink.radius.card * 0.85, 6)
        let innerRadius: CGFloat = ink.style.squareShapes ? 0 : max(ink.radius.control * 0.8, 4)
        let outerShape = RoundedRectangle(cornerRadius: outerRadius, style: .continuous)
        let innerShape = RoundedRectangle(cornerRadius: innerRadius, style: .continuous)
        let hot = hovering && enabled

        Button(action: toggle) {
            VStack(alignment: .leading, spacing: Space.s) {
                ZStack {
                    wireframe
                }
                .frame(maxWidth: .infinity)
                .frame(height: 82)
                .background {
                    innerShape.fill(ink.ground.base.opacity(ink.isDark ? 0.85 : 0.72))
                }
                .clipShape(innerShape)
                .overlay {
                    innerShape.strokeBorder(ink.rule.opacity(0.75), lineWidth: ink.hairline)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .center, spacing: Space.xs) {
                        Text(title)
                            .type(.small, .semibold)
                            .foregroundStyle(ink.primary)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        SettingsBadgePill(status, tone: on ? .accent : .neutral)
                    }
                    Text(subtitle)
                        .type(.tiny)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                let fill: Color = {
                    if ink.style.cards == .ruled {
                        return on ? ink.selection.opacity(0.5) : (hot ? ink.hover : .clear)
                    }
                    if ink.style.outline != nil || ink.style.hardShadow != nil {
                        return on ? ink.selection : (hot ? ink.hover : ink.raised)
                    }
                    return on ? ink.selection.opacity(0.68) : (hot ? ink.hover : ink.wash.opacity(0.5))
                }()
                outerShape.fill(fill)
            }
            .overlay {
                if on {
                    outerShape.strokeBorder(ink.choiceMark, lineWidth: Stroke.focus)
                } else if let outline = ink.style.outline {
                    outerShape.strokeBorder(outline.colour, lineWidth: outline.width)
                } else {
                    outerShape.strokeBorder(
                        hot ? ink.secondary.opacity(0.55) : ink.rule,
                        lineWidth: ink.increaseContrast ? Stroke.outline : ink.hairline
                    )
                }
            }
            .hardShadow(ink, shape: outerShape, on: ink.style.hardShadow != nil && on)
            .scaleEffect(hot && !reduceMotion ? 1.012 : 1)
            .contentShape(outerShape)
        }
        .buttonStyle(.plain)
        .focusRing(radius: outerRadius)
        .disabled(!enabled)
        .opacity(enabled ? 1 : Opacity.disabled)
        .onHover { hovering = $0 }
        .animation(Moves.hover, value: hovering)
        .accessibilityLabel("\(title), \(status)")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// Miniature inbox list wireframe toggling between sender + preview line vs compact single-line rows.
private struct SecondLineWireframe: View {
    var showsSecondLine: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let rows: [(unread: Bool, senderW: CGFloat, previewW: CGFloat, selected: Bool)] = showsSecondLine
            ? [
                (true, 44, 72, true),
                (false, 52, 64, false),
                (true, 38, 68, false),
            ]
            : [
                (true, 48, 0, true),
                (false, 58, 0, false),
                (true, 42, 0, false),
                (false, 52, 0, false),
            ]

        VStack(spacing: showsSecondLine ? 4 : 3) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .center, spacing: 5) {
                    Circle()
                        .fill(row.unread ? ink.accent : ink.rule)
                        .frame(width: 4.5, height: 4.5)
                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 4) {
                            Capsule()
                                .fill(row.selected ? ink.primary : ink.primary.opacity(0.65))
                                .frame(width: row.senderW, height: 3.5)
                            Spacer(minLength: 4)
                            Capsule()
                                .fill(ink.secondary.opacity(0.4))
                                .frame(width: 14, height: 2.5)
                        }
                        if showsSecondLine {
                            Capsule()
                                .fill(ink.secondary.opacity(0.45))
                                .frame(width: row.previewW, height: 2.5)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, showsSecondLine ? 4.5 : 3.5)
                .background {
                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous)
                        .fill(row.selected ? ink.paper : ink.paper.opacity(0.65))
                }
                .overlay {
                    if row.selected {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous)
                            .strokeBorder(ink.choiceMark.opacity(0.55), lineWidth: ink.hairline)
                    }
                }
            }
        }
        .padding(8)
        .accessibilityHidden(true)
    }
}

/// Miniature window wireframe toggling between 3-pane (list + email + today strip) and spacious 2-pane email view.
private struct TodayBesideMailWireframe: View {
    var showsTodayStrip: Bool
    @Environment(\.ink) private var ink

    var body: some View {
        let paneRadius: CGFloat = ink.style.squareShapes ? 0 : 4
        HStack(spacing: 4) {
            // Mail list column
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<4, id: \.self) { idx in
                    VStack(alignment: .leading, spacing: 2) {
                        Capsule()
                            .fill(idx == 0 ? ink.accent : ink.primary.opacity(0.45))
                            .frame(width: idx == 0 ? 24 : 20, height: 3)
                        Capsule()
                            .fill(ink.secondary.opacity(0.3))
                            .frame(width: 28, height: 2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(5)
            .frame(width: 42)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: paneRadius, style: .continuous)
                    .fill(ink.paper.opacity(0.62))
            }

            // Reading pane
            VStack(alignment: .leading, spacing: 4) {
                Capsule()
                    .fill(ink.primary.opacity(0.75))
                    .frame(width: showsTodayStrip ? 42 : 66, height: 4)
                Capsule()
                    .fill(ink.secondary.opacity(0.35))
                    .frame(width: showsTodayStrip ? 28 : 44, height: 2.5)
                Rectangle()
                    .fill(ink.rule)
                    .frame(height: 0.5)
                    .padding(.vertical, 1)
                Capsule()
                    .fill(ink.secondary.opacity(0.45))
                    .frame(maxWidth: .infinity)
                    .frame(height: 2.5)
                Capsule()
                    .fill(ink.secondary.opacity(0.4))
                    .frame(maxWidth: .infinity)
                    .frame(height: 2.5)
                Capsule()
                    .fill(ink.secondary.opacity(0.35))
                    .frame(width: showsTodayStrip ? 36 : 64, height: 2.5)
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: paneRadius, style: .continuous)
                    .fill(ink.paper)
            }
            .overlay {
                RoundedRectangle(cornerRadius: paneRadius, style: .continuous)
                    .strokeBorder(ink.rule.opacity(0.8), lineWidth: ink.hairline)
            }

            // Optional Today strip on the right
            if showsTodayStrip {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule()
                        .fill(ink.accent)
                        .frame(width: 18, height: 3)
                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
                        .fill(ink.accent.opacity(0.24))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(ink.accent).frame(width: 2)
                        }
                        .frame(height: 15)
                    RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
                        .fill(ink.dots[2].opacity(0.24))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(ink.dots[2]).frame(width: 2)
                        }
                        .frame(height: 12)
                    Spacer(minLength: 0)
                }
                .padding(5)
                .frame(width: 38)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background {
                    RoundedRectangle(cornerRadius: paneRadius, style: .continuous)
                        .fill(ink.paper.opacity(0.85))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: paneRadius, style: .continuous)
                        .strokeBorder(ink.choiceMark.opacity(0.45), lineWidth: ink.hairline)
                }
            }
        }
        .padding(8)
        .accessibilityHidden(true)
    }
}

/// Miniature diagram for Receipts & Newsletters fold mode.
private struct ReceiptsFoldDiagram: View {
    var mode: ReceiptsStart
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 3
        VStack(alignment: .leading, spacing: 3.5) {
            // Top regular inbox row
            HStack(spacing: 4) {
                Circle().fill(ink.accent).frame(width: 4, height: 4)
                Capsule().fill(ink.primary.opacity(0.65)).frame(width: 34, height: 3)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 3.5)
            .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper))

            // Receipts drawer representation
            switch mode {
            case .folded:
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(ink.secondary)
                    Capsule().fill(ink.secondary.opacity(0.55)).frame(width: 28, height: 2.5)
                    Spacer(minLength: 0)
                    Capsule().fill(ink.wash).frame(width: 10, height: 6)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.wash))

            case .open:
                VStack(alignment: .leading, spacing: 2.5) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 6, weight: .bold))
                            .foregroundStyle(ink.accentGlyph)
                        Capsule().fill(ink.accent.opacity(0.65)).frame(width: 26, height: 2.5)
                    }
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 44, height: 2.5)
                    Capsule().fill(ink.secondary.opacity(0.35)).frame(width: 36, height: 2.5)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 3.5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper.opacity(0.85)))

            case .lastUsed:
                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(ink.accentGlyph)
                    Capsule().fill(ink.secondary.opacity(0.55)).frame(width: 30, height: 2.5)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.wash))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .accessibilityHidden(true)
    }
}

/// Miniature icon diagram for Default Reply (Everyone vs Only sender) with subtle R keycap hint.
private struct ReplyDefaultDiagram: View {
    var mode: ReplyDefault
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: Space.s) {
            ZStack {
                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 6, style: .continuous)
                    .fill(ink.paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 6, style: .continuous)
                            .strokeBorder(ink.rule.opacity(0.8), lineWidth: ink.hairline)
                    }
                    .frame(width: 36, height: 30)
                Image(systemName: mode == .replyAll ? "arrowshape.turn.up.left.2.fill" : "arrowshape.turn.up.left.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink.accentGlyph)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 3) {
                    Image(systemName: mode == .replyAll ? "person.2.fill" : "person.fill")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(ink.primary)
                    if mode == .replyAll {
                        Circle().fill(ink.dots[0]).frame(width: 4.5, height: 4.5)
                        Circle().fill(ink.dots[1]).frame(width: 4.5, height: 4.5)
                        Circle().fill(ink.dots[2]).frame(width: 4.5, height: 4.5)
                    } else {
                        Circle().fill(ink.dots[0]).frame(width: 4.5, height: 4.5)
                    }
                }
                Capsule()
                    .fill(ink.secondary.opacity(0.4))
                    .frame(width: mode == .replyAll ? 44 : 28, height: 2.5)
            }

            MiniKeycapBadge(text: "R")
        }
        .padding(.horizontal, Space.s)
        .accessibilityHidden(true)
    }
}

/// Miniature flow diagram for After Archiving choices.
private struct AfterArchiveFlowDiagram: View {
    var mode: AfterArchive
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 3
        switch mode {
        case .nextEmail:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.wash)
                    .overlay(
                        Image(systemName: "archivebox")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(ink.secondary)
                    )
                    .frame(width: 24, height: 26)
                Image(systemName: "arrow.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ink.accentGlyph)
                VStack(alignment: .leading, spacing: 2.5) {
                    Capsule().fill(ink.accent).frame(width: 18, height: 3)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 24, height: 2)
                    Capsule().fill(ink.secondary.opacity(0.35)).frame(width: 20, height: 2)
                }
                .padding(5)
                .frame(width: 36, height: 28, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.choiceMark.opacity(0.5), lineWidth: ink.hairline))
            }
            .accessibilityHidden(true)

        case .backToList:
            HStack(spacing: 5) {
                VStack(spacing: 2.5) {
                    Capsule().fill(ink.primary.opacity(0.55)).frame(width: 24, height: 2.5)
                    Capsule().fill(ink.secondary.opacity(0.4)).frame(width: 24, height: 2.5)
                    Capsule().fill(ink.secondary.opacity(0.4)).frame(width: 24, height: 2.5)
                }
                .padding(5)
                .frame(width: 34, height: 28)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.choiceMark.opacity(0.5), lineWidth: ink.hairline))
                Image(systemName: "arrow.left")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(ink.accentGlyph)
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.wash)
                    .overlay(
                        Image(systemName: "archivebox")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(ink.secondary)
                    )
                    .frame(width: 24, height: 26)
            }
            .accessibilityHidden(true)

        case .automatic:
            HStack(spacing: 5) {
                // Wide window mini icon
                HStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 1.5).fill(ink.wash).frame(width: 10, height: 22)
                    RoundedRectangle(cornerRadius: 1.5).fill(ink.paper).overlay(
                        RoundedRectangle(cornerRadius: 1.5).strokeBorder(ink.choiceMark.opacity(0.5), lineWidth: ink.hairline)
                    ).frame(width: 18, height: 22)
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper.opacity(0.55)))

                // Narrow window mini icon
                VStack(spacing: 2) {
                    Capsule().fill(ink.primary.opacity(0.55)).frame(width: 12, height: 2)
                    Capsule().fill(ink.secondary.opacity(0.4)).frame(width: 12, height: 2)
                    Capsule().fill(ink.secondary.opacity(0.4)).frame(width: 12, height: 2)
                }
                .padding(4)
                .frame(width: 20, height: 28)
                .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.paper))
                .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.rule, lineWidth: ink.hairline))
            }
            .accessibilityHidden(true)
        }
    }
}

/// Friendly compact card for one Snooze preset slot (Tomorrow morning / This weekend / Later today).
private struct SnoozeSlotCard<Picker: View>: View {
    var icon: String
    var tint: Color
    var title: String
    var detail: String
    var enabled: Bool
    @ViewBuilder var picker: Picker
    @Environment(\.ink) private var ink

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.xs + 2) {
                Image(systemName: icon)
                    .icon(IconSize.control, .semibold)
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background {
                        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : ink.radius.compact, style: .continuous)
                            .fill(ink.style.controls == .lined ? .clear : tint.opacity(ink.isDark ? 0.18 : 0.12))
                    }
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .type(.small, .semibold)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                Text(detail)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }

            picker
                .disabled(!enabled)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if ink.style.cards != .ruled {
                shape.fill(ink.style.outline != nil ? ink.raised : ink.paper.opacity(ink.isDark ? 0.55 : 0.78))
            }
        }
        .overlay {
            if let outline = ink.style.outline {
                shape.strokeBorder(outline.colour, lineWidth: min(outline.width, 1.5))
            } else {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.cards == .ruled ? Stroke.outline : ink.hairline)
            }
        }
        .opacity(enabled ? 1 : Opacity.disabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Tactile miniature keycap badge wrapping Woozy Mail's `KeyCap` typography.
private struct MiniKeycapBadge: View {
    var text: String
    @Environment(\.ink) private var ink

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous)
        KeyCap(text: text)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background {
                if ink.style.controls != .lined {
                    shape.fill(ink.paper)
                }
            }
            .overlay {
                shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast ? Stroke.outline : 0.75)
            }
    }
}

// MARK: - Calendar Live Preview & Diagrams

/// Live miniature calendar preview reacting immediately to `calendarOpensOn`, `weekStart`, `showsWeekends`, and `dayStartsHour`.
private struct LiveMiniCalendarPreview: View {
    var opensOn: CalendarOpensOn
    var weekStart: WeekStart
    var showsWeekends: Bool
    var dayStartsHour: Int
    @Environment(\.ink) private var ink

    private static let allDayLabels = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private var orderedSevenDays: [(label: String, isWeekend: Bool, isToday: Bool)] {
        let startIndex: Int = switch weekStart {
        case .sunday: 0
        case .monday: 1
        case .saturday: 6
        }
        return (0..<7).map { offset in
            let idx = (startIndex + offset) % 7
            return (Self.allDayLabels[idx], idx == 0 || idx == 6, idx == 2)
        }
    }

    private var weekColumns: [(label: String, isWeekend: Bool, isToday: Bool)] {
        if showsWeekends {
            return orderedSevenDays
        }
        // Off: week is Monday to Friday whatever day it starts on.
        return [1, 2, 3, 4, 5].map { idx in
            (Self.allDayLabels[idx], false, idx == 2)
        }
    }

    private var modeBadgeText: String {
        switch opensOn {
        case .day: "Day view"
        case .week: showsWeekends ? "Week · 7 days" : "Week · Mon–Fri"
        case .month: "Month · starts \(weekStart.title)"
        case .lastUsed: showsWeekends ? "Last used · 7-day week" : "Last used · 5-day week"
        }
    }

    var body: some View {
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.control
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                HStack(spacing: 5) {
                    Dot(color: ink.accent, size: 6)
                    Text("Live preview")
                        .type(.tiny, .semibold)
                        .foregroundStyle(ink.primary)
                }
                Spacer(minLength: 0)
                SettingsBadgePill(modeBadgeText, tone: .accent)
            }

            Group {
                switch opensOn {
                case .day:
                    dayPreview
                case .month:
                    monthPreview
                case .week, .lastUsed:
                    weekPreview
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Space.s)
            .background {
                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : max(ink.radius.compact, 4), style: .continuous)
                    .fill(ink.paper)
            }
            .overlay {
                RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : max(ink.radius.compact, 4), style: .continuous)
                    .strokeBorder(ink.rule.opacity(0.85), lineWidth: ink.hairline)
            }
        }
        .padding(Space.s + 2)
        .background {
            shape.fill(ink.ground.base.opacity(ink.isDark ? 0.7 : 0.6))
        }
        .overlay {
            shape.strokeBorder(ink.rule.opacity(0.8), lineWidth: ink.hairline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live calendar preview: \(modeBadgeText)")
    }

    private var weekPreview: some View {
        let columns = weekColumns
        let startLabel = shortHour(dayStartsHour)
        let midLabel = shortHour(min(dayStartsHour + 2, 23))
        let lateLabel = shortHour(min(dayStartsHour + 4, 23))

        return HStack(alignment: .top, spacing: 5) {
            // Hour gutter
            VStack(alignment: .trailing, spacing: 11) {
                Text("").font(.system(size: 7))
                Text(startLabel).font(.system(size: 8, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
                Text(midLabel).font(.system(size: 8, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
                Text(lateLabel).font(.system(size: 8, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
            }
            .frame(width: 28, alignment: .trailing)

            // Day columns
            HStack(alignment: .top, spacing: 3) {
                ForEach(Array(columns.enumerated()), id: \.offset) { idx, col in
                    VStack(spacing: 4) {
                        Text(col.label)
                            .font(.system(size: 8.5, weight: col.isToday ? .bold : .medium))
                            .foregroundStyle(col.isToday ? ink.onAccent : (col.isWeekend ? ink.secondary.opacity(0.75) : ink.secondary))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background {
                                if col.isToday {
                                    Capsule().fill(ink.accent)
                                }
                            }

                        ZStack(alignment: .top) {
                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 3, style: .continuous)
                                .fill(col.isWeekend ? ink.wash.opacity(0.9) : ink.wash.opacity(0.32))
                                .frame(height: 54)

                            if idx == 0 {
                                miniEventBlock(color: ink.dots[0], top: 4, height: 18)
                            } else if col.isToday {
                                VStack(spacing: 5) {
                                    miniEventBlock(color: ink.accent, top: 8, height: 22)
                                    miniEventBlock(color: ink.dots[2], top: 0, height: 14)
                                }
                            } else if idx == columns.count - 1 && !col.isWeekend {
                                miniEventBlock(color: ink.dots[1], top: 18, height: 18)
                            } else if idx == 3 {
                                miniEventBlock(color: ink.dots[3], top: 12, height: 16)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private var dayPreview: some View {
        let h0 = shortHour(dayStartsHour)
        let h1 = shortHour(min(dayStartsHour + 2, 23))
        let h2 = shortHour(min(dayStartsHour + 4, 23))

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: 14) {
                Text(h0).font(.system(size: 8.5, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
                Text(h1).font(.system(size: 8.5, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
                Text(h2).font(.system(size: 8.5, weight: .medium)).monospacedDigit().foregroundStyle(ink.secondary)
            }
            .frame(width: 30, alignment: .trailing)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(ink.accent).frame(width: 3, height: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Capsule().fill(ink.primary.opacity(0.75)).frame(width: 86, height: 3.5)
                        Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 48, height: 2.5)
                    }
                    Spacer(minLength: 0)
                }
                .padding(5)
                .background(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous).fill(ink.accent.opacity(ink.isDark ? 0.22 : 0.12)))

                // Current time hairline
                HStack(spacing: 3) {
                    Circle().fill(ink.accent).frame(width: 5, height: 5)
                    Rectangle().fill(ink.accent).frame(height: 1)
                }

                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(ink.dots[2]).frame(width: 3, height: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Capsule().fill(ink.primary.opacity(0.65)).frame(width: 68, height: 3.5)
                        Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 38, height: 2.5)
                    }
                    Spacer(minLength: 0)
                }
                .padding(5)
                .background(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 4, style: .continuous).fill(ink.dots[2].opacity(ink.isDark ? 0.22 : 0.12)))
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var monthPreview: some View {
        let headers = orderedSevenDays
        return VStack(spacing: 4) {
            HStack(spacing: 3) {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, day in
                    Text(day.label)
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(day.isWeekend ? ink.secondary.opacity(0.7) : ink.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { col in
                        let dayNum = row * 7 + col + 1
                        let isToday = row == 1 && headers[col].isToday
                        let isWeekend = headers[col].isWeekend
                        VStack(spacing: 2) {
                            Text("\(dayNum)")
                                .font(.system(size: 7.5, weight: isToday ? .bold : .regular))
                                .foregroundStyle(isToday ? ink.onAccent : (isWeekend ? ink.secondary : ink.primary))
                                .frame(width: 14, height: 12)
                                .background {
                                    if isToday {
                                        Capsule().fill(ink.accent)
                                    }
                                }
                            if dayNum == 3 || dayNum == 9 || dayNum == 17 {
                                Capsule()
                                    .fill(dayNum == 9 ? ink.accent : ink.dots[dayNum % ink.dots.count])
                                    .frame(width: 14, height: 2.5)
                            } else {
                                Color.clear.frame(height: 2.5)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 2)
                        .background {
                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
                                .fill(isWeekend ? ink.wash.opacity(0.85) : ink.wash.opacity(0.25))
                        }
                    }
                }
            }
        }
    }

    private func miniEventBlock(color: Color, top: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2.5, style: .continuous)
            .fill(color.opacity(ink.isDark ? 0.3 : 0.2))
            .overlay(alignment: .leading) {
                Rectangle().fill(color).frame(width: 2)
            }
            .frame(height: height)
            .padding(.horizontal, 2)
            .padding(.top, top)
    }

    private func shortHour(_ hour: Int) -> String {
        if let formatted = readableTime(String(format: "%02d:00", hour)) {
            return formatted.replacingOccurrences(of: " ", with: "")
        }
        return "\(hour):00"
    }
}

/// Miniature diagram for Calendar Opens On tiles (Day / Week / Month / Last used).
private struct CalendarViewDiagram: View {
    var mode: CalendarOpensOn
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 2.5
        switch mode {
        case .day:
            VStack(alignment: .leading, spacing: 3) {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.accent.opacity(0.25))
                    .overlay(alignment: .leading) { Rectangle().fill(ink.accent).frame(width: 2.5) }
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.dots[1].opacity(0.25))
                    .overlay(alignment: .leading) { Rectangle().fill(ink.dots[1]).frame(width: 2.5) }
                    .frame(height: 10)
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.wash)
                    .frame(height: 6)
            }
            .padding(.horizontal, 12)
            .accessibilityHidden(true)

        case .week:
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { col in
                    VStack(spacing: 2.5) {
                        Capsule().fill(col == 1 ? ink.accent : ink.secondary.opacity(0.4)).frame(height: 2.5)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(col == 1 ? ink.accent.opacity(0.28) : (col == 3 ? ink.dots[2].opacity(0.28) : ink.paper))
                            .frame(height: col == 1 ? 14 : 9)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(col == 2 ? ink.dots[0].opacity(0.28) : ink.wash.opacity(0.8))
                            .frame(height: 9)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            .accessibilityHidden(true)

        case .month:
            VStack(spacing: 2.5) {
                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 2.5) {
                        ForEach(0..<5, id: \.self) { col in
                            RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 1.5, style: .continuous)
                                .fill(row == 1 && col == 2 ? ink.accent : ink.paper)
                                .frame(height: 7.5)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .accessibilityHidden(true)

        case .lastUsed:
            VStack(spacing: 3) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ink.accentGlyph)
                Capsule()
                    .fill(ink.secondary.opacity(0.4))
                    .frame(width: 26, height: 2.5)
            }
            .accessibilityHidden(true)
        }
    }
}

/// Dual-clock visual preview badge shown when a second time zone is enabled.
private struct DualClockBadgePreview: View {
    var localZone: TimeZone
    var secondZone: TimeZone
    var secondCity: String
    var sampleHour: Int
    var referenceDate: Date
    @Environment(\.ink) private var ink

    var body: some View {
        let localCode = SecondTimeZone.shortLabel(for: localZone, at: referenceDate)
        let localTimeText = readableTime(String(format: "%02d:00", sampleHour)) ?? "\(sampleHour):00"
        let otherCode = SecondTimeZone.shortLabel(for: secondZone, at: referenceDate)
        let otherTimeText = SecondTimeZone.hourLabel(
            forLocalHour: sampleHour,
            on: referenceDate,
            localZone: localZone,
            secondZone: secondZone
        )
        let radius: CGFloat = ink.style.squareShapes ? 0 : ink.radius.compact
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        HStack(spacing: Space.m) {
            clockChip(code: localCode, time: localTimeText, subtitle: "Local", accented: false)
            Image(systemName: "arrow.left.arrow.right")
                .icon(IconSize.inline - 1, .semibold)
                .foregroundStyle(ink.secondary)
                .accessibilityHidden(true)
            clockChip(code: otherCode, time: otherTimeText, subtitle: secondCity, accented: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background {
            if ink.style.controls != .lined {
                shape.fill(ink.paper.opacity(ink.isDark ? 0.6 : 0.85))
            }
        }
        .overlay {
            shape.strokeBorder(ink.rule, lineWidth: ink.increaseContrast || ink.style.controls == .lined ? Stroke.outline : ink.hairline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time zone comparison: \(localTimeText) \(localCode) equals \(otherTimeText) \(otherCode) in \(secondCity)")
    }

    private func clockChip(code: String, time: String, subtitle: String, accented: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: accented ? "globe" : "clock")
                .icon(IconSize.inline, .semibold)
                .foregroundStyle(accented ? ink.accentGlyph : ink.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(time)
                        .type(.small, .semibold)
                        .monospacedDigit()
                        .foregroundStyle(ink.primary)
                    Text(code)
                        .type(.tiny, .semibold)
                        .foregroundStyle(accented ? ink.accentText : ink.secondary)
                }
                Text(subtitle)
                    .type(.tiny)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Tasks Miniature Diagrams

/// Miniature diagrams for Tasks default view mode: Tree (connected nodes), Table (rows & columns), Board (3 Kanban columns), Last used.
private struct TasksViewModeDiagram: View {
    var mode: TasksOpenOn
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 2.5
        switch mode {
        case .tree:
            ZStack {
                Canvas { context, size in
                    let leftX = size.width * 0.28
                    let rightX = size.width * 0.64
                    let midY = size.height * 0.5
                    let topY = size.height * 0.26
                    let botY = size.height * 0.74

                    var path = Path()
                    path.move(to: CGPoint(x: leftX, y: midY))
                    path.addLine(to: CGPoint(x: (leftX + rightX) * 0.5, y: midY))
                    path.move(to: CGPoint(x: (leftX + rightX) * 0.5, y: topY))
                    path.addLine(to: CGPoint(x: (leftX + rightX) * 0.5, y: botY))
                    path.move(to: CGPoint(x: (leftX + rightX) * 0.5, y: topY))
                    path.addLine(to: CGPoint(x: rightX, y: topY))
                    path.move(to: CGPoint(x: (leftX + rightX) * 0.5, y: midY))
                    path.addLine(to: CGPoint(x: rightX, y: midY))
                    path.move(to: CGPoint(x: (leftX + rightX) * 0.5, y: botY))
                    path.addLine(to: CGPoint(x: rightX, y: botY))
                    context.stroke(path, with: .color(ink.secondary.opacity(0.55)), lineWidth: 1.2)
                }

                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(ink.accent)
                        .frame(width: 18, height: 10)
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(ink.paper)
                            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.dots[0], lineWidth: 1))
                            .frame(width: 24, height: 8)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(ink.paper)
                            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.accent, lineWidth: 1))
                            .frame(width: 24, height: 8)
                        RoundedRectangle(cornerRadius: r, style: .continuous)
                            .fill(ink.paper)
                            .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.green, lineWidth: 1))
                            .frame(width: 24, height: 8)
                    }
                }
            }
            .padding(6)
            .accessibilityHidden(true)

        case .table:
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Capsule().fill(ink.secondary.opacity(0.6)).frame(width: 26, height: 2.5)
                    Spacer(minLength: 2)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 12, height: 2.5)
                    Capsule().fill(ink.secondary.opacity(0.45)).frame(width: 10, height: 2.5)
                }
                .padding(.horizontal, 4)
                Rectangle().fill(ink.rule).frame(height: 0.75)

                ForEach(0..<3, id: \.self) { row in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(row == 0 ? ink.green : (row == 1 ? ink.accent : ink.amber))
                            .frame(width: 4, height: 4)
                        Capsule().fill(ink.primary.opacity(0.6)).frame(width: row == 1 ? 26 : 20, height: 2.5)
                        Spacer(minLength: 2)
                        Capsule().fill(ink.wash).frame(width: 12, height: 4)
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: ink.style.squareShapes ? 0 : 2, style: .continuous).fill(ink.paper))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .accessibilityHidden(true)

        case .board:
            HStack(alignment: .top, spacing: 4) {
                kanbanColumn(dot: ink.secondary, cards: 2)
                kanbanColumn(dot: ink.accent, cards: 2)
                kanbanColumn(dot: ink.green, cards: 1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .accessibilityHidden(true)

        case .lastUsed:
            VStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink.accentGlyph)
                Capsule()
                    .fill(ink.secondary.opacity(0.4))
                    .frame(width: 28, height: 2.5)
            }
            .accessibilityHidden(true)
        }
    }

    private func kanbanColumn(dot: Color, cards: Int) -> some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 2.5
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2.5) {
                Circle().fill(dot).frame(width: 3.5, height: 3.5)
                Capsule().fill(ink.secondary.opacity(0.5)).frame(height: 2)
            }
            ForEach(0..<cards, id: \.self) { _ in
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.paper)
                    .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.rule.opacity(0.75), lineWidth: ink.hairline))
                    .frame(height: 11)
            }
            Spacer(minLength: 0)
        }
        .padding(3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: r, style: .continuous).fill(ink.wash.opacity(0.7)))
    }
}

/// Miniature flow diagrams for Project Tree Direction: Left to right, Top to bottom, and Last picked.
private struct TreeFlowDiagram: View {
    var direction: TreeDirection
    @Environment(\.ink) private var ink

    var body: some View {
        let r: CGFloat = ink.style.squareShapes ? 0 : 2.5
        switch direction {
        case .horizontal:
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.accent)
                    .frame(width: 20, height: 12)
                Image(systemName: "arrow.right")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(ink.secondary)
                VStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(ink.paper)
                        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.choiceMark.opacity(0.7), lineWidth: 1))
                        .frame(width: 26, height: 10)
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(ink.paper)
                        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.dots[2], lineWidth: 1))
                        .frame(width: 26, height: 10)
                }
            }
            .accessibilityHidden(true)

        case .vertical:
            VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(ink.accent)
                    .frame(width: 26, height: 10)
                Image(systemName: "arrow.down")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(ink.secondary)
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(ink.paper)
                        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.choiceMark.opacity(0.7), lineWidth: 1))
                        .frame(width: 24, height: 10)
                    RoundedRectangle(cornerRadius: r, style: .continuous)
                        .fill(ink.paper)
                        .overlay(RoundedRectangle(cornerRadius: r, style: .continuous).strokeBorder(ink.dots[2], lineWidth: 1))
                        .frame(width: 24, height: 10)
                }
            }
            .accessibilityHidden(true)

        case .lastUsed:
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ink.secondary)
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(ink.accentGlyph)
                    Image(systemName: "arrow.up.and.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(ink.secondary)
                }
                Capsule()
                    .fill(ink.secondary.opacity(0.4))
                    .frame(width: 30, height: 2.5)
            }
            .accessibilityHidden(true)
        }
    }
}
