// Email signatures: one plain-text signature per account kept under "signatures" in accounts.json, and the pure text rules that put it under a new email, reply or forward, swap it when From changes, and keep an AI sign-off from doubling it.
import Foundation
import WoozyMailCore
import WoozyMailOutlook

/// The signature text rules. Nothing here touches a file or a model: every function takes text and returns text.
///
/// A signature goes under the words as `"\n\n-- \n" + signature` (the old "dash dash space" line every mail client knows). That
/// exact block is what is found again to swap or strip, so words the user wrote are never guessed at.
enum SignatureText {
    /// The line that starts a signature, with its trailing space.
    static let mark = "-- "

    /// A signature as it is kept: line endings plain, edges trimmed, nil when nothing is left.
    /// Avoids compiling a regex per line on every Compose/Draft keystroke.
    static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Substring in
            var end = line.endIndex
            while end > line.startIndex {
                let prev = line.index(before: end)
                if line[prev].isWhitespace { end = prev } else { break }
            }
            return line[..<end]
        }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// What goes into the box for a signature: a blank line, the mark, the signature.
    static func block(_ signature: String) -> String { "\n\n\(mark)\n\(signature)" }

    /// True when the text already holds a signature mark line, whoever's it is.
    static func hasMark(_ text: String) -> Bool {
        text.hasPrefix("\(mark)\n") || text.contains("\n\(mark)\n") || text.hasSuffix("\n\(mark)")
    }

    /// The words with the signature added under them, once. Unchanged when it is already there (or any signature is), or when
    /// there is none to add. Only for text that is fresh or written by the model: never for words a person has been editing.
    static func attach(_ text: String, signature: String?) -> String {
        guard let signature = clean(signature), !hasMark(text) else { return text }
        let words = text.replacingOccurrences(of: "\\s+\\z", with: "", options: .regularExpression)
        return words + block(signature)
    }

    /// A forward: the signature sits between the user's own words and the forwarded block, which `ForwardText.make` begins with
    /// two line breaks.
    static func attachToForward(_ forwarded: String, signature: String?) -> String {
        guard let signature = clean(signature) else { return forwarded }
        return block(signature) + forwarded
    }

    /// The text without that signature's block. Exact: a signature the user has edited is theirs and stays.
    static func strip(_ text: String, signature: String?) -> String {
        guard let signature = clean(signature) else { return text }
        return text.replacingOccurrences(of: block(signature), with: "")
    }

    /// A reply split at its signature: the words above and the block (the mark line and all under it, possibly one the user
    /// edited), or no block at all. For text where the signature is last, as in a reply.
    static func split(_ text: String) -> (words: String, tail: String) {
        if text.hasPrefix("\(mark)\n") { return ("", text) }
        guard let at = text.range(of: "\n\(mark)\n", options: .backwards) else { return (text, "") }
        let words = String(text[..<at.lowerBound]).replacingOccurrences(of: "\\s+\\z", with: "", options: .regularExpression)
        return (words, "\n\n" + String(text[at.lowerBound...].dropFirst()))
    }

    /// True when there is something written besides the signature.
    static func hasWords(_ text: String, signature: String?) -> Bool {
        !strip(text, signature: signature).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The account changed: the old account's block, if it is still there exactly, becomes the new one's (or goes, when the new
    /// account has none). Text with no signature and no words gets the new one. Anything else is left alone.
    static func swap(_ text: String, from old: String?, to new: String?) -> String {
        if let old = clean(old), let range = text.range(of: block(old)) {
            var swapped = text
            swapped.replaceSubrange(range, with: clean(new).map(block) ?? "")
            return swapped
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return attach("", signature: new) }
        return text
    }

    /// A draft the model wrote, finished with the user's signature. With a signature, the model's own name under its closing
    /// phrase is dropped ("Cheers,\nAlex C" becomes "Cheers,"), then the signature goes under it. Without one the draft is as
    /// written.
    static func finish(_ draft: String, signature: String?, profile: VoiceProfile) -> String {
        guard let signature = clean(signature) else { return draft }
        var text = draft
        // Written before and kept as a draft by the model: its old signature goes first, so there is exactly one.
        if let at = text.range(of: "\n\(mark)\n", options: .backwards) { text = String(text[..<at.lowerBound]) }
        else if text.hasPrefix("\(mark)\n") { text = "" }
        return attach(dropSignOffName(text, profile: profile), signature: signature)
    }

    /// The closing phrase kept and the name under it dropped, for the sign-offs the profile has and the two-line shape any
    /// sign-off takes. Only a last paragraph that reads as a sign-off is touched; a sentence of the reply never is.
    static func dropSignOffName(_ text: String, profile: VoiceProfile) -> String {
        let trimmed = text.replacingOccurrences(of: "\\s+\\z", with: "", options: .regularExpression)
        var lines = trimmed.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let blank = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return trimmed }
        let start = blank + 1
        let paragraph = Array(lines[start...])
        // The first paragraph is the greeting, never a sign-off.
        guard start > 0, !paragraph.isEmpty, paragraph.count <= 3 else { return trimmed }
        func flat(_ s: String) -> String { SetupState.oneLine(s).lowercased() }
        func phrase(of signOff: String) -> String { signOff.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? signOff }
        if paragraph.count == 1 {
            let line = paragraph[0]
            // "Cheers, Alex C" on one line: the profile's sign-offs, in either shape.
            for signOff in [profile.casualSignOff, profile.formalSignOff] where flat(line) == flat(signOff) {
                lines[start] = phrase(of: signOff).hasSuffix(",") ? phrase(of: signOff) : line
                return lines.joined(separator: "\n")
            }
            return trimmed
        }
        let first = paragraph[0].trimmingCharacters(in: .whitespaces)
        let greetings = ["hi", "hello", "hey", "dear", "good", "morning", "thanks for"]
        guard first.hasSuffix(","), first.count <= 30, !greetings.contains(where: { first.lowercased().hasPrefix($0) }) else { return trimmed }
        let rest = paragraph.dropFirst().map { $0.trimmingCharacters(in: .whitespaces) }
        let looksLikeName = rest.allSatisfy { !$0.isEmpty && $0.count <= 40 && $0.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?:;")) == nil }
        guard looksLikeName else { return trimmed }
        lines.removeSubrange((start + 1)...)
        return lines.joined(separator: "\n")
    }
}

/// Where signatures are kept: a "signatures" object in accounts.json, account address (lowercased) to text. The three account
/// writers keep every top-level key they don't own, so a signature survives a rename or a new colour.
struct SignatureStore {
    var home: URL

    private var url: URL { OutlookAccounts.file(home: home) }

    /// Every saved signature, by account id. Empty when the file or the key is missing or unreadable.
    func all() -> [String: String] {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kept = root["signatures"] as? [String: Any] else { return [:] }
        var found: [String: String] = [:]
        for (id, value) in kept {
            if let text = SignatureText.clean(value as? String) { found[id.lowercased()] = text }
        }
        return found
    }

    func signature(for accountID: String) -> String? { all()[accountID.lowercased()] }

    /// Keeps (or, for blank text, clears) one account's signature, leaving every other key in the file as it was.
    func set(_ text: String, for accountID: String) throws {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: url), !data.isEmpty {
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw MailError("accounts.json is not a JSON object.")
            }
            root = object
        }
        var kept = root["signatures"] as? [String: Any] ?? [:]
        let id = accountID.lowercased()
        kept[id] = SignatureText.clean(text)
        root["signatures"] = kept.isEmpty ? nil : kept
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }
}

