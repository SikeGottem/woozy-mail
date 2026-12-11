// New-mail banners: which emails to announce after each sync (NewMailWatch), the notifier behind a protocol (the live one on UserNotifications, a no-op, a fake for tests) and the gate that keeps the live one to the packaged app.
import AppKit
import Foundation
import UserNotifications
import WoozyMailCore

/// Which new mail gets a banner. Settings' "Notifications" row (General).
enum NotifyScope: String, PreferenceChoice, Sendable {
    case needsYou, allUnread, off
    var title: String {
        switch self {
        case .needsYou: "New mail that needs you"
        case .allUnread: "All new mail"
        case .off: "No banners"
        }
    }
}

/// Hours in which no banner is shown, as whole hours in Sydney time. `from` 22 and `to` 7 is ten at night to seven in the morning.
/// The same hour twice means no quiet hours at all.
struct QuietHours: Equatable, Sendable {
    var from: Int
    var to: Int

    func contains(_ date: Date, calendar: Calendar = LocalTime.calendar) -> Bool {
        let start = from % 24, end = to % 24
        guard start != end else { return false }
        let hour = calendar.component(.hour, from: date)
        return start < end ? (hour >= start && hour < end) : (hour >= start || hour < end)
    }
}

/// One banner: who wrote as the title, the subject under it, no words from the email itself.
struct MailBanner: Equatable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var body: String = ""
    /// The emails it stands for. One opens that email on a click; several open the inbox.
    var threadKeys: [String]
    /// Banners for the same email sit together in Notification Center.
    var group: String
}

/// What the system lets the app do with banners.
enum NotificationPermission: Sendable, Equatable {
    case notDetermined, allowed, denied
}

/// Shows and takes back banners. The live one talks to Notification Center; everything else uses `NoNotifier` or `FakeNotifier`.
@MainActor
protocol MailNotifying: AnyObject {
    func post(_ banner: MailBanner)
    /// An event alert or task reminder, shown at its time (UpcomingAlerts.swift). Scheduling the same id again replaces it.
    func schedule(_ alert: ScheduledAlert)
    func remove(ids: [String])
    /// Identifiers of pending event/task notifications currently registered with Notification Center.
    func pendingIDs() async -> [String]
    func permission() async -> NotificationPermission
    /// Asks the system once. True when banners are allowed afterwards.
    func requestPermission() async -> Bool
}

extension MailNotifying {
    func pendingIDs() async -> [String] { [] }
}

/// Shows nothing: tests, the demo, pictures, and the build run straight from the build folder (which has no bundle, so
/// Notification Center would stop the process).
@MainActor
final class NoNotifier: MailNotifying {
    func post(_ banner: MailBanner) {}
    func schedule(_ alert: ScheduledAlert) {}
    func remove(ids: [String]) {}
    func permission() async -> NotificationPermission { .notDetermined }
    func requestPermission() async -> Bool { false }
}

/// Keeps what it was told, for tests.
@MainActor
final class FakeNotifier: MailNotifying {
    private(set) var posted: [MailBanner] = []
    private(set) var scheduled: [ScheduledAlert] = []
    private(set) var removed: [String] = []
    private(set) var requests = 0
    var status: NotificationPermission = .notDetermined
    /// What the system answers when asked.
    var grants = true
    /// Pending alert identifiers left in Notification Center from a previous launch, for tests.
    var pendingSystemIDs: [String] = []

    func post(_ banner: MailBanner) { posted.append(banner) }
    func schedule(_ alert: ScheduledAlert) { scheduled.append(alert) }
    func remove(ids: [String]) { removed += ids }
    func pendingIDs() async -> [String] { pendingSystemIDs }
    func permission() async -> NotificationPermission { status }
    func requestPermission() async -> Bool {
        requests += 1
        status = grants ? .allowed : .denied
        return grants
    }
}

/// The packaged app's notifier. Only made by `MailNotifications.make`, and only inside a real .app bundle.
@MainActor
final class LiveNotifier: NSObject, MailNotifying, UNUserNotificationCenterDelegate {
    /// A click on a banner: the emails it stands for.
    var onOpen: (([String]) -> Void)?
    /// A click on an event alert or task reminder: what it was for.
    var onOpenAlert: ((ScheduledAlert.Target) -> Void)?
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    override init() {
        super.init()
        // Set before launch finishes, so a click that opens the app is still heard.
        center.delegate = self
        // Event alerts with a call carry Join; nothing else carries a button (a task is never completed from a banner).
        center.setNotificationCategories([ScheduledAlert.joinCategory()])
    }

