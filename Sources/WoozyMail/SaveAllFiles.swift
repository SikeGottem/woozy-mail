// Save all: every file of one message, fetched as needed and copied into a folder the user picks, with one line saying how it went.
import AppKit
import SwiftUI
import Foundation
import WoozyMailCore

extension AppModel {
    /// Asks for a folder, then saves every file there. Only from a click on Save all.
    func saveAllFiles(_ attachments: [MailAttachment], in key: String) {
        FilePanels.chooseFolder { [weak self] folder in
            guard let self else { return }
            Task { await self.saveAll(attachments, in: key, to: folder) }
        }
    }

    /// Fetches each file not fetched yet and copies it into `folder`, never over a file already there. Says once how it went:
    /// "Saved 3 files to Proofs", or which files didn't save. A file that failed is never named in a way that hides it.
    func saveAll(_ attachments: [MailAttachment], in key: String, to folder: URL) async {
        guard !attachments.isEmpty, !savingAllKeys.contains(key) else { return }
        savingAllKeys.insert(key)
        defer { savingAllKeys.remove(key) }
        var saved = 0
        var failed: [String] = []
        for attachment in attachments {
            let fileKey = Self.fileKey(attachment)
            do {
                let url: URL
                if let ready = fetchedFiles[fileKey], FileManager.default.fileExists(atPath: ready.path) {
                    url = ready
                } else {
                    fetchingFiles.insert(fileKey)
                    defer { fetchingFiles.remove(fileKey) }
                    url = try await service.attachment(threadKey: key, messageID: attachment.messageID, attachmentID: attachment.id, name: attachment.name)
                    fetchedFiles[fileKey] = url
                }
                // The fetched file's name has already been made safe; the email's own name for it is never used as a path.
                try FileManager.default.copyItem(at: url, to: Self.freeName(for: url.lastPathComponent, in: folder))
                saved += 1
            } catch {
                failed.append(attachment.name)
            }
        }
        showToast(Self.saveAllWords(saved: saved, failed: failed, folder: folder.lastPathComponent), duration: .seconds(failed.isEmpty ? 2.6 : 5))
    }

    /// "Saved 3 files to Proofs", "Saved 2 of 3 to Proofs. Couldn't save plan.pdf", "Couldn't save plan.pdf or notes.txt".
    static func saveAllWords(saved: Int, failed: [String], folder: String) -> String {
        let total = saved + failed.count
        let names: String = {
            switch failed.count {
            case 0: ""
            case 1: failed[0]
            case 2: "\(failed[0]) or \(failed[1])"
            default: "\(failed[0]), \(failed[1]) or \(failed.count - 2) more"
            }
        }()
        if failed.isEmpty { return saved == 1 ? "Saved 1 file to \(folder)" : "Saved \(saved) files to \(folder)" }
        if saved == 0 { return "Couldn't save \(names)" }
        return "Saved \(saved) of \(total) to \(folder). Couldn't save \(names)"
    }
}

extension FilePanels {
    /// Lets the user pick one folder to save into.
    static func chooseFolder(_ done: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save here"
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window) { answer in if answer == .OK, let url = panel.url { done(url) } }
        } else if panel.runModal() == .OK, let url = panel.url {
            done(url)
        }
    }
}

/// "Save all" after a message's file chips, when it has two or more: picks a folder, then saves each file there.
struct SaveAllButton: View {
    @Bindable var model: AppModel
    var attachments: [MailAttachment]
    var threadKey: String

    var body: some View {
        let saving = model.savingAllKeys.contains(threadKey)
        TextButton(title: saving ? "Saving…" : "Save all", tone: .accent, icon: "square.and.arrow.down", busy: saving,
                   help: "Save all \(attachments.count) files to a folder") {
            model.saveAllFiles(attachments, in: threadKey)
        }
        .accessibilityHint("Asks where, then saves every file")
    }
}
