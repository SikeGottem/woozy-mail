// The preference store: every choice Settings offers beyond the theme, accent, Home and the profile (the Look included), one typed property each, kept in the app's defaults under "prefs." keys (in memory for the demo, stills and tests), with one table of keys and defaults and the list of choices not wired yet.
import Foundation
import Observation
import WoozyMailCore

// MARK: - How the rest of the app reaches the store
//
// The plumbing rule, for everyone who wires a behaviour to a preference:
//
// 1. There is one store, `AppModel.preferences`, made in AppModel's init from the same defaults the model is given (nil in the
//    demo, stills and tests, so nothing is kept). AppModel hands that same instance to the models inside the app target at once:
//    `calendar.preferences`, `projects.preferences` and `compose.preferences` are already set. A model reads the property at the
//    moment it acts (the length of a new event when the form opens, the sort when the table is drawn) and never copies a value
//    at init, so a change in Settings applies from the next action on, with no relaunch and no message to send.
// 2. Code outside the WoozyMail target cannot see this type (the mail service, the providers): AppModel pushes the value to it,
//    from `preferences.onChange { key in … }`, once at launch and on each change. Views read the properties directly; the store
//    is @Observable, so they redraw.
// 3. Wiring a behaviour never changes this file's shape: read the property, then take its key out of `Preferences.notWiredYet`,
//    which is what un-greys its row in Settings. A new preference is one case in `Key` (its page, its default) and one typed
//    property; the defaults table is `Key.fallback`, and the tests walk it.
// 4. Every default is exactly what the app did before Settings had the choice, so with nothing changed nothing changes.

/// The pages of Settings, in the order their tabs run.
enum SettingsPage: String, CaseIterable, Hashable, Sendable {
    case general, accounts, mail, calendar, tasks, writing, appearance, shortcuts

    var title: String {
        switch self {
        case .general: "General"
        case .accounts: "Accounts"
        case .mail: "Mail"
        case .calendar: "Calendar"
        case .tasks: "Tasks"
        case .writing: "Writing"
        case .appearance: "Appearance"
        case .shortcuts: "Shortcuts"
        }
    }
}

/// A value a preference holds, written to the defaults as a short string so every key reads the same way.
protocol PreferenceValue: Equatable {
    init?(preference: String)
    var preference: String { get }
}

extension Bool: PreferenceValue {
    init?(preference: String) {
        switch preference {
        case "true": self = true
        case "false": self = false
        default: return nil
        }
    }
    var preference: String { self ? "true" : "false" }
}

extension Int: PreferenceValue {
    init?(preference: String) { self.init(preference) }
    var preference: String { String(self) }
}

/// A choice of a few, with the words Settings shows for each.
protocol PreferenceChoice: PreferenceValue, CaseIterable, Hashable, RawRepresentable where RawValue == String, AllCases == [Self] {
    var title: String { get }
}

extension PreferenceChoice {
    init?(preference: String) { self.init(rawValue: preference) }
    var preference: String { rawValue }
}

/// "Whichever was used last" or one thing picked by its id (an account, a calendar).
enum LastOrPicked: PreferenceValue, Hashable, Sendable {
    case lastUsed
    case picked(String)

    init?(preference: String) {
        if preference == "lastUsed" { self = .lastUsed } else if preference.isEmpty { return nil } else { self = .picked(preference) }
    }

    var preference: String {
        switch self {
        case .lastUsed: "lastUsed"
        case .picked(let id): id
        }
    }

    /// The id picked, nil for "last used".
    var id: String? { if case .picked(let id) = self { id } else { nil } }
}

// MARK: - The choices

/// Where the app opens. `home` is where it always opened: Home when Home is shown, else Mail.
enum OpensOn: String, PreferenceChoice, Sendable {
    case home, mail, calendar, tasks, lastUsed
    var title: String {
        switch self {
        case .home: "Home"
        case .mail: "Mail"
        case .calendar: "Calendar"
        case .tasks: "Tasks"
        case .lastUsed: "Where you left off"
        }
    }
}

/// What the Dock icon's badge counts.
enum DockBadge: String, PreferenceChoice, Sendable {
    case needsYou, allUnread, off
    var title: String {
        switch self {
        case .needsYou: "Unread mail that needs you"
        case .allUnread: "All unread mail"
        case .off: "No badge"
        }
    }
}

/// How times are written. Read by the time words in Labels.swift through `ClockWords.style`.
enum ClockStyle: String, PreferenceChoice, Sendable {
    case twelveHour, twentyFourHour
    var title: String { self == .twelveHour ? "12-hour, 2:30 pm" : "24-hour, 14:30" }
}

/// Where an archive from the open email lands.
enum AfterArchive: String, PreferenceChoice, Sendable {
    case nextEmail, backToList, automatic
    var title: String {
        switch self {
        case .nextEmail: "The next email"
        case .backToList: "Back to the list"
        case .automatic: "Next when wide, the list when narrow"
        }
    }
}

enum ReplyDefault: String, PreferenceChoice, Sendable {
    case replyAll, reply
    var title: String { self == .replyAll ? "Everyone on the email" : "Only the sender" }
}

