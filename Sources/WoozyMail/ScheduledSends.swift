// Send later's data: an email or reply set to go at a chosen time, the private file (scheduled.json) and file copies (scheduled-files/) that keep it across launches, the book the app reads, and the times the Send later menu offers.
import Foundation
import Observation
import WoozyMailCore

/// One email or reply set to go later, with everything it needs to go: who from and to, the words (signature included), the
/// files (copies kept under the app's own folder) and, for a reply, the thread and the message it answers.
struct ScheduledEmail: Codable, Identifiable, Equatable, Sendable {
    /// Waiting for its time; on its way to the provider (saved before the provider is called, so it never goes twice); or
    /// stopped, with the reason, until he clicks Try again, Edit or Cancel.
    enum State: String, Codable, Sendable { case waiting, sending, failed }

    var id: String
    /// When it goes.
    var sendAt: Date
    /// When the time was picked.
    var setAt: Date
    var accountID: String
    /// Set for a reply: the thread it answers. Nil for a new email.
    var threadKey: String?
    var replyAll = true
    /// The newest incoming message when the reply was written. Someone writing on the thread before it goes holds it back.
    var answering: String?
    var to: [String] = []
    var cc: [String] = []
    var bcc: [String] = []
    var subject: String
    var body: String
    /// Copies in `scheduled-files`, so a file moved or deleted on the Mac still goes.
    var files: [ComposeFile] = []
    /// Who it goes to, in words: "Maren", "maren@example.com and 1 more".
    var name: String
    var state: State = .waiting
    /// Why it stopped, in words.
    var reason: String?
    /// The provider gave no clear answer, so it may have gone: it is only sent again on a click that says so.
    var maySent = false
    /// Someone wrote on the thread after the reply was written: it is read and edited, not sent as it is.
    var newer = false

    var isReply: Bool { threadKey != nil }

    /// The files as paths on this Mac, for the provider.
    var fileURLs: [URL] { files.compactMap(\.localURL) }

    /// The reply as the provider takes it.
    var reply: OutgoingReply? {
        threadKey.map { OutgoingReply(threadKey: $0, body: body, replyAll: replyAll, attachments: fileURLs, answering: answering) }
    }

    /// The new email as the provider takes it.
    var email: OutgoingEmail {
        OutgoingEmail(accountID: accountID, to: to, cc: cc, bcc: bcc, subject: subject, body: body, attachments: fileURLs)
    }

    /// A new email's fields, as the compose pane holds them, for Edit and Cancel.
    var newEmailFields: SavedDrafts.NewEmail {
        SavedDrafts.NewEmail(accountID: accountID, to: to.joined(separator: ", "), cc: cc.joined(separator: ", "), bcc: bcc.joined(separator: ", "),
                             showsCc: !cc.isEmpty, showsBcc: !bcc.isEmpty, subject: subject, body: body, line: "", files: files)
    }

    /// Who a new email goes to, in words.
    static func names(_ to: [String]) -> String {
        guard let first = to.first else { return "them" }
        return to.count == 1 ? first : "\(first) and \(to.count - 1) more"
    }
}

/// `scheduled.json` and the `scheduled-files` folder in the app's own folder. Saving says whether it worked, because nothing is
/// handed to the provider until its "sending" mark is on disk. A file that can't be read is moved aside, never written over.
struct ScheduledStore: Sendable {
    private static let ioQueue = DispatchQueue(label: "woozy-mail.scheduled-io", qos: .userInitiated)

    let folder: URL

    init(folder: URL) { self.folder = folder }

    static func inFolder(_ folder: URL) -> ScheduledStore { ScheduledStore(folder: folder) }

    var url: URL { folder.appendingPathComponent("scheduled.json") }
    var filesFolder: URL { folder.appendingPathComponent("scheduled-files", isDirectory: true) }

    func load() -> [ScheduledEmail] {
        Self.ioQueue.sync { loadSync() }
    }

    private func loadSync() -> [ScheduledEmail] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let items = try? decoder.decode([ScheduledEmail].self, from: data) { return items }
        // Never taken for "nothing scheduled" and written over: kept beside it for a look.
        let aside = folder.appendingPathComponent("scheduled.unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: url, to: aside)
        Log.failure("scheduled", "the scheduled emails file couldn't be read, so it was put aside")
        return []
    }