    func post(_ banner: MailBanner) {
        let content = UNMutableNotificationContent()
        content.title = banner.title
        content.subtitle = banner.subtitle
        content.body = banner.body
        content.threadIdentifier = banner.group
        content.userInfo = ["threads": banner.threadKeys]
        content.sound = .default
        center.add(UNNotificationRequest(identifier: banner.id, content: content, trigger: nil)) { error in
            if error != nil { Log.note("notify", "a new-mail banner couldn't be shown") }
        }
    }

    func schedule(_ alert: ScheduledAlert) {
        center.add(alert.request()) { error in
            if error != nil { Log.note("notify", "an alert couldn't be set") }
        }
    }

    func remove(ids: [String]) {
        guard !ids.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    func pendingIDs() async -> [String] {
        let requests = await center.pendingNotificationRequests()
        return requests.map(\.identifier).filter { $0.hasPrefix("event:") || $0.hasPrefix("task:") }
    }

    func permission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    func requestPermission() async -> Bool {
        // The Dock badge is the app's own; banners and their sound are all it asks for.
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        if let target = ScheduledAlert.target(from: info) {
            let action = response.actionIdentifier
            if action == ScheduledAlert.joinAction {
                // Only an https link the calendar gave, and only on a click of Join.
                if let link = ScheduledAlert.joinURL(from: info) { await MainActor.run { _ = NSWorkspace.shared.open(link) } }
            } else if action == UNNotificationDefaultActionIdentifier {
                await MainActor.run { self.onOpenAlert?(target) }
            }
            return
        }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let keys = response.notification.request.content.userInfo["threads"] as? [String] ?? []
        await MainActor.run { self.onOpen?(keys) }
    }

    /// Shown while the app is in front too: he may be on the calendar or another window.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

enum MailNotifications {
    /// Launch modes that must never reach Notification Center.
    static let windowlessFlags = ["--demo", "--snapshot", "--liveshot", "--smoke", "--compare-local", "--calendar-check", "--read-page",
                                  "--outlook-signin"]

    /// True only for the real app launched from its .app bundle. `swift test` runs inside a bundle with an identifier too, so
    /// the .app check is what keeps tests out; the debug binary has no bundle identifier at all.
    static func isPackagedApp(arguments: [String], bundleIdentifier: String?, bundleURL: URL) -> Bool {
        guard let id = bundleIdentifier, !id.isEmpty, bundleURL.pathExtension == "app" else { return false }
        return !arguments.contains { windowlessFlags.contains($0) }
    }

    @MainActor
    static func make(arguments: [String] = CommandLine.arguments, bundle: Bundle = .main) -> MailNotifying {
        isPackagedApp(arguments: arguments, bundleIdentifier: bundle.bundleIdentifier, bundleURL: bundle.bundleURL) ? LiveNotifier() : NoNotifier()
    }
}

/// Decides which emails get a banner after each sync. The first pass after launch only records what is there; after that an
/// email gets a banner once, when a new message from someone else lands that is unread and in scope. Mail that arrived while the
/// app was closed never does. Archived, snoozed, folded, handled and answered mail never does.
@MainActor
final class NewMailWatch {
    var notifier: MailNotifying = NoNotifier()
    /// Settings' "Notifications". The lead wires it from Preferences.
    var scope: NotifyScope = .needsYou
    /// Settings' quiet hours; nil is off. Mail that lands in them is passed over, not kept for later. The badge still follows.
    var quietHours: QuietHours?
    /// The packaged app asks for permission once, after the first sync of this launch, if nobody has decided yet.
    var asksAtFirstSync = false
    /// How long new mail waits for its brief before it is let go without a banner.
    var briefWait: TimeInterval = 30 * 60
    /// Messages dated before this were in the mailbox before the app opened. Nil until the first pass, which sets it to its `now`.
    var launchedAt: Date?

    private var started = false
    private var asked = false
    /// Every arrival (an email and its newest message from someone else) already looked at.
    private var seen: Set<String> = []
    /// New arrivals waiting for their brief to say whether they need him, with when they were first seen.
    private var pending: [String: Date] = [:]
    /// Banners on show and the emails each stands for.
    private(set) var shown: [String: [String]] = [:]
    /// Brings the app and its window forward on a banner click. Set by the packaged app; tests leave it alone.
    var bringForward: () -> Void = {}
    /// An email a banner click asked for before the inbox had it (a click that opened the app), with when. It is opened only if it
    /// arrives within `openWait`: a click on an old banner for mail archived since must not open it whenever it comes back.
    var waitingToOpen: (key: String, clicked: Date)?
    var openWait: TimeInterval = 120

    init(launchedAt: Date? = nil) { self.launchedAt = launchedAt }

    static func arrival(_ row: InboxRow) -> String? {
        guard let incoming = row.thread.lastIncoming else { return nil }
        return "\(row.id)#\(incoming.id)"
    }

    /// Whether an email still counts as new to him: unread, his to act on, not put off.
    static func isLive(_ row: InboxRow) -> Bool {
        row.thread.isUnread && !row.isHandled && row.snooze == nil && !row.thread.isReplied && !(row.thread.isBulk && !row.thread.isStarred)
    }

    /// One sync's inbox, as the window has it (rows already carry reads, handled marks and hides made here). Returns what was
    /// posted, for tests.
    @discardableResult
    func pass(rows: [InboxRow], snoozed: [InboxRow] = [], engineReady: Bool, lastSync: Date?, now: Date) -> [MailBanner] {
        if !started {
            started = true
            if launchedAt == nil { launchedAt = now }
            for row in rows + snoozed { if let id = Self.arrival(row) { seen.insert(id) } }
            askIfWanted(lastSync: lastSync)
            return []
        }
        askIfWanted(lastSync: lastSync)
        for row in snoozed { if let id = Self.arrival(row) { seen.insert(id) } }

        // Banners for mail read, handled, archived or snoozed here go.
        let live = Set(rows.filter(Self.isLive).map(\.id))
        let done = shown.filter { _, keys in keys.allSatisfy { !live.contains($0) } }.map(\.key)
        if !done.isEmpty {
            notifier.remove(ids: done.sorted())
            for id in done { shown[id] = nil }
        }

        var due: [InboxRow] = []
        var stillPending: [String: Date] = [:]
        for row in rows {
            guard let id = Self.arrival(row) else { continue }
            let since: Date
            if let waiting = pending[id] {
                since = waiting
            } else {
                guard !seen.contains(id) else { continue }
                seen.insert(id)
                guard let incoming = row.thread.lastIncoming, incoming.date >= launchedAt ?? now else { continue }
                since = now
            }
            guard Self.isLive(row) else { continue }
            switch scope {
            case .off: continue
            case .allUnread: due.append(row)
            case .needsYou:
                switch freshBrief(row)?.kind {
                case .needsYou: due.append(row)
                case .fyi: continue
                case nil:
                    // Nothing can sort it while the reader is down, so it is told rather than kept quiet.
                    if !engineReady { due.append(row) } else if now.timeIntervalSince(since) < briefWait { stillPending[id] = since }
                }
            }
        }
        pending = stillPending
        if let quiet = quietHours, quiet.contains(now) { return [] }
        let banners = Self.banners(for: due)
        for banner in banners {
            notifier.post(banner)
            shown[banner.id] = banner.threadKeys
        }
        return banners
    }

    /// One banner each for one or two; one for the lot when more land together.
    static func banners(for rows: [InboxRow]) -> [MailBanner] {
        guard rows.count > 2 else {
            return rows.compactMap { row in
                guard let id = arrival(row), let from = row.thread.lastIncoming?.from else { return nil }
                let subject = row.thread.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                return MailBanner(id: id, title: from.displayName, subtitle: subject.isEmpty ? "No subject" : subject,
                                  threadKeys: [row.id], group: row.id)
            }
        }
        return [MailBanner(id: "group-" + rows.compactMap(arrival).joined(separator: "|"), title: "\(rows.count) new emails",
                           subtitle: senders(rows), threadKeys: rows.map(\.id), group: "new-mail")]
    }

    /// "Nadia, Jonah and Maren", or "Nadia, Jonah, Maren and 2 others".
    static func senders(_ rows: [InboxRow]) -> String {
        var names: [String] = []
        for row in rows {
            guard let name = row.thread.lastIncoming?.from.displayName, !names.contains(name) else { continue }
            names.append(name)
        }
        if names.count <= 3 {
            guard names.count > 1 else { return names.first ?? "" }
            return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
        let rest = names.count - 3
        return names.prefix(3).joined(separator: ", ") + " and \(rest) " + (rest == 1 ? "other" : "others")
    }

    /// Event alerts or task reminders are on: worth asking for permission even with mail banners off.
    var alertsWanted = false

    /// The first launch asks after its first sync, never at the door, and never when nothing would show or it is already decided.
    private func askIfWanted(lastSync: Date?) {
        guard asksAtFirstSync, !asked, scope != .off || alertsWanted, let lastSync, let launchedAt, lastSync >= launchedAt else { return }
        asked = true
        let notifier = self.notifier
        Task { @MainActor in
            if await notifier.permission() == .notDetermined { _ = await notifier.requestPermission() }
        }
    }
}