enum RemoteImages: String, PreferenceChoice, Sendable {
    case load, block
    var title: String { self == .load ? "Load them" : "Don't load them" }
}

/// The list's filter when the app opens.
enum OpeningFilter: String, PreferenceChoice, Sendable {
    case lastUsed, all, unread, important
    var title: String {
        switch self {
        case .lastUsed: "Where you left off"
        case .all: "All"
        case .unread: "Unread"
        case .important: "Important"
        }
    }
}

/// Receipts and newsletters' fold when the app opens.
enum ReceiptsStart: String, PreferenceChoice, Sendable {
    case lastUsed, folded, open
    var title: String {
        switch self {
        case .lastUsed: "As you left them"
        case .folded: "Folded away"
        case .open: "Open"
        }
    }
}

/// Who writes replies ahead and on request (subscription providers always use fast writing-tier models, never heavy reasoning tiers).
enum DraftWriter: String, PreferenceChoice, Sendable {
    case claudeWhenAvailable
    case codexWhenAvailable
    case geminiWhenAvailable
    case onDeviceOnly

    var title: String {
        switch self {
        case .claudeWhenAvailable: "Claude (Sonnet)"
        case .codexWhenAvailable: "ChatGPT (GPT mini)"
        case .geminiWhenAvailable: "Gemini (Flash)"
        case .onDeviceOnly: "On-device Mac only"
        }
    }
}

enum WeekStart: String, PreferenceChoice, Sendable {
    case monday, sunday, saturday
    var title: String {
        switch self {
        case .monday: "Monday"
        case .sunday: "Sunday"
        case .saturday: "Saturday"
        }
    }
    /// `Calendar.firstWeekday`: 1 is Sunday.
    var firstWeekday: Int {
        switch self {
        case .sunday: 1
        case .monday: 2
        case .saturday: 7
        }
    }
}

enum CalendarOpensOn: String, PreferenceChoice, Sendable {
    case lastUsed, day, week, month
    var title: String {
        switch self {
        case .lastUsed: "Where you left off"
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        }
    }
}

/// A new event's length: the last one picked, or a set number of minutes.
enum EventLength: String, PreferenceChoice, Sendable {
    case lastUsed, thirty = "30", sixty = "60", ninety = "90", twoHours = "120"
    var title: String {
        switch self {
        case .lastUsed: "The last length you picked"
        case .thirty: "30 min"
        case .sixty: "1 h"
        case .ninety: "1 h 30 min"
        case .twoHours: "2 h"
        }
    }
    /// Nil for the last length picked.
    var minutes: Int? { Int(rawValue) }
}

enum TasksOpenOn: String, PreferenceChoice, Sendable {
    case tree, table, board, lastUsed
    var title: String {
        switch self {
        case .tree: "Tree"
        case .table: "Table"
        case .board: "Board"
        case .lastUsed: "Where you left off"
        }
    }
}

/// Which way a project's tree runs for projects never set one way: the last way picked, or one way.
enum TreeDirection: String, PreferenceChoice, Sendable {
    case lastUsed, horizontal, vertical
    var title: String {
        switch self {
        case .lastUsed: "The last way you picked"
        case .horizontal: "Left to right"
        case .vertical: "Top to bottom"
        }
    }
    /// Nil for the last way picked.
    var axis: FlowAxis? { FlowAxis(rawValue: rawValue) }
}

extension ProjectsModel.TableSort: PreferenceChoice {
    var title: String { label }
}

// MARK: - The Look choices (Appearance)
//
// How the app looks beyond its theme and accent, laid over the theme's ink by `MailInk.wearing` (Theme.swift). Each default
// leaves every theme exactly as it is drawn.

/// Light or dark: the Mac's, or one of them whatever the Mac says. A theme that is always dark wins.
enum LookAppearance: String, PreferenceChoice, Sendable {
    case system, light, dark
    var title: String {
        switch self {
        case .system: "Match the Mac"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}

/// The face every word is drawn in: the theme's own, or one of the system's designs.
enum LookFont: String, PreferenceChoice, Sendable {
    case theme, system, rounded, serif, mono
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .system: "System"
        case .rounded: "Rounded"
        case .serif: "Serif"
        case .mono: "Mono"
        }
    }
}

/// Every text size, multiplied. Kept modest: rows and controls keep their heights.
enum LookTextSize: String, PreferenceChoice, Sendable {
    case small, standard, large, larger
    var title: String {
        switch self {
        case .small: "Small"
        case .standard: "Default"
        case .large: "Large"
        case .larger: "Larger"
        }
    }
    var scale: Double {
        switch self {
        case .small: 0.92
        case .standard: 1
        case .large: 1.08
        case .larger: 1.15
        }
    }
}

/// The corners of boxes, cards and controls: the theme's own, or one scale for every theme.
enum LookCorners: String, PreferenceChoice, Sendable {
    case theme, square, soft, round
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .square: "Square"
        case .soft: "Soft"
        case .round: "Round"
        }
    }
}

