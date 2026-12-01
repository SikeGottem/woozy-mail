// Keeps unsent writing across a quit: replies left on their emails and the new email being written, in one private JSON file in the app's own folder, written about a second after typing stops and read back at launch.
import Foundation
import Observation
import WoozyMailCore

/// Everything unsent, as it is saved.
struct SavedDrafts: Codable, Equatable {
    struct Reply: Codable, Equatable {
        var text: String
        var replyAll: Bool
        var files: [ComposeFile]
        /// The newest incoming message when it was written, and whether a send of it ended with no clear answer. Both are
        /// missing from files written before they were kept.
        var answering: String? = nil
        var maySent: Bool? = nil
    }

    struct NewEmail: Codable, Equatable {
        var accountID: String
        var to: String, cc: String, bcc: String
        var showsCc: Bool, showsBcc: Bool
        var subject: String, body: String, line: String
        var files: [ComposeFile]
    }

    /// Replies by thread key.
    var replies: [String: Reply] = [:]
    var newEmail: NewEmail?

    var isEmpty: Bool { replies.isEmpty && newEmail == nil }
}

/// The file. Loading never throws; saving writes a private file in one step, and saving nothing removes it.
struct DraftStore: Sendable {
    let url: URL

    init(url: URL) { self.url = url }

    /// `drafts.json` in the app's own folder.
    static func inFolder(_ folder: URL) -> DraftStore { DraftStore(url: folder.appendingPathComponent("drafts.json")) }

    func load() -> SavedDrafts? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SavedDrafts.self, from: data)
    }

    func save(_ drafts: SavedDrafts) {
        let manager = FileManager.default
        guard !drafts.isEmpty else {
            try? manager.removeItem(at: url)
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(drafts) else { Log.failure("drafts", "unsent writing could not be put into a file"); return }
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard manager.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            // The one failure here that can lose words: what he has typed and not sent is not on disk.
            Log.failure("drafts", "unsent writing was not saved to disk")
            return
        }
        if manager.fileExists(atPath: url.path) {
            _ = try? manager.replaceItemAt(url, withItemAt: temporary)
        } else {
            try? manager.moveItem(at: temporary, to: url)
        }
        try? manager.removeItem(at: temporary)
    }
}

extension AppModel {
    /// Everything unsent right now: replies left on their emails, the reply open in the pane, replies held for Undo send, and the
    /// new email being written.
    var unsentDrafts: SavedDrafts {
        var saved = SavedDrafts()
        for (key, kept) in parkedDraftsForSaving { saved.replies[key] = .init(text: kept.text, replyAll: kept.replyAll, files: kept.files, answering: kept.answering, maySent: kept.maySent ? true : nil)
        }
        if !compose.isEmpty {
            saved.newEmail = .init(accountID: compose.accountID, to: compose.to, cc: compose.cc, bcc: compose.bcc, showsCc: compose.showsCc,
                                   showsBcc: compose.showsBcc, subject: compose.subject, body: compose.body, line: compose.line, files: compose.files)
        }
        if let waiting = compose.heldFields ?? compose.delivering ?? compose.failedFields { saved.newEmail = saved.newEmail ?? waiting }
        return saved
    }

    /// Reads what was kept at the last quit back in.
    func loadDrafts() {
        guard let saved = draftStore?.load() else { return }
        for (key, reply) in saved.replies { keepDraft(ParkedDraft(text: reply.text, replyAll: reply.replyAll, files: reply.files, answering: reply.answering, maySent: reply.maySent ?? false), for: key)
        }
        if let email = saved.newEmail, compose.isEmpty { compose.restore(email) }
    }

    /// Writes the unsent drafts now (on quit), instead of after the usual pause.
    func saveDraftsNow() {
        draftSaveTask?.cancel()
        draftSaveTask = nil
        draftStore?.save(unsentDrafts)
    }

    /// Watches the unsent drafts and saves them about a second after they stop changing. Started once, only with a store.
    func watchDrafts() {
        guard draftStore != nil else { return }
        withObservationTracking { _ = unsentDrafts } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.scheduleDraftSave()
                self.watchDrafts()
            }
        }
    }

    private func scheduleDraftSave() {
        draftSaveTask?.cancel()
        let delay = draftSaveDelay
        draftSaveTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.draftStore?.save(self.unsentDrafts)
        }
    }
}

extension ComposeModel {
    /// Puts a kept new email back, closed: New email opens it as it was.
    func restore(_ email: SavedDrafts.NewEmail) {
        accountID = email.accountID
        to = email.to; cc = email.cc; bcc = email.bcc
        showsCc = email.showsCc; showsBcc = email.showsBcc
        subject = email.subject; body = email.body; line = email.line
        files = email.files
    }
}
