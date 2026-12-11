// Where the user was, remembered between launches: the side last on show (saved; a launch opens on it only when Settings' Opens on says Where you left off), the list's filter and account filter, the receipts fold (each of those two put back only when Settings says Where you left off), and the calendar's span and period (the period only when saved in the last 12 hours), plus the window's frame by name.
import AppKit
import Foundation
import SwiftUI

/// What the app puts back on launch. Kept in the UserDefaults the live app passes in; tests and pictures pass none.
struct AppState: Codable, Equatable {
    var mode: String
    var filter: String
    var bulkOpen: Bool
    var span: String
    var periodStart: Date
    var savedAt: Date
    /// The account the list was narrowed to. Optional, so a state saved before there was an account filter still loads.
    var account: String? = nil
    /// Whether the sidebar Labels section was expanded. Optional, defaulting to expanded when absent.
    var labelsSectionExpanded: Bool? = nil

    static let key = "app.state"
    /// After this long the calendar opens on today rather than where it was left.
    static let periodKeptFor: TimeInterval = 12 * 3600

    static func load(from defaults: UserDefaults) -> AppState? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(AppState.self, from: data)
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// The period to open on: the saved one if it was saved in the last 12 hours, else nil for today.
    func period(now: Date) -> Date? {
        let age = now.timeIntervalSince(savedAt)
        return age >= 0 && age < Self.periodKeptFor ? periodStart : nil
    }
}

extension AppModel {
    /// The side a saved state names, nil for none it knows.
    static func mode(named name: String) -> Mode? {
        switch name {
        case "home": .home
        case "mail": .mail
        case "calendar": .calendar
        case "tasks": .tasks
        default: nil
        }
    }

    /// The state as it is now, to be saved.
    var currentState: AppState {
        AppState(mode: mode == .home ? "home" : mode == .calendar ? "calendar" : mode == .tasks ? "tasks" : "mail", filter: filter.rawValue, bulkOpen: bulkOpen,
                 span: calendar.chosenSpan.rawValue, periodStart: calendar.periodStart, savedAt: now, account: accountFilter,
                 labelsSectionExpanded: labelsSectionExpanded)
    }

    /// Saves where the user is. Called on each change of side, filter or fold, and when the app goes to the back or quits.
    func rememberState() {
        guard let defaults = stateDefaults, !restoring else { return }
        currentState.save(to: defaults)
        persistFTUEProgress()
    }

    /// Puts back what was saved: the filter and the fold (or what Settings' "The list opens on" and "Receipts and newsletters"
    /// name instead, saved state or not), the account filter, and the calendar's span and (if recent) its period. Never the
    /// side: the app opens on Home (or what the launch asked for), whatever was on show when it quit.
    func restoreState() {
        let saved = stateDefaults.flatMap(AppState.load)
        // Kept aside for Settings' "Opens on: Where you left off"; only `startOnLaunch` acts on it.
        savedMode = saved.flatMap { Self.mode(named: $0.mode) }
        restoring = true
        defer { restoring = false }
        switch preferences.openingFilter {
        case .lastUsed: if let kept = saved.flatMap({ ListFilter(rawValue: $0.filter) }) { filter = kept }
        case .all: filter = .all
        case .unread: filter = .unread
        case .important: filter = .important
        }
        switch preferences.receiptsStartOpen {
        case .lastUsed: if let saved { bulkOpen = saved.bulkOpen }
        case .folded: bulkOpen = false
        case .open: bulkOpen = true
        }
        guard let saved else { return }
        accountFilter = saved.account
        if let expanded = saved.labelsSectionExpanded { labelsSectionExpanded = expanded }
        // A fixed "Opens on" was applied when the calendar got its store; only "Where you left off" puts the saved span back.
        if preferences.calendarOpensOn == .lastUsed, let span = CalendarSpan(rawValue: saved.span), span != .threeDays { calendar.setSpan(span) }
        if let period = saved.period(now: now) { calendar.show(period) }
    }
}

/// Gives the window a frame name, so macOS keeps its size and place between launches. It only names the window: it never
/// orders it forward or makes it key.
struct WindowFrameName: NSViewRepresentable {
    var name: String

    func makeNSView(context: Context) -> NSView { Namer(name: name) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Namer: NSView {
        let name: String
        init(name: String) { self.name = name; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.frameAutosaveName != name else { return }
            window.setFrameAutosaveName(name)
        }
    }
}