/// How sheets and cards feel: the theme's own, solid opaque paper, frosted glass over an ambient wash, or crisp ruled hairlines.
enum LookSurface: String, PreferenceChoice, Sendable {
    case theme, solid, glass, ruled
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .solid: "Solid paper"
        case .glass: "Frosted glass"
        case .ruled: "Crisp ruled"
        }
    }
}

/// How the active row in lists is marked: the theme's own, a soft raised fill, a leading accent bar, or a bold inverted block.
enum LookSelection: String, PreferenceChoice, Sendable {
    case theme, wash, bar, inverted
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .wash: "Soft fill"
        case .bar: "Accent bar"
        case .inverted: "Inverted block"
        }
    }
}

/// Shadow depth across sheets, cards and floating menus: the theme's own, flat, gentle soft shadows, or deep elevated shadows.
enum LookDepth: String, PreferenceChoice, Sendable {
    case theme, flat, soft, elevated
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .flat: "Flat"
        case .soft: "Soft shadows"
        case .elevated: "Deep shadows"
        }
    }
}

/// Hairline dividers between rows in the mail list: the theme's own, always shown, or hidden.
enum LookDividers: String, PreferenceChoice, Sendable {
    case theme, shown, hidden
    var title: String {
        switch self {
        case .theme: "The theme's own"
        case .shown: "Hairlines between rows"
        case .hidden: "No dividers"
        }
    }
}

/// The Look choices as one value, for the environment the ink is made in.
struct LookChoices: Equatable, Sendable {
    var appearance: LookAppearance = .system
    var font: LookFont = .theme
    var textSize: LookTextSize = .standard
    var corners: LookCorners = .theme
    var surface: LookSurface = .theme
    var selection: LookSelection = .theme
    var depth: LookDepth = .theme
    var dividers: LookDividers = .theme
    var increaseContrast = false

    /// Every default: each theme as it is drawn.
    static let standard = LookChoices()
}

// MARK: - The store

@MainActor
@Observable
final class Preferences {
    /// Every preference: its key in the defaults, its Settings page and its default. The one table tests walk.
    enum Key: String, CaseIterable, Sendable {
        // General
        case opensOn = "prefs.opensOn"
        case dockBadge = "prefs.dockBadge"
        case clock = "prefs.clock"
        case checksForUpdates = "prefs.checksForUpdates"
        case showsCalendar = "prefs.showsCalendar"
        case showsTasks = "prefs.showsTasks"
        case railProjects = "prefs.railProjects"
        case notifications = "prefs.notifications"
        case quietHours = "prefs.quietHours"
        case quietFrom = "prefs.quietFrom"
        case quietTo = "prefs.quietTo"
        case eventAlerts = "prefs.eventAlerts"
        case eventAlertMinutes = "prefs.eventAlertMinutes"
        case allDayMorning = "prefs.allDayMorning"
        case allDayHour = "prefs.allDayHour"
        case taskReminders = "prefs.taskReminders"
        // Mail
        case undoSendSeconds = "prefs.undoSendSeconds"
        case undoSeconds = "prefs.undoSeconds"
        case afterArchive = "prefs.afterArchive"
        case marksReadOnOpen = "prefs.marksReadOnOpen"
        case replyDefault = "prefs.replyDefault"
        case remoteImages = "prefs.remoteImages"
        case blockTrackers = "prefs.blockTrackers"
        case plainTextFirst = "prefs.plainTextFirst"
        case refreshSeconds = "prefs.refreshSeconds"
        case openingFilter = "prefs.openingFilter"
        case receiptsStartOpen = "prefs.receiptsStartOpen"
        case snoozeMorningHour = "prefs.snoozeMorningHour"
        case snoozeWeekendHour = "prefs.snoozeWeekendHour"
        case snoozeLaterHours = "prefs.snoozeLaterHours"
        case todayBesideMail = "prefs.todayBesideMail"
        case secondLine = "prefs.secondLine"
        // Accounts
        case newMailFrom = "prefs.newMailFrom"
        // Writing
        case draftsAhead = "prefs.draftsAhead"
        case draftWriter = "prefs.draftWriter"
        // Calendar
        case weekStart = "prefs.weekStart"
        case calendarOpensOn = "prefs.calendarOpensOn"
        case eventLength = "prefs.eventLength"
        case newEventHour = "prefs.newEventHour"
        case dayStartsHour = "prefs.dayStartsHour"
        case showsWeekends = "prefs.showsWeekends"
        case newEventCalendar = "prefs.newEventCalendar"
        case secondTimeZone = "prefs.secondTimeZone"
        // Tasks
        case tasksOpenOn = "prefs.tasksOpenOn"
        case treeDirection = "prefs.treeDirection"
        case tableSort = "prefs.tableSort"
        // Appearance: the Look
        case appearance = "prefs.look.appearance"
        case font = "prefs.look.font"
        case textSize = "prefs.look.textSize"
        case corners = "prefs.look.corners"
        case surface = "prefs.look.surface"
        case selection = "prefs.look.selection"
        case depth = "prefs.look.depth"
        case dividers = "prefs.look.dividers"
        case increaseContrast = "prefs.look.increaseContrast"