extension Notification.Name {
    /// Posted when a signature is saved, so what the app has read of them is read again.
    static let signaturesChanged = Notification.Name("WoozyMailSignaturesChanged")
}

/// What the running app reads signatures through: the file is read once, and again after a save.
final class SignatureCache: @unchecked Sendable {
    private let store: SignatureStore
    private let lock = NSLock()
    private var kept: [String: String]?
    private var observer: NSObjectProtocol?

    init(home: URL) {
        store = SignatureStore(home: home)
        observer = NotificationCenter.default.addObserver(forName: .signaturesChanged, object: nil, queue: nil) { [weak self] _ in
            self?.lock.lock(); self?.kept = nil; self?.lock.unlock()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    func signature(for accountID: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        if kept == nil { kept = store.all() }
        return kept?[accountID.lowercased()]
    }
}

extension AppModel {
    /// The signature the open reply goes out with: the account the email came to.
    /// Uses `openDraftAccountID` cached when `startDraft()` opened so `watchDrafts()` does not observe all row arrays.
    var replySignature: String? {
        if pane == .draft, let cached = openDraftAccountID { return signature(cached) }
        guard let key = openKey, let account = row(key)?.thread.accountID else { return nil }
        return signature(account)
    }

    /// True when the reply holds words besides its signature.
    var draftHasWords: Bool { SignatureText.hasWords(draft.text, signature: replySignature) }

    /// A reply the model wrote, signed: its own name block gives way to the signature.
    func signedDraft(_ text: String, accountID: String?) -> String {
        SignatureText.finish(text, signature: accountID.flatMap(signature), profile: currentProfile())
    }
}
