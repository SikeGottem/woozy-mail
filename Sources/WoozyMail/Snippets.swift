// Local reply snippets kept in ~/.woozy-mail/snippets.json: insert reusable blurbs into a reply or new email in one click or from ⌘K.
import Foundation
import Observation
import WoozyMailCore

/// One reusable reply snippet. Stored locally on this Mac only.
struct ReplySnippet: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var name: String
    var shortcut: String
    var body: String

    init(id: String = UUID().uuidString, name: String, shortcut: String = "", body: String) {
        self.id = id
        self.name = name
        self.shortcut = Self.cleanShortcut(shortcut)
        self.body = body
    }

    /// Normalises a shortcut: trims spaces, keeps a leading ";" when non-empty.
    static func cleanShortcut(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return "" }
        let stripped = trimmed.drop(while: { $0 == ";" })
        guard !stripped.isEmpty else { return "" }
        return ";" + stripped.filter { !$0.isWhitespace }
    }
}

/// Private (0600) JSON store for reply snippets, using serialized off-MainActor writes.
final class SnippetStore: @unchecked Sendable {
    let url: URL
    private let queue = DispatchQueue(label: "com.woozy.mail.snippets", qos: .utility)

    init(url: URL) { self.url = url }

    func load() -> [ReplySnippet] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ReplySnippet].self, from: data)
        else { return [] }
        return decoded
    }

    func saveAsync(_ items: [ReplySnippet]) {
        queue.async { [url] in
            Self.write(items, to: url)
        }
    }

    func saveSync(_ items: [ReplySnippet]) {
        queue.sync { [url] in
            Self.write(items, to: url)
        }
    }

    private static func write(_ items: [ReplySnippet], to url: URL) {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(items)
            let temp = folder.appendingPathComponent(".snippets-\(UUID().uuidString).tmp")
            FileManager.default.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600])
            defer { try? FileManager.default.removeItem(at: temp) }
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            } else {
                try FileManager.default.moveItem(at: temp, to: url)
            }
        } catch {
            Log.failure("snippets", "save", error)
        }
    }
}

/// Observable book of reply snippets used by Reply, Compose, Settings › Writing and ⌘K.
@Observable @MainActor
final class SnippetBook {
    private(set) var items: [ReplySnippet] = []
    @ObservationIgnored let store: SnippetStore?

    init(store: SnippetStore? = nil, initial: [ReplySnippet]? = nil) {
        self.store = store
        if let initial {
            self.items = initial
        } else if let store {
            self.items = store.load()
        }
    }

    @discardableResult
    func add(name: String, shortcut: String = "", body: String) -> ReplySnippet? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanBody.isEmpty else { return nil }
        let item = ReplySnippet(name: cleanName, shortcut: shortcut, body: cleanBody)
        items.append(item)
        persist()
        return item
    }

    func update(id: String, name: String, shortcut: String, body: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanBody.isEmpty else { return }
        items[index].name = cleanName
        items[index].shortcut = ReplySnippet.cleanShortcut(shortcut)
        items[index].body = cleanBody
        persist()
    }

    func remove(id: String) {
        guard items.contains(where: { $0.id == id }) else { return }
        items.removeAll { $0.id == id }
        persist()
    }

    func item(id: String) -> ReplySnippet? {
        items.first { $0.id == id }
    }

    /// Expands a trailing `;shortcut ` (or `;shortcut\n`) when the user types a snippet shortcut followed by whitespace.
    func expandTrailingShortcut(in text: String) -> (updated: String, snippet: ReplySnippet)? {
        guard let trigger = text.last, trigger == " " || trigger == "\n" else { return nil }
        let withoutTrigger = text.dropLast()
        // Find the last whitespace boundary before the token.
        let tokenStart = withoutTrigger.lastIndex(where: { $0.isWhitespace }).map { withoutTrigger.index(after: $0) } ?? withoutTrigger.startIndex
        let token = String(withoutTrigger[tokenStart...]).lowercased()
        guard token.hasPrefix(";"), token.count >= 2 else { return nil }
        guard let match = items.first(where: { !$0.shortcut.isEmpty && $0.shortcut == token }) else { return nil }
        let prefix = String(withoutTrigger[..<tokenStart])
        let suffix = trigger == "\n" ? "\n" : ""
        return (prefix + match.body + suffix, match)
    }

    /// Inserts `snippetBody` into `existing` above any attached email signature, keeping clean blank-line separation.
    static func insert(_ snippetBody: String, into existing: String, signature: String?) -> String {
        let parts = SignatureText.split(existing)
        let currentWords = parts.words.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanInsert = snippetBody.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined: String
        if currentWords.isEmpty {
            combined = cleanInsert
        } else {
            combined = currentWords + "\n\n" + cleanInsert
        }
        if !parts.tail.isEmpty {
            let separator = parts.tail.hasPrefix("\n") ? "" : "\n\n"
            return combined + separator + parts.tail
        }
        return SignatureText.attach(combined, signature: signature)
    }

    func flush() {
        store?.saveSync(items)
    }

    private func persist() {
        store?.saveAsync(items)
    }
}