        var page: SettingsPage {
            switch self {
            case .opensOn, .dockBadge, .clock, .checksForUpdates, .showsCalendar, .showsTasks, .railProjects,
                 .notifications, .quietHours, .quietFrom, .quietTo, .eventAlerts, .eventAlertMinutes, .allDayMorning, .allDayHour,
                 .taskReminders: .general
            case .undoSendSeconds, .undoSeconds, .afterArchive, .marksReadOnOpen, .replyDefault, .remoteImages, .blockTrackers, .plainTextFirst,
                 .refreshSeconds, .openingFilter, .receiptsStartOpen, .snoozeMorningHour, .snoozeWeekendHour, .snoozeLaterHours,
                 .todayBesideMail, .secondLine: .mail
            // Drawn beside the accounts it names.
            case .newMailFrom: .accounts
            case .draftsAhead, .draftWriter: .writing
            case .weekStart, .calendarOpensOn, .eventLength, .newEventHour, .dayStartsHour, .showsWeekends, .newEventCalendar, .secondTimeZone: .calendar
            case .tasksOpenOn, .treeDirection, .tableSort: .tasks
            case .appearance, .font, .textSize, .corners, .surface, .selection, .depth, .dividers, .increaseContrast: .appearance
            }
        }

        /// The default, as it is written in the defaults: what the app did before Settings had the choice.
        var fallback: String {
            switch self {
            case .opensOn: OpensOn.home.preference
            case .dockBadge: DockBadge.needsYou.preference
            case .clock: ClockStyle.twelveHour.preference
            case .checksForUpdates, .showsCalendar, .showsTasks, .railProjects: true.preference
            case .undoSendSeconds: 8.preference
            case .undoSeconds: 7.preference
            case .afterArchive: AfterArchive.automatic.preference
            case .marksReadOnOpen: true.preference
            case .replyDefault: ReplyDefault.replyAll.preference
            case .remoteImages: RemoteImages.load.preference
            case .blockTrackers: true.preference
            case .notifications: NotifyScope.needsYou.preference
            case .quietHours: false.preference
            case .quietFrom: 22.preference
            case .quietTo: 7.preference
            case .eventAlerts, .taskReminders: true.preference
            case .eventAlertMinutes: 10.preference
            case .allDayMorning: false.preference
            case .allDayHour: 8.preference
            case .plainTextFirst: false.preference
            case .refreshSeconds: 30.preference
            case .openingFilter: OpeningFilter.lastUsed.preference
            case .receiptsStartOpen: ReceiptsStart.lastUsed.preference
            case .snoozeMorningHour: 8.preference
            case .snoozeWeekendHour: 9.preference
            case .snoozeLaterHours: 3.preference
            case .todayBesideMail, .secondLine, .showsWeekends: true.preference
            case .newMailFrom: LastOrPicked.lastUsed.preference
            case .draftsAhead: true.preference
            case .draftWriter: DraftWriter.claudeWhenAvailable.preference
            case .weekStart: WeekStart.monday.preference
            case .calendarOpensOn: CalendarOpensOn.lastUsed.preference
            case .eventLength: EventLength.lastUsed.preference
            case .newEventHour: 9.preference
            case .dayStartsHour: 7.preference
            case .newEventCalendar: LastOrPicked.lastUsed.preference
            case .secondTimeZone: SecondTimeZone.off.preference
            case .tasksOpenOn: TasksOpenOn.tree.preference
            case .treeDirection: TreeDirection.lastUsed.preference
            case .tableSort: ProjectsModel.TableSort.treeOrder.preference
            case .appearance: LookAppearance.system.preference
            case .font: LookFont.theme.preference
            case .textSize: LookTextSize.standard.preference
            case .corners: LookCorners.theme.preference
            case .surface: LookSurface.theme.preference
            case .selection: LookSelection.theme.preference
            case .depth: LookDepth.theme.preference
            case .dividers: LookDividers.theme.preference
            case .increaseContrast: false.preference
            }
        }

        /// The only numbers a numeric key may hold; a kept value outside them reads as the default. Nil: not a number.
        var numbers: [Int]? {
            switch self {
            case .undoSendSeconds: [0, 5, 8, 15, 30]
            case .undoSeconds: [5, 7, 10, 15]
            case .refreshSeconds: [30, 60, 300, 900]
            case .snoozeLaterHours: [1, 2, 3, 4, 6]
            case .snoozeMorningHour, .snoozeWeekendHour, .newEventHour, .dayStartsHour, .quietFrom, .quietTo, .allDayHour: Array(0...23)
            case .eventAlertMinutes: AlertSettings.eventMinuteChoices
            default: nil
            }
        }
    }

    /// Choices drawn in Settings but not acted on yet: each row whose key is here is greyed with "Coming in this update". Whoever
    /// wires one takes its key out of this list, and nothing else in Settings changes.
    static let notWiredYet: Set<Key> = []

    static func isWired(_ key: Key) -> Bool { !notWiredYet.contains(key) }