    /// Writes the list in one step, private to this user. False when it is not on disk.
    func save(_ items: [ScheduledEmail]) -> Bool {
        Self.ioQueue.sync { saveSync(items) }
    }

    /// Writes the list on the serialized background I/O queue and awaits durable completion before returning.
    func saveAsync(_ items: [ScheduledEmail]) async -> Bool {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                continuation.resume(returning: saveSync(items))
            }
        }
    }

    private func saveSync(_ items: [ScheduledEmail]) -> Bool {
        let manager = FileManager.default
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(items) else { return false }
        do { try manager.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return false }
        let temporary = folder.appendingPathComponent(".scheduled.json.\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            Log.failure("scheduled", "the scheduled emails were not saved to disk")
            return false
        }
        defer { try? manager.removeItem(at: temporary) }
        do {
            if manager.fileExists(atPath: url.path) {
                _ = try manager.replaceItemAt(url, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: url)
            }
            return true
        } catch {
            Log.failure("scheduled", "the scheduled emails were not saved to disk", error)
            return false
        }
    }

    /// Copies each file into `scheduled-files/<id>/<n>/`, one folder per file so two of the same name never meet. Throws, naming
    /// the file, when one can't be copied: then nothing is scheduled.
    func copyFiles(_ files: [(name: String, url: URL)], id: String) throws -> [ComposeFile] {
        try Self.ioQueue.sync { try copyFilesSync(files, id: id) }
    }

    func copyFilesAsync(_ files: [(name: String, url: URL)], id: String) async throws -> [ComposeFile] {
        try await withCheckedThrowingContinuation { continuation in
            Self.ioQueue.async {
                do {
                    continuation.resume(returning: try copyFilesSync(files, id: id))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func copyFilesSync(_ files: [(name: String, url: URL)], id: String) throws -> [ComposeFile] {
        let manager = FileManager.default
        var copies: [ComposeFile] = []
        let safeID = AttachmentNames.safe(id)
        for (index, file) in files.enumerated() {
            let place = filesFolder.appendingPathComponent(safeID, isDirectory: true).appendingPathComponent("\(index)", isDirectory: true)
            let safeName = AttachmentNames.safe(file.name.isEmpty ? file.url.lastPathComponent : file.name)
            let copy = place.appendingPathComponent(safeName)
            guard copy.standardizedFileURL.deletingLastPathComponent() == place.standardizedFileURL else {
                removeFilesSync(id: id)
                throw MailError("\(file.name) couldn't be kept on this Mac.")
            }
            do {
                try manager.createDirectory(at: place, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if manager.fileExists(atPath: copy.path) { try manager.removeItem(at: copy) }
                try manager.copyItem(at: file.url, to: copy)
            } catch {
                removeFilesSync(id: id)
                throw MailError("\(file.name) couldn't be kept on this Mac.")
            }
            guard let made = ComposeFile(local: copy) else {
                removeFilesSync(id: id)
                throw MailError("\(file.name) couldn't be kept on this Mac.")
            }
            copies.append(made)
        }
        return copies
    }

    /// The copies made for one email, once it has gone. Only ever the app's own copies.
    func removeFiles(id: String) {
        Self.ioQueue.sync { removeFilesSync(id: id) }
    }

    func removeFilesAsync(id: String) async {
        await withCheckedContinuation { continuation in
            Self.ioQueue.async {
                removeFilesSync(id: id)
                continuation.resume()
            }
        }
    }

    private func removeFilesSync(id: String) {
        try? FileManager.default.removeItem(at: filesFolder.appendingPathComponent(id, isDirectory: true))
    }
}

/// Everything scheduled, kept in `store` (in memory only in the demo, tests without one and pictures), and the Send later
/// menu's state. Every change is saved before it counts: a change that can't be saved is undone and reported as failed.
@MainActor
@Observable
final class ScheduledBook {
    /// What the Send later menu would schedule: the reply on this thread, or the new email.
    enum Target: Equatable { case reply(String), compose }
    /// Why the menu can't schedule yet.
    enum Problem: Equatable {
        /// The words mention a file and none is attached: the menu asks before scheduling.
        case mentionsFile(Date)
        /// The picked time has passed.
        case past
    }

    private(set) var items: [ScheduledEmail] = []
    @ObservationIgnored private var cachedSorted: [ScheduledEmail] = []
    @ObservationIgnored private var cachedByID: [String: ScheduledEmail] = [:]
    @ObservationIgnored private var cachedReplyByThread: [String: ScheduledEmail] = [:]
    @ObservationIgnored private(set) var store: ScheduledStore?

    /// The open Send later menu, which of its lines the keys are on, and its date and time picker.
    var menu: Target?
    var selection = 0
    var picking = false
    var picked: Date?
    var problem: Problem?

    /// When this launch began: what was due before it was due while the app was closed.
    @ObservationIgnored var launchedAt: Date = .distantPast
    /// Set once a sync has worked this launch. Nothing scheduled goes before it.
    var synced = false
    /// True while a check is sending. One at a time.
    @ObservationIgnored var checking = false
    /// True while a Send later action is fetching/copying files and saving. Blocks re-entrant scheduling or concurrent Send.
    var scheduling = false
    /// The every-30-seconds check, in the running app only.
    @ObservationIgnored var clock: Task<Void, Never>?

    deinit {
        clock?.cancel()
    }

    private func rebuildIndex() {
        let ordered = items.sorted { ($0.sendAt, $0.setAt) < ($1.sendAt, $1.setAt) }
        cachedSorted = ordered
        var byID: [String: ScheduledEmail] = Dictionary(minimumCapacity: items.count)
        for item in items { byID[item.id] = item }
        cachedByID = byID
        var replies: [String: ScheduledEmail] = [:]
        for item in ordered {
            if let key = item.threadKey, replies[key] == nil {
                replies[key] = item
            }
        }
        cachedReplyByThread = replies
    }

    /// Takes the store and reads what it holds. One left on its way at the last quit may have gone: it waits for a click.
    func use(_ store: ScheduledStore?, launchedAt: Date) {
        self.store = store
        self.launchedAt = launchedAt
        var loaded = store?.load() ?? []
        var changed = false
        for index in loaded.indices where loaded[index].state == .sending {
            loaded[index].state = .failed
            loaded[index].maySent = true
            loaded[index].reason = AppModel.maySentWords + " (Woozy Mail closed while it was sending.)"
            changed = true
        }
        items = loaded
        rebuildIndex()
        if changed { _ = store?.save(items) }
    }

    /// Soonest first.
    var sorted: [ScheduledEmail] {
        _ = items
        return cachedSorted
    }

    func item(_ id: String) -> ScheduledEmail? {
        _ = items
        return cachedByID[id]
    }

    /// The reply scheduled on a thread, if there is one.
    func reply(for key: String) -> ScheduledEmail? {
        _ = items
        return cachedReplyByThread[key]
    }

    /// Adds or replaces one, saved. False (and nothing changed) when it couldn't be saved.
    func put(_ item: ScheduledEmail) -> Bool {
        let before = items
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
        rebuildIndex()
        return persist(or: before)
    }

    /// Adds or replaces one, awaiting durable write on the background I/O queue.
    func putAsync(_ item: ScheduledEmail) async -> Bool {
        let previous = cachedByID[item.id]
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
        rebuildIndex()
        guard let store else { return true }
        let snapshot = items
        if await store.saveAsync(snapshot) { return true }
        if let previous {
            if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = previous } else { items.append(previous) }
        } else {
            items.removeAll { $0.id == item.id }
        }
        rebuildIndex()
        return false
    }

    /// Changes one, saved. False (and nothing changed) when it couldn't be saved or isn't there.
    func update(_ id: String, _ change: (inout ScheduledEmail) -> Void) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let before = items
        change(&items[index])
        rebuildIndex()
        return persist(or: before)
    }

    /// Changes one, awaiting durable write on the background I/O queue.
    func updateAsync(_ id: String, _ change: (inout ScheduledEmail) -> Void) async -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        let previous = items[index]
        change(&items[index])
        rebuildIndex()
        guard let store else { return true }
        let snapshot = items
        if await store.saveAsync(snapshot) { return true }
        if let current = items.firstIndex(where: { $0.id == id }) { items[current] = previous }
        rebuildIndex()
        return false
    }

    /// Takes one out, saved. Its file copies stay: Edit and Cancel hand them back to the draft.
    func remove(_ id: String) -> Bool {
        guard cachedByID[id] != nil else { return false }
        let before = items
        items.removeAll { $0.id == id }
        rebuildIndex()
        return persist(or: before)
    }

    /// One that has gone: out of the list, and its file copies with it.
    func sent(_ id: String) {
        _ = remove(id)
        store?.removeFiles(id: id)
    }

    /// One that has gone: removes from list and deletes copied files on the background I/O queue.
    func sentAsync(_ id: String) async {
        guard let previous = cachedByID[id] else { return }
        items.removeAll { $0.id == id }
        rebuildIndex()
        if let store {
            let snapshot = items
            if !(await store.saveAsync(snapshot)) {
                items.append(previous)
                rebuildIndex()
                return
            }
            await store.removeFilesAsync(id: id)
        }
    }

    /// Copies the files in, or hands them back as they are with no store (the demo and pictures).
    func keep(_ files: [(name: String, url: URL)], id: String) throws -> [ComposeFile] {
        guard let store else { return files.compactMap { ComposeFile(local: $0.url) } }
        return try store.copyFiles(files, id: id)
    }

    /// Copies the files in off the main actor.
    func keepAsync(_ files: [(name: String, url: URL)], id: String) async throws -> [ComposeFile] {
        guard !files.isEmpty else { return [] }
        if let store {
            return try await store.copyFilesAsync(files, id: id)
        }
        return await Task.detached { files.compactMap { ComposeFile(local: $0.url) } }.value
    }

    private func persist(or before: [ScheduledEmail]) -> Bool {
        guard let store else { return true }
        if store.save(items) { return true }
        items = before
        rebuildIndex()
        return false
    }
}

/// The times the Send later menu offers, in local time, and how to say them.
enum SendLaterTimes {
    /// Tomorrow morning (at Settings' "Tomorrow morning is" hour), tomorrow afternoon at 1 pm, and Monday morning when that is
    /// another day. Before 5 am "tomorrow" is still today, as the snooze menu has it.
    static func options(now: Date, morning: Int = 8, afternoon: Int = 13) -> [(label: String, date: Date)] {
        let calendar = LocalTime.calendar
        let today = calendar.startOfDay(for: now)
        let early = calendar.component(.hour, from: now) < 5
        func at(_ hour: Int, daysOn: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: daysOn, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        var options: [(label: String, date: Date)] = [
            (early ? "This morning" : "Tomorrow morning", at(morning, daysOn: early ? 0 : 1)),
            (early ? "This afternoon" : "Tomorrow afternoon", at(afternoon, daysOn: early ? 0 : 1)),
        ]
        let weekday = calendar.component(.weekday, from: now)  // 1 is Sunday, 2 Monday.
        let toMonday = (9 - weekday) % 7
        let monday = at(morning, daysOn: toMonday == 0 ? 7 : toMonday)
        if !options.contains(where: { $0.date == monday }) { options.append(("Monday morning", monday)) }
        return options.filter { $0.date > now }
    }

    /// The picker's first time: the first offer, else a day on.
    static func pickerStart(now: Date, morning: Int = 8) -> Date {
        options(now: now, morning: morning).first?.date ?? now.addingTimeInterval(86_400)
    }

    /// "Fri 12 Dec, 8 am": the exact time an offer means.
    static func exact(_ date: Date, now: Date) -> String {
        "\(Words.weekday(date)) \(Words.dayMonth(date, now: now)), \(Words.clock(date))"
    }

    /// "Sends 5 pm today", "Sends tomorrow 8 am", "Sends Monday 8 am".
    static func sends(_ date: Date, now: Date) -> String { "Sends \(SnoozeTimes.words(date, now: now))" }

    /// "Reply sends Monday 8 am": a thread's line and its row's tooltip.
    static func replySends(_ date: Date, now: Date) -> String { "Reply sends \(SnoozeTimes.words(date, now: now))" }
}
