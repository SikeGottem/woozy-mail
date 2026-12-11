// Mark as handled: an email leaves Needs you for Just for reading without being archived, its reply written ahead goes and is not written again, and the mark is kept in a private file until someone writes on the thread again.
import Foundation
import WoozyMailCore

/// One mark: the newest incoming message it covers, and when it was made.
struct HandledMark: Codable, Equatable, Sendable {
    var messageID: String
    var markedAt: Date
}

/// `handled.json` in the app's own folder. Loading never throws; saving writes a private file in one step, and saving no marks
/// removes it.
struct HandledStore: Sendable {
    private static let ioQueue = DispatchQueue(label: "woozy-mail.handled-io", qos: .utility)

    let url: URL
    let asyncWrites: Bool

    init(url: URL, asyncWrites: Bool = false) {
        self.url = url
        self.asyncWrites = asyncWrites
    }

    static func inFolder(_ folder: URL, asyncWrites: Bool = false) -> HandledStore {
        HandledStore(url: folder.appendingPathComponent("handled.json"), asyncWrites: asyncWrites)
    }

    func load() -> [String: HandledMark] {
        Self.ioQueue.sync {
            guard let data = try? Data(contentsOf: url) else { return [:] }
            return (try? JSONDecoder().decode([String: HandledMark].self, from: data)) ?? [:]
        }
    }

    func save(_ marks: [String: HandledMark]) {
        if asyncWrites {
            Self.ioQueue.async { saveSync(marks) }
        } else {
            Self.ioQueue.sync { saveSync(marks) }
        }
    }

    /// Waits for any queued background write to complete (called on quit).
    func flush() {
        Self.ioQueue.sync {}
    }

    private func saveSync(_ marks: [String: HandledMark]) {
        let manager = FileManager.default
        guard !marks.isEmpty else {
            try? manager.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(marks).write(to: url, options: [.atomic])
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            Log.failure("handled", "the emails marked handled were not saved", error)
        }
    }
}

extension AppModel {
    /// The row with his mark on it, when he made one.
    func withHandled(_ row: InboxRow) -> InboxRow {
        guard let mark = handledMarks[row.id] else { return row }
        var row = row
        row.handled = mark.messageID
        return row
    }

    /// Mark as handled applies to an email under Needs you; Mark as not handled to one he marked. Neither to mail out of the inbox.
    func canToggleHandled(_ key: String) -> Bool {
        guard !isArchived(key), !hiddenKeys.contains(key), let row = row(key) else { return false }
        return row.isHandled || needsYou(row)
    }

    /// H, the menus and the command bar: one or the other, whichever applies.
    func toggleHandled(_ key: String) {
        if row(key)?.isHandled == true { markNotHandled(key) } else { markHandled(key) }
    }

    /// Moves the email from Needs you to Just for reading at once. Nothing is archived and nothing reaches the mailbox. A reply
    /// written ahead for it goes, and none is written while the mark holds; a reply he typed himself is left alone. Undo puts
    /// both back.
    func markHandled(_ key: String) {
        guard canToggleHandled(key), let row = row(key), !row.isHandled, let incoming = row.thread.lastIncoming else { return }
        let ahead = predrafts[key]
        predrafts[key] = nil
        setHandled(key, HandledMark(messageID: incoming.id, markedAt: now))
        showToast("Marked \(firstName(incoming.from))'s email as handled", action: Verb.undo, duration: undoTime) { [weak self] in
            guard let self else { return }
            self.setHandled(key, nil)
            if let ahead, self.predrafts[key] == nil { self.predrafts[key] = ahead }
            self.schedulePredrafts()
        }
    }

    /// Back under Needs you; a reply may be written ahead for it again.
    func markNotHandled(_ key: String) {
        guard let row = row(key), row.isHandled, let mark = handledMarks[key] else { return }
        setHandled(key, nil)
        schedulePredrafts()
        let name = row.thread.lastIncoming.map { firstName($0.from) } ?? row.senderName
        showToast("\(name)'s email needs you again", action: Verb.undo, duration: undoTime) { [weak self] in
            guard let self else { return }
            self.predrafts[key] = nil
            self.setHandled(key, mark)
        }
    }

    /// Writes one mark, or takes it away, and keeps the file in step.
    func setHandled(_ key: String, _ mark: HandledMark?) {
        handledMarks[key] = mark
        handledStore?.save(handledMarks)
    }

    /// Drops marks a newer message from someone else has left behind. Marks on mail not in this snapshot (snoozed, out of the
    /// fetch) are kept for when it comes back.
    func pruneHandled(_ next: InboxSnapshot) {
        guard !handledMarks.isEmpty else { return }
        let newest = Dictionary((next.rows + next.snoozed).map { ($0.id, $0.thread.lastIncoming?.id) }, uniquingKeysWith: { first, _ in first })
        let stale = handledMarks.filter { key, mark in newest[key].map { $0 != mark.messageID } ?? false }.map(\.key)
        guard !stale.isEmpty else { return }
        for key in stale { handledMarks[key] = nil }
        handledStore?.save(handledMarks)
    }
}