    /// Where the choices are kept. Nil keeps them in memory only.
    @ObservationIgnored let defaults: UserDefaults?
    /// The values set, as written; a key not here is at its default.
    /// Kept `@ObservationIgnored` and tracked per-property via `access(keyPath:)`/`withMutation(keyPath:)`
    /// so changing one preference only invalidates views observing that specific preference.
    @ObservationIgnored private var kept: [Key: String] = [:]
    @ObservationIgnored private var listeners: [@MainActor (Key) -> Void] = []

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        for key in Key.allCases {
            if let value = defaults?.string(forKey: key.rawValue) { kept[key] = value }
        }
    }

    /// Called after a preference is set or reset, with its key. For pushing a value to code that can't read the store.
    func onChange(_ listener: @escaping @MainActor (Key) -> Void) { listeners.append(listener) }

    /// The value for a key: what was set, if it reads as this type (and, for a number, is one of its choices), else the default.
    func value<T: PreferenceValue>(_ key: Key, as type: T.Type = T.self) -> T {
        trackAccess(key)
        if let written = kept[key], Self.allows(written, for: key), let value = T(preference: written) { return value }
        guard let fallback = T(preference: key.fallback) else { preconditionFailure("\(key.rawValue)'s default doesn't read as \(T.self)") }
        return fallback
    }

    /// Sets a value at once and writes it through.
    func set<T: PreferenceValue>(_ key: Key, _ value: T) {
        let written = value.preference
        guard kept[key] != written else { return }
        trackMutation(key) { kept[key] = written }
        defaults?.set(written, forKey: key.rawValue)
        tell(key)
    }

    /// True when a key holds something other than its default.
    func isChanged(_ key: Key) -> Bool {
        trackAccess(key)
        return kept[key].map { $0 != key.fallback && Self.allows($0, for: key) } ?? false
    }

    /// Puts one page's preferences back to their defaults.
    func reset(_ page: SettingsPage) {
        for key in Key.allCases where key.page == page { clear(key) }
    }

    func resetAll() {
        for key in Key.allCases { clear(key) }
    }

    private func clear(_ key: Key) {
        defaults?.removeObject(forKey: key.rawValue)
        guard kept[key] != nil else { return }
        trackMutation(key) { kept.removeValue(forKey: key) }
        tell(key)
    }

    private func tell(_ key: Key) { for listener in listeners { listener(key) } }

    private func trackAccess(_ key: Key) {
        switch key {
        case .opensOn: access(keyPath: \.opensOn)
        case .dockBadge: access(keyPath: \.dockBadge)
        case .clock: access(keyPath: \.clock)
        case .checksForUpdates: access(keyPath: \.checksForUpdates)
        case .showsCalendar: access(keyPath: \.showsCalendar)
        case .showsTasks: access(keyPath: \.showsTasks)
        case .railProjects: access(keyPath: \.railProjects)
        case .notifications: access(keyPath: \.notifications)
        case .quietHours: access(keyPath: \.quietHours)
        case .quietFrom: access(keyPath: \.quietFrom)
        case .quietTo: access(keyPath: \.quietTo)
        case .eventAlerts: access(keyPath: \.eventAlerts)
        case .eventAlertMinutes: access(keyPath: \.eventAlertMinutes)
        case .allDayMorning: access(keyPath: \.allDayMorning)
        case .allDayHour: access(keyPath: \.allDayHour)
        case .taskReminders: access(keyPath: \.taskReminders)
        case .undoSendSeconds: access(keyPath: \.undoSendSeconds)
        case .undoSeconds: access(keyPath: \.undoSeconds)
        case .afterArchive: access(keyPath: \.afterArchive)
        case .marksReadOnOpen: access(keyPath: \.marksReadOnOpen)
        case .replyDefault: access(keyPath: \.replyDefault)
        case .remoteImages: access(keyPath: \.remoteImages)
        case .blockTrackers: access(keyPath: \.blockTrackers)
        case .plainTextFirst: access(keyPath: \.plainTextFirst)
        case .refreshSeconds: access(keyPath: \.refreshSeconds)
        case .openingFilter: access(keyPath: \.openingFilter)
        case .receiptsStartOpen: access(keyPath: \.receiptsStartOpen)
        case .snoozeMorningHour: access(keyPath: \.snoozeMorningHour)
        case .snoozeWeekendHour: access(keyPath: \.snoozeWeekendHour)
        case .snoozeLaterHours: access(keyPath: \.snoozeLaterHours)
        case .todayBesideMail: access(keyPath: \.todayBesideMail)
        case .secondLine: access(keyPath: \.secondLine)
        case .newMailFrom: access(keyPath: \.newMailFrom)
        case .draftsAhead: access(keyPath: \.draftsAhead)
        case .draftWriter: access(keyPath: \.draftWriter)
        case .weekStart: access(keyPath: \.weekStart)
        case .calendarOpensOn: access(keyPath: \.calendarOpensOn)
        case .eventLength: access(keyPath: \.eventLength)
        case .newEventHour: access(keyPath: \.newEventHour)
        case .dayStartsHour: access(keyPath: \.dayStartsHour)
        case .showsWeekends: access(keyPath: \.showsWeekends)
        case .newEventCalendar: access(keyPath: \.newEventCalendar)
        case .secondTimeZone: access(keyPath: \.secondTimeZone)
        case .tasksOpenOn: access(keyPath: \.tasksOpenOn)
        case .treeDirection: access(keyPath: \.treeDirection)
        case .tableSort: access(keyPath: \.tableSort)
        case .appearance: access(keyPath: \.appearance)
        case .font: access(keyPath: \.font)
        case .textSize: access(keyPath: \.textSize)
        case .corners: access(keyPath: \.corners)
        case .surface: access(keyPath: \.surface)
        case .selection: access(keyPath: \.selection)
        case .depth: access(keyPath: \.depth)
        case .dividers: access(keyPath: \.dividers)
        case .increaseContrast: access(keyPath: \.increaseContrast)
        }
    }

    private func trackMutation(_ key: Key, _ body: () -> Void) {
        switch key {
        case .opensOn: withMutation(keyPath: \.opensOn, body)
        case .dockBadge: withMutation(keyPath: \.dockBadge, body)
        case .clock: withMutation(keyPath: \.clock, body)
        case .checksForUpdates: withMutation(keyPath: \.checksForUpdates, body)
        case .showsCalendar: withMutation(keyPath: \.showsCalendar, body)
        case .showsTasks: withMutation(keyPath: \.showsTasks, body)
        case .railProjects: withMutation(keyPath: \.railProjects, body)
        case .notifications: withMutation(keyPath: \.notifications, body)
        case .quietHours: withMutation(keyPath: \.quietHours, body)
        case .quietFrom: withMutation(keyPath: \.quietFrom, body)
        case .quietTo: withMutation(keyPath: \.quietTo, body)
        case .eventAlerts: withMutation(keyPath: \.eventAlerts, body)
        case .eventAlertMinutes: withMutation(keyPath: \.eventAlertMinutes, body)
        case .allDayMorning: withMutation(keyPath: \.allDayMorning, body)
        case .allDayHour: withMutation(keyPath: \.allDayHour, body)
        case .taskReminders: withMutation(keyPath: \.taskReminders, body)
        case .undoSendSeconds: withMutation(keyPath: \.undoSendSeconds, body)
        case .undoSeconds: withMutation(keyPath: \.undoSeconds, body)
        case .afterArchive: withMutation(keyPath: \.afterArchive, body)
        case .marksReadOnOpen: withMutation(keyPath: \.marksReadOnOpen, body)
        case .replyDefault: withMutation(keyPath: \.replyDefault, body)
        case .remoteImages: withMutation(keyPath: \.remoteImages, body)
        case .blockTrackers: withMutation(keyPath: \.blockTrackers, body)
        case .plainTextFirst: withMutation(keyPath: \.plainTextFirst, body)
        case .refreshSeconds: withMutation(keyPath: \.refreshSeconds, body)
        case .openingFilter: withMutation(keyPath: \.openingFilter, body)
        case .receiptsStartOpen: withMutation(keyPath: \.receiptsStartOpen, body)
        case .snoozeMorningHour: withMutation(keyPath: \.snoozeMorningHour, body)
        case .snoozeWeekendHour: withMutation(keyPath: \.snoozeWeekendHour, body)
        case .snoozeLaterHours: withMutation(keyPath: \.snoozeLaterHours, body)
        case .todayBesideMail: withMutation(keyPath: \.todayBesideMail, body)
        case .secondLine: withMutation(keyPath: \.secondLine, body)
        case .newMailFrom: withMutation(keyPath: \.newMailFrom, body)
        case .draftsAhead: withMutation(keyPath: \.draftsAhead, body)
        case .draftWriter: withMutation(keyPath: \.draftWriter, body)
        case .weekStart: withMutation(keyPath: \.weekStart, body)
        case .calendarOpensOn: withMutation(keyPath: \.calendarOpensOn, body)
        case .eventLength: withMutation(keyPath: \.eventLength, body)
        case .newEventHour: withMutation(keyPath: \.newEventHour, body)
        case .dayStartsHour: withMutation(keyPath: \.dayStartsHour, body)
        case .showsWeekends: withMutation(keyPath: \.showsWeekends, body)
        case .newEventCalendar: withMutation(keyPath: \.newEventCalendar, body)
        case .secondTimeZone: withMutation(keyPath: \.secondTimeZone, body)
        case .tasksOpenOn: withMutation(keyPath: \.tasksOpenOn, body)
        case .treeDirection: withMutation(keyPath: \.treeDirection, body)
        case .tableSort: withMutation(keyPath: \.tableSort, body)
        case .appearance: withMutation(keyPath: \.appearance, body)
        case .font: withMutation(keyPath: \.font, body)
        case .textSize: withMutation(keyPath: \.textSize, body)
        case .corners: withMutation(keyPath: \.corners, body)
        case .surface: withMutation(keyPath: \.surface, body)
        case .selection: withMutation(keyPath: \.selection, body)
        case .depth: withMutation(keyPath: \.depth, body)
        case .dividers: withMutation(keyPath: \.dividers, body)
        case .increaseContrast: withMutation(keyPath: \.increaseContrast, body)
        }
    }

    private static func allows(_ written: String, for key: Key) -> Bool {
        guard let numbers = key.numbers else { return true }
        return Int(written).map(numbers.contains) ?? false
    }

    // MARK: General

    var opensOn: OpensOn { get { value(.opensOn) } set { set(.opensOn, newValue) } }
    var dockBadge: DockBadge { get { value(.dockBadge) } set { set(.dockBadge, newValue) } }
    var clock: ClockStyle { get { value(.clock) } set { set(.clock, newValue) } }
    var checksForUpdates: Bool { get { value(.checksForUpdates) } set { set(.checksForUpdates, newValue) } }
    /// Calendar is one of the places. Off, it leaves the rail, the switch, the View menu and the command bar, and a request for it
    /// goes to Mail (`AppModel.redirected`).
    var showsCalendar: Bool { get { value(.showsCalendar) } set { set(.showsCalendar, newValue) } }
    /// Tasks is one of the places (where there are projects to show at all), in the same ways.
    var showsTasks: Bool { get { value(.showsTasks) } set { set(.showsTasks, newValue) } }
    /// The rail lists the active projects under the places.
    var railProjects: Bool { get { value(.railProjects) } set { set(.railProjects, newValue) } }
    /// Which new mail shows a banner.
    var notifications: NotifyScope { get { value(.notifications) } set { set(.notifications, newValue) } }
    /// No banners between `quietFrom` and `quietTo` (whole hours); the Dock badge still counts.
    var quietHours: Bool { get { value(.quietHours) } set { set(.quietHours, newValue) } }
    var quietFrom: Int { get { value(.quietFrom) } set { set(.quietFrom, newValue) } }
    var quietTo: Int { get { value(.quietTo) } set { set(.quietTo, newValue) } }
    /// A banner before each timed event, at its own alert time or `eventAlertMinutes` before.
    var eventAlerts: Bool { get { value(.eventAlerts) } set { set(.eventAlerts, newValue) } }
    var eventAlertMinutes: Int { get { value(.eventAlertMinutes) } set { set(.eventAlertMinutes, newValue) } }
    /// A morning banner on the first day of an all-day event, at `allDayHour`.
    var allDayMorning: Bool { get { value(.allDayMorning) } set { set(.allDayMorning, newValue) } }
    var allDayHour: Int { get { value(.allDayHour) } set { set(.allDayHour, newValue) } }
    /// A banner at the due time of each of today's tasks that has one.
    var taskReminders: Bool { get { value(.taskReminders) } set { set(.taskReminders, newValue) } }

    // MARK: Mail

    /// How long Undo send holds a sent email back; 0 sends at once.
    var undoSendSeconds: Int { get { value(.undoSendSeconds) } set { set(.undoSendSeconds, newValue) } }
    /// How long the Undo after archive, star, snooze and the like stays offered.
    var undoSeconds: Int { get { value(.undoSeconds) } set { set(.undoSeconds, newValue) } }
    var afterArchive: AfterArchive { get { value(.afterArchive) } set { set(.afterArchive, newValue) } }
    var marksReadOnOpen: Bool { get { value(.marksReadOnOpen) } set { set(.marksReadOnOpen, newValue) } }
    var replyDefault: ReplyDefault { get { value(.replyDefault) } set { set(.replyDefault, newValue) } }
    var remoteImages: RemoteImages { get { value(.remoteImages) } set { set(.remoteImages, newValue) } }
    /// Tracking pixels are taken out of designed emails, even while pictures load.
    var blockTrackers: Bool { get { value(.blockTrackers) } set { set(.blockTrackers, newValue) } }
    /// Designed emails open as their plain text.
    var plainTextFirst: Bool { get { value(.plainTextFirst) } set { set(.plainTextFirst, newValue) } }
    var refreshSeconds: Int { get { value(.refreshSeconds) } set { set(.refreshSeconds, newValue) } }
    var openingFilter: OpeningFilter { get { value(.openingFilter) } set { set(.openingFilter, newValue) } }
    var receiptsStartOpen: ReceiptsStart { get { value(.receiptsStartOpen) } set { set(.receiptsStartOpen, newValue) } }
    /// Snooze's "Tomorrow morning" (and "Next week") hour.
    var snoozeMorningHour: Int { get { value(.snoozeMorningHour) } set { set(.snoozeMorningHour, newValue) } }
    /// Snooze's "This weekend" hour.
    var snoozeWeekendHour: Int { get { value(.snoozeWeekendHour) } set { set(.snoozeWeekendHour, newValue) } }
    /// How many hours on Snooze's "Later today" is.
    var snoozeLaterHours: Int { get { value(.snoozeLaterHours) } set { set(.snoozeLaterHours, newValue) } }
    /// In a wide window, Mail keeps the strip of today at the right. Off, the reading pane takes that room.
    var todayBesideMail: Bool { get { value(.todayBesideMail) } set { set(.todayBesideMail, newValue) } }
    /// Each row in the mail list has the line under the sender (what the email wants, or its subject).
    var secondLine: Bool { get { value(.secondLine) } set { set(.secondLine, newValue) } }
    // MARK: Accounts

    /// The account a new email starts from: the one last sent from, or one account by its id.
    var newMailFrom: LastOrPicked { get { value(.newMailFrom) } set { set(.newMailFrom, newValue) } }

    // MARK: Writing

    /// Replies are written ahead for mail that needs you.
    var draftsAhead: Bool { get { value(.draftsAhead) } set { set(.draftsAhead, newValue) } }
    var draftWriter: DraftWriter { get { value(.draftWriter) } set { set(.draftWriter, newValue) } }

    // MARK: Calendar

    var weekStart: WeekStart { get { value(.weekStart) } set { set(.weekStart, newValue) } }
    var calendarOpensOn: CalendarOpensOn { get { value(.calendarOpensOn) } set { set(.calendarOpensOn, newValue) } }
    var eventLength: EventLength { get { value(.eventLength) } set { set(.eventLength, newValue) } }
    /// The start offered for a new event on a day that isn't today.
    var newEventHour: Int { get { value(.newEventHour) } set { set(.newEventHour, newValue) } }
    /// The first hour in view on a day that isn't today.
    var dayStartsHour: Int { get { value(.dayStartsHour) } set { set(.dayStartsHour, newValue) } }
    /// Saturday and Sunday are columns of the week view. Off, the week is Monday to Friday whatever day it starts on.
    var showsWeekends: Bool { get { value(.showsWeekends) } set { set(.showsWeekends, newValue) } }
    var newEventCalendar: LastOrPicked { get { value(.newEventCalendar) } set { set(.newEventCalendar, newValue) } }
    /// Optional second time zone shown beside the week/day hour gutter and included when sharing free times.
    var secondTimeZone: SecondTimeZone { get { value(.secondTimeZone) } set { set(.secondTimeZone, newValue) } }

    // MARK: Tasks

    var tasksOpenOn: TasksOpenOn { get { value(.tasksOpenOn) } set { set(.tasksOpenOn, newValue) } }
    var treeDirection: TreeDirection { get { value(.treeDirection) } set { set(.treeDirection, newValue) } }
    var tableSort: ProjectsModel.TableSort { get { value(.tableSort) } set { set(.tableSort, newValue) } }

    // MARK: Appearance: the Look

    var appearance: LookAppearance { get { value(.appearance) } set { set(.appearance, newValue) } }
    var font: LookFont { get { value(.font) } set { set(.font, newValue) } }
    var textSize: LookTextSize { get { value(.textSize) } set { set(.textSize, newValue) } }
    var corners: LookCorners { get { value(.corners) } set { set(.corners, newValue) } }
    var surface: LookSurface { get { value(.surface) } set { set(.surface, newValue) } }
    var selection: LookSelection { get { value(.selection) } set { set(.selection, newValue) } }
    var depth: LookDepth { get { value(.depth) } set { set(.depth, newValue) } }
    var dividers: LookDividers { get { value(.dividers) } set { set(.dividers, newValue) } }
    /// Firmer edges and darker notes, as the Mac's Increase Contrast does, for this app only.
    var increaseContrast: Bool { get { value(.increaseContrast) } set { set(.increaseContrast, newValue) } }

    /// The Look as one value, for the environment the ink is made in.
    var look: LookChoices {
        LookChoices(
            appearance: appearance, font: font, textSize: textSize, corners: corners,
            surface: surface, selection: selection, depth: depth, dividers: dividers,
            increaseContrast: increaseContrast
        )
    }

    /// `WOOZY_MAIL_LOOK=serif,large,square,dark,contrast,glass,bar,elevated,shown`: pictures wearing Look choices, by their kept names. "system" is the font.
    func wearLook(_ words: String?) {
        for word in (words ?? "").split(separator: ",").map({ String($0).trimmingCharacters(in: .whitespaces) }) {
            if let font = LookFont(rawValue: word) { self.font = font }
            if let size = LookTextSize(rawValue: word) { textSize = size }
            if let corners = LookCorners(rawValue: word) { self.corners = corners }
            if let surface = LookSurface(rawValue: word) { self.surface = surface }
            if let selection = LookSelection(rawValue: word) { self.selection = selection }
            if let depth = LookDepth(rawValue: word) { self.depth = depth }
            if let dividers = LookDividers(rawValue: word) { self.dividers = dividers }
            if let appearance = LookAppearance(rawValue: word), appearance != .system { self.appearance = appearance }
            if word == "contrast" { increaseContrast = true }
        }
    }
}

/// How the time words are written app-wide. The live app sets it from `Preferences.clock`; the demo, stills and tests leave it at
/// 12-hour, and the words functions take an explicit style for tests, so no test changes it for another.
enum ClockWords {
    nonisolated(unsafe) static var style: ClockStyle = .twelveHour
}
