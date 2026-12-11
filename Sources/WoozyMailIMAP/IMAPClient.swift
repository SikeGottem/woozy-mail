// A small IMAP4rev1 client over one secure connection: STARTTLS done safely, sign-in with PLAIN or LOGIN, and the commands the provider needs (select, search, fetch, store, move, list, create, append, thread).
import Foundation
import WoozyMailCore

/// A piece of a command: words, or a string sent as a literal so it can hold any bytes but CR LF in a quoted form.
enum CommandPiece {
    case text(String)
    case literal(Data)
}

struct UntaggedResponse: Sendable {
    /// Everything after "* ", parsed.
    var values: [IMAPValue]
    /// The first word after "* " in upper case, or the second when the first is a number ("EXISTS", "FETCH").
    var kind: String {
        guard let first = values.first?.text else { return "" }
        if Int(first) != nil, values.count > 1, let second = values[1].text { return second.uppercased() }
        return first.uppercased()
    }
    var number: Int? { values.first?.int }
    /// The text of a status response, e.g. "OK [UIDVALIDITY 3] UIDs valid".
    var line: String
}

struct CommandResult: Sendable {
    var untagged: [UntaggedResponse]
    var status: String
    var text: String
}

/// What an IMAP server refused, kept apart from transport failures so the provider can say which it was.
struct IMAPRefusal: Error, LocalizedError {
    var command: String
    var status: String
    var text: String
    var errorDescription: String? { "The mail server refused \(command.lowercased()): \(text)" }
}

final class IMAPClient: @unchecked Sendable {
    let settings: ServerSettings
    private let connection: SecureConnection
    private(set) var capabilities: Set<String> = []
    private var tag = 0
    private var selected: (name: String, readOnly: Bool, info: MailboxInfo)?
    var selectedMailbox: String? { selected?.name }
    /// Whether the server's most recently inspected mailbox advertised `PERMANENTFLAGS (\*)`.
    private(set) var lastKnownSupportsCustomKeywords: Bool?
    /// True when the server's greeting said the session is already signed in (PREAUTH over TLS).
    private var preauthenticated = false

    /// How much one answer may hold. Before TLS anything the server says could come from anyone on the way, so only a few
    /// short lines are read; after it the caps are large but still finite.
    struct Limits {
        var line: Int
        var bytes: Int
        var untagged: Int
    }
    static let plainLimits = Limits(line: 4_096, bytes: 8_192, untagged: 32)
    static let secureLimits = Limits(line: 1_000_000, bytes: 16_000_000, untagged: 100_000)
    /// The most one FETCH may bring back, whatever was asked for.
    static let fetchCap = 64_000_000

    private var limits: Limits { connection.isSecure ? Self.secureLimits : Self.plainLimits }

    /// The whole of one command and its answer must be over in this time: the read timeout, times ten once secure.
    private var commandDeadline: TimeInterval { connection.isSecure ? connection.timeout * 10 : connection.timeout }

    struct TooMuch: Error, LocalizedError {
        var errorDescription: String? { "The mail server sent far more than was asked for, so Woozy Mail stopped reading." }
    }

    struct MailboxInfo: Sendable, Equatable {
        var exists: Int
        var uidValidity: Int
        var uidNext: Int?
        var permanentFlags: Set<String> = []
        var supportsCustomKeywords: Bool { permanentFlags.contains("\\*") }
    }

    private init(settings: ServerSettings, connection: SecureConnection) {
        self.settings = settings
        self.connection = connection
    }

    /// Connects, secures, signs in. Nothing that could identify the user goes out before TLS is up and the certificate passed.
    static func connect(_ settings: ServerSettings, password: Secret, timeout: TimeInterval = 30, trust: TrustPolicy = .system) async throws -> IMAPClient {
        guard settings.isUsable else { throw MailError("The IMAP server settings are incomplete.") }
        let connection = SecureConnection(host: settings.host, port: settings.port, security: settings.security, timeout: timeout, trust: trust)
        let client = IMAPClient(settings: settings, connection: connection)
        do {
            try await client.open()
            try await client.signIn(password)
            return client
        } catch {
            connection.close()
            throw error
        }
    }

    private func open() async throws {
        var budget = Self.plainLimits.bytes
        var discard = 0
        var budgetExceeded = false
        guard let greeting = try await connection.within(connection.timeout, {
            try await readResponse(budget: &budget, discard: &discard, budgetExceeded: &budgetExceeded)
        }), !budgetExceeded else {
            connection.close()
            throw TooMuch()
        }
        let words = String(decoding: greeting, as: UTF8.self)
        let upper = words.uppercased()
        if upper.hasPrefix("* BYE") { throw MailError("\(settings.host) turned the connection away.") }
        switch settings.security {
        case .tls:
            guard upper.hasPrefix("* OK") || upper.hasPrefix("* PREAUTH") else { throw MailError("\(settings.host) doesn't look like an IMAP server.") }
            // Already signed in by the server itself: no password is sent at all.
            preauthenticated = upper.hasPrefix("* PREAUTH")
        case .startTLS:
            // PREAUTH on a plain connection would mean working with no TLS at all.
            guard upper.hasPrefix("* OK") else {
                throw MailError("\(settings.host) won't start a secure connection, so Woozy Mail didn't sign in.")
            }
            let before = try await command([.text("CAPABILITY")], beforeTLS: true)
            let offered = Self.capabilities(in: before)
            guard offered.contains("STARTTLS") else {
                throw MailError("\(settings.host) doesn't offer STARTTLS on port \(settings.port), so Woozy Mail didn't sign in. Try SSL/TLS on port 993.")
            }
            let answer = try await command([.text("STARTTLS")], beforeTLS: true, throwing: false)
            guard answer.status == "OK" else {
                throw MailError("\(settings.host) wouldn't start a secure connection, so Woozy Mail didn't sign in.")
            }
            try connection.upgradeToTLS()
        }
        // What was said before TLS is not trusted: ask again over the secure connection.
        capabilities = Self.capabilities(in: try await command([.text("CAPABILITY")]))
        guard connection.isSecure else { throw MailError("Couldn't confirm a secure connection to \(settings.host).") }
    }

    private func signIn(_ password: Secret) async throws {
        guard connection.isSecure else { throw MailError("Couldn't confirm a secure connection to \(settings.host).") }
        if preauthenticated { return }
        let result: CommandResult
        if capabilities.contains("AUTH=PLAIN") {
            let token = Data("\0\(settings.username)\0\(password.reveal())".utf8).base64EncodedString()
            if capabilities.contains("SASL-IR") {
                result = try await command([.text("AUTHENTICATE PLAIN \(token)")], throwing: false)
            } else {
                result = try await authenticateWithContinuation(token)
            }
        } else if !capabilities.contains("LOGINDISABLED") {
            result = try await command([.text("LOGIN ")] + argument(settings.username) + [.text(" ")] + argument(password.reveal()), throwing: false)
        } else {
            throw MailError("\(settings.host) doesn't offer a password sign-in Woozy Mail can use. It may need OAuth, which isn't supported.")
        }
        guard result.status == "OK" else {
            // The server's words are not repeated: some echo what they were sent.
            throw MailError("\(settings.host) \(Self.authFailureReason)")
        }
        capabilities = Self.capabilities(in: try await command([.text("CAPABILITY")]))
    }

    static let authFailureReason = "didn't accept the username or app password. Check them, and that IMAP is turned on for the account."

    static func isAuthFailure(_ error: Error) -> Bool {
        (error as? MailError)?.message.contains(authFailureReason) == true
    }

    private func authenticateWithContinuation(_ token: String) async throws -> CommandResult {
        tag += 1
        let label = "W\(tag)"
        var budget = limits.bytes
        var discard = 0
        var budgetExceeded = false
        var sent = false
        return try await connection.within(commandDeadline) {
        try await connection.write(Data("\(label) AUTHENTICATE PLAIN\r\n".utf8))
        while true {
            guard let response = try await readResponse(budget: &budget, discard: &discard, budgetExceeded: &budgetExceeded), !budgetExceeded else {
                connection.close()
                throw TooMuch()
            }
            if response.first == UInt8(ascii: "+") {
                // The token goes once. A second "+" is a server asking for more than PLAIN needs: cancel the exchange.
                try await connection.write(Data((sent ? "*" : token).utf8) + Data("\r\n".utf8))
                sent = true
                continue
            }
            if response.first == UInt8(ascii: "*") { continue }
            let text = String(decoding: response, as: UTF8.self)
            let parts = text.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.first == label else { continue }
            return CommandResult(untagged: [], status: parts.count > 1 ? parts[1].uppercased() : "BAD", text: "")
        }
        }
    }

    // MARK: Commands

    /// A string argument: quoted when it is plain ASCII, else a literal. Never anything with CR, LF or NUL.
    func argument(_ text: String) throws -> [CommandPiece] {
        guard !IMAPWire.containsForbidden(text) else { throw MailError("That text can't be sent to the mail server.") }
        if IMAPWire.needsLiteral(text) { return [.literal(Data(text.utf8))] }
        return [.text(try IMAPWire.quoted(text))]
    }

    /// A mailbox name exactly as the server spelled it in LIST (already in its own encoding).
    func mailboxArgument(_ name: String) throws -> [CommandPiece] { try argument(name) }

    /// Sends one command and reads until its tagged answer. Throws `IMAPRefusal` on NO or BAD unless `throwing` is false.
    @discardableResult
    /// `expectedBytes` is how much this command sends or brings back when that is a lot (an APPEND, an attachment): its
    /// deadline grows by a second for each 100 KB, so a slow but working link isn't cut off.
    func command(_ pieces: [CommandPiece], beforeTLS: Bool = false, throwing: Bool = true, maxBytes: Int? = nil,
                 expectedBytes: Int = 0) async throws -> CommandResult {
        try await connection.within(commandDeadline + Double(max(0, expectedBytes)) / 100_000) {
            try await exchange(pieces, beforeTLS: beforeTLS, throwing: throwing, maxBytes: maxBytes)
        }
    }

    private func exchange(_ pieces: [CommandPiece], beforeTLS: Bool, throwing: Bool, maxBytes: Int?) async throws -> CommandResult {
        let limits = self.limits
        var budget = min(maxBytes ?? limits.bytes, connection.isSecure ? Self.fetchCap : limits.bytes)
        var discard = Self.discardCap
        // An answer too big or nested too deep is read past and dropped, so the connection stays in step, and the command
        // then fails with that reason: the caller can ask again for less (one message at a time).
        var tooMuch = false, tooDeep = false, budgetExceeded = false
        func keep(_ response: Data?, into untagged: inout [UntaggedResponse]) {
            guard let response else { tooMuch = true; return }
            guard untagged.count < limits.untagged else { tooMuch = true; return }
            do { untagged.append(try Self.untagged(response)) } catch { tooDeep = true }
        }
        tag += 1
        let label = "W\(tag)"
        var untagged: [UntaggedResponse] = []
        var pending = Data("\(label) ".utf8)
        let nonSync = capabilities.contains("LITERAL+")
        for piece in pieces {
            switch piece {
            case .text(let text):
                pending.append(Data(text.utf8))
            case .literal(let data):
                pending.append(Data((nonSync ? "{\(data.count)+}" : "{\(data.count)}").utf8))
                pending.append(Data("\r\n".utf8))
                try await connection.write(pending, beforeTLS: beforeTLS)
                pending = Data()
                if !nonSync {
                    // Wait for the go-ahead; anything else first is either news or a refusal.
                    while true {
                        let read = try await readResponse(budget: &budget, discard: &discard, budgetExceeded: &budgetExceeded)
                        if budgetExceeded { tooMuch = true }
                        guard let response = read else { tooMuch = true; continue }
                        if response.first == UInt8(ascii: "+") { break }
                        if response.first == UInt8(ascii: "*") { keep(response, into: &untagged); continue }
                        let result = Self.tagged(response, label: label, untagged: untagged)
                        if let result {
                            if throwing { throw IMAPRefusal(command: Self.verb(pieces), status: result.status, text: Self.short(result.text)) }
                            return result
                        }
                        if budgetExceeded {
                            guard response.count <= discard else { connection.close(); throw TooMuch() }
                            discard -= response.count
                        }
                    }
                }
                pending.append(data)
            }
        }
        pending.append(Data("\r\n".utf8))
        try await connection.write(pending, beforeTLS: beforeTLS)
        while true {
            let read = try await readResponse(budget: &budget, discard: &discard, budgetExceeded: &budgetExceeded)
            if budgetExceeded { tooMuch = true }
            guard let response = read else { keep(nil, into: &untagged); continue }
            if response.first == UInt8(ascii: "*") { keep(response, into: &untagged); continue }
            if response.first == UInt8(ascii: "+") { continue }
            if let result = Self.tagged(response, label: label, untagged: untagged) {
                applyMailboxCounts(from: untagged)
                if tooDeep { throw IMAPWire.TooDeep() }
                if tooMuch { throw TooMuch() }
                if result.status == "BYE" || untagged.contains(where: { $0.kind == "BYE" }) && result.status != "OK" {
                    selected = nil
                    connection.close()
                }
                if throwing && result.status != "OK" {
                    throw IMAPRefusal(command: Self.verb(pieces), status: result.status, text: Self.short(result.text))
                }
                return result
            }
            if budgetExceeded {
                guard response.count <= discard else { connection.close(); throw TooMuch() }
                discard -= response.count
            }
        }
    }

    /// One response with its literals: a line, and when it ends in {n}, n bytes and the rest of the line, and so on. Every
    /// byte counts against `budget`; past it, or past the line cap, reading stops with an error and the connection is dropped.
    /// The most one exchange may read past and drop to stay in step with the server, before it gives up on the connection.
    static let discardCap = 256_000_000

    /// Nil when, over TLS, an untagged answer pushed past `budget`: its bytes were read past (up to `discard` in all) and
    /// dropped, so the next answer starts where it should. Tagged completion lines are NEVER swallowed once `budget < 0` so
    /// `exchange` exits immediately on the tagged response and throws `TooMuch` without stalling. Before TLS, or past `discard`,
    /// the connection is closed instead.
    private func readResponse(budget: inout Int, discard: inout Int, budgetExceeded: inout Bool) async throws -> Data? {
        let limits = self.limits
        let secure = connection.isSecure
        var dropped = false
        // Over TLS an overlong line is read past rather than ending the connection; before TLS it ends it.
        func line() async throws -> Data {
            guard secure else { return try await connection.readLine(maxLength: limits.line) }
            let (text, truncated, skipped) = try await connection.readLine(maxLength: limits.line, skipLimit: max(0, discard))
            if truncated { dropped = true; discard -= skipped }
            return text
        }
        var whole = try await line()
        let isUntagged = whole.first == UInt8(ascii: "*")
        let isContinuation = whole.first == UInt8(ascii: "+")
        budget -= whole.count
        while let n = Self.trailingLiteral(whole) {
            guard n >= 0 else { connection.close(); throw TooMuch() }
            if dropped || budgetExceeded || n > budget {
                guard secure, n <= discard else { connection.close(); throw TooMuch() }
                discard -= n
                try await connection.skip(count: n)
                dropped = true
                budgetExceeded = true
                whole = try await line()
                continue
            }
            whole.append(contentsOf: [13, 10])
            whole.append(try await connection.read(count: n))
            let rest = try await line()
            if dropped { whole = rest; continue }
            whole.append(rest)
            budget -= n + rest.count
        }
        if dropped {
            budgetExceeded = true
            return nil
        }
        // Tagged completion lines (and continuations) are returned even after budget < 0 so exchange always terminates cleanly.
        if !isUntagged && !isContinuation {
            return whole
        }
        if isContinuation {
            return whole
        }
        if budget < 0 || budgetExceeded {
            guard secure else { connection.close(); throw TooMuch() }
            budgetExceeded = true
            guard whole.count <= discard else { connection.close(); throw TooMuch() }
            discard -= whole.count
            return nil
        }
        return whole
    }

    /// The n of a line ending in {n} or {n+}: digits only, so "{-1}" is not a literal at all.
    static func trailingLiteral(_ line: Data) -> Int? {
        guard line.last == UInt8(ascii: "}"), let open = line.lastIndex(of: UInt8(ascii: "{")) else { return nil }
        var inner = String(decoding: line[line.index(after: open)..<line.index(before: line.endIndex)], as: UTF8.self)
        if inner.hasSuffix("+") { inner.removeLast() }
        guard !inner.isEmpty, inner.count <= 10, inner.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(inner)
    }

    private static func untagged(_ response: Data) throws -> UntaggedResponse {
        let body = response.dropFirst(2)
        let lineEnd = body.firstIndex(of: 13) ?? body.endIndex
        return UntaggedResponse(values: try IMAPWire.parse(body), line: String(decoding: body[body.startIndex..<lineEnd], as: UTF8.self))
    }

    private static func tagged(_ response: Data, label: String, untagged: [UntaggedResponse]) -> CommandResult? {
        let text = String(decoding: response, as: UTF8.self)
        let parts = text.split(separator: " ", maxSplits: 2).map(String.init)
        guard parts.first == label else { return nil }
        return CommandResult(untagged: untagged, status: parts.count > 1 ? parts[1].uppercased() : "BAD", text: parts.count > 2 ? parts[2] : "")
    }

    private static func verb(_ pieces: [CommandPiece]) -> String {
        guard case .text(let first)? = pieces.first else { return "the request" }
        let words = first.split(separator: " ").prefix(2)
        return words.first.map(String.init) == "UID" ? words.joined(separator: " ") : String(words.first ?? "")
    }

    private static func short(_ text: String) -> String {
        Log.scrub(String(text.prefix(160)))
    }

    static func capabilities(in result: CommandResult) -> Set<String> {
        var out: Set<String> = []
        for response in result.untagged where response.kind == "CAPABILITY" {
            for value in response.values.dropFirst() { if let word = value.text { out.insert(word.uppercased()) } }
        }
        return out
    }

    // MARK: Mailboxes

    struct ListedMailbox: Sendable, Hashable {
        var name: String
        var attributes: Set<String>
    }

    func list() async throws -> [ListedMailbox] {
        let result = try await command([.text("LIST \"\" \"*\"")])
        return result.untagged.filter { $0.kind == "LIST" }.compactMap { response in
            guard response.values.count >= 4, let raw = response.values[3].text else { return nil }
            let attributes = Set((response.values[1].list ?? []).compactMap { $0.text?.lowercased() })
            // Kept as the server spelled it, and sent back the same way.
            return ListedMailbox(name: raw, attributes: attributes)
        }
    }

    /// Opens a mailbox: read-only (EXAMINE) for reading, so nothing changes by looking, or read-write (SELECT) to change flags or move.
    @discardableResult
    func open(_ mailbox: String, readOnly: Bool) async throws -> MailboxInfo {
        if let selected, selected.name == mailbox, selected.readOnly == readOnly { return try await refresh(selected.info) }
        selected = nil
        let result = try await command([.text(readOnly ? "EXAMINE " : "SELECT ")] + mailboxArgument(mailbox))
        let info = Self.mailboxInfo(result)
        selected = (mailbox, readOnly, info)
        if !readOnly {
            lastKnownSupportsCustomKeywords = info.supportsCustomKeywords
        } else if info.supportsCustomKeywords {
            lastKnownSupportsCustomKeywords = true
        }
        return info
    }

    /// Applies untagged EXISTS and EXPUNGE updates delivered during any command so `selected.info.exists` never drifts.
    private func applyMailboxCounts(from untagged: [UntaggedResponse]) {
        guard var current = selected else { return }
        var changed = false
        for response in untagged {
            if response.kind == "EXISTS", let n = response.number {
                current.info.exists = n
                changed = true
            } else if response.kind == "EXPUNGE" {
                current.info.exists = max(0, current.info.exists - 1)
                changed = true
            }
        }
        if changed { selected = current }
    }

    /// A NOOP picks up new mail in the open mailbox.
    private func refresh(_ info: MailboxInfo) async throws -> MailboxInfo {
        _ = try await command([.text("NOOP")])
        return selected?.info ?? info
    }

    static func mailboxInfo(_ result: CommandResult) -> MailboxInfo {
        var info = MailboxInfo(exists: 0, uidValidity: 0, uidNext: nil)
        for response in result.untagged {
            if response.kind == "EXISTS", let n = response.number { info.exists = n }
            if let value = code("UIDVALIDITY", in: response.line) { info.uidValidity = value }
            if let value = code("UIDNEXT", in: response.line) { info.uidNext = value }
            if let flags = permanentFlags(in: response.line) { info.permanentFlags = flags }
        }
        if let value = code("UIDVALIDITY", in: result.text) { info.uidValidity = value }
        if let flags = permanentFlags(in: result.text) { info.permanentFlags = flags }
        return info
    }

    private static func code(_ name: String, in line: String) -> Int? {
        guard let range = line.range(of: "[\(name) ", options: .caseInsensitive) else { return nil }
        let rest = line[range.upperBound...].prefix { $0.isNumber }
        return Int(rest)
    }

    /// Parses `[PERMANENTFLAGS (...)]` from a SELECT/EXAMINE status line into its flag tokens.
    private static func permanentFlags(in line: String) -> Set<String>? {
        guard let start = line.range(of: "[PERMANENTFLAGS", options: .caseInsensitive) else { return nil }
        let after = line[start.upperBound...]
        guard let closeBracket = after.firstIndex(of: "]") else { return nil }
        let inside = after[..<closeBracket]
        guard let openParen = inside.firstIndex(of: "("),
              let closeParen = inside[openParen...].firstIndex(of: ")"),
              openParen < closeParen else { return nil }
        let body = inside[inside.index(after: openParen)..<closeParen]
        let tokens = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        return Set(tokens)
    }

    /// Makes a mailbox. `mailbox` is a plain name, encoded here.
    func create(_ mailbox: String) async throws {
        try await command([.text("CREATE ")] + argument(IMAPWire.encodeMailbox(mailbox)))
    }

    // MARK: Messages

    func uidSearch(_ criteria: [CommandPiece]) async throws -> [Int] {
        var pieces: [CommandPiece] = [.text("UID SEARCH ")]
        if criteria.contains(where: { if case .literal = $0 { true } else { false } }) { pieces = [.text("UID SEARCH CHARSET UTF-8 ")] }
        let result = try await command(pieces + criteria)
        return result.untagged.filter { $0.kind == "SEARCH" }.flatMap { $0.values.dropFirst().compactMap(\.int) }
    }

    /// FETCH by sequence numbers (`uid: false`) or UIDs. `items` is the parenthesised list without its parentheses.
    /// `maxBytes` caps the whole answer: the size asked for plus room for the wrapping.
    func fetch(_ set: String, items: String, uid: Bool = true, maxBytes: Int = 16_000_000, expectedBytes: Int = 0) async throws -> [FetchItems] {
        guard Self.isSet(set) else { throw MailError("Asked for messages in a form the mail server can't take.") }
        let result = try await command([.text("\(uid ? "UID FETCH" : "FETCH") \(set) (\(items))")], maxBytes: maxBytes, expectedBytes: expectedBytes)
        return result.untagged.filter { $0.kind == "FETCH" }.compactMap { response in
            guard response.values.count >= 3, let list = response.values[2].list else { return nil }
            var items = FetchItems(list)
            items.seq = response.number
            return items
        }
    }

    func store(_ uids: [Int], _ change: String) async throws {
        guard !uids.isEmpty else { return }
        try await command([.text("UID STORE \(Self.set(uids)) \(change)")])
    }

    /// Adds and/or removes custom `$woozy_*` keywords via `UID STORE ... +FLAGS.SILENT` / `-FLAGS.SILENT`.
    /// Unconditionally validates every keyword via `IMAPKeyword.validate` so `\Deleted` and system flags
    /// can never be sent through the label mutation path.
    func storeKeywords(_ uids: [Int], add: [String], remove: [String]) async throws {
        guard !uids.isEmpty else { return }
        let safeAdd = try add.map(IMAPKeyword.validate)
        let safeRemove = try remove.map(IMAPKeyword.validate)
        if !safeAdd.isEmpty {
            try await store(uids, "+FLAGS.SILENT (\(safeAdd.joined(separator: " ")))")
        }
        if !safeRemove.isEmpty {
            try await store(uids, "-FLAGS.SILENT (\(safeRemove.joined(separator: " ")))")
        }
    }

    /// Moves messages to another mailbox. With MOVE it is one step. Without it, only with UIDPLUS: copy, mark just those
    /// originals deleted, and expunge just those UIDs. A plain EXPUNGE would also remove anything else marked deleted in that
    /// mailbox (by another mail app), so with neither extension this refuses rather than risk it.
    /// `alreadyCopied` are UIDs whose copy is already in the target (an earlier move stopped between copy and expunge):
    /// they are not copied again, only finished.
    func move(_ uids: [Int], to mailbox: String, alreadyCopied: Set<Int> = []) async throws {
        guard !uids.isEmpty else { return }
        let set = Self.set(uids)
        if capabilities.contains("MOVE") {
            try await command([.text("UID MOVE \(set) ")] + mailboxArgument(mailbox))
        } else if capabilities.contains("UIDPLUS") {
            let toCopy = uids.filter { !alreadyCopied.contains($0) }
            // A refused COPY throws here, before anything is marked or expunged.
            if !toCopy.isEmpty {
                let copied = try await command([.text("UID COPY \(Self.set(toCopy)) ")] + mailboxArgument(mailbox))
                // An OK alone doesn't prove the copies exist. UIDPLUS servers name what they copied (COPYUID); without that
                // naming every UID about to be removed, nothing is marked or expunged.
                guard let source = Self.copyUIDSource(copied.text), Set(toCopy).isSubset(of: source) else {
                    throw MailError("The mail server didn't confirm the copy to the archive, so nothing was removed from the inbox.")
                }
            }
            try await command([.text("UID STORE \(set) +FLAGS.SILENT (\\Deleted)")])
            try await command([.text("UID EXPUNGE \(set)")])
        } else {
            throw MailError("This mail server can't move mail without risking other deleted mail, so nothing was moved.")
        }
    }

    /// The source UIDs of a "[COPYUID <validity> <source> <destination>]" response code, or nil when there is none.
    static func copyUIDSource(_ text: String) -> Set<Int>? {
        guard let open = text.range(of: "[COPYUID ", options: .caseInsensitive),
              let close = text[open.upperBound...].firstIndex(of: "]") else { return nil }
        let words = text[open.upperBound..<close].split(separator: " ")
        guard words.count == 3, Int(words[0]) != nil else { return nil }
        var out: Set<Int> = []
        for piece in words[1].split(separator: ",") {
            let bounds = piece.split(separator: ":").compactMap { Int($0) }
            guard bounds.count == 1 || bounds.count == 2, let low = bounds.min(), let high = bounds.max(), high - low < 100_000 else { return nil }
            out.formUnion(low...high)
        }
        return out
    }

    func append(_ mailbox: String, flags: [String], message: Data) async throws {
        try await command([.text("APPEND ")] + mailboxArgument(mailbox) + [.text(" (\(flags.joined(separator: " "))) "), .literal(message)],
                          expectedBytes: message.count)
    }

    func logout() async {
        _ = try? await command([.text("LOGOUT")], throwing: false)
        connection.close()
    }

    var isClosed: Bool { connection.closed }

    /// Drops the connection without a goodbye, after it failed.
    func closeQuietly() { connection.close() }

    static func set(_ uids: [Int]) -> String { uids.sorted().map(String.init).joined(separator: ",") }
    static func isSet(_ set: String) -> Bool { set.range(of: #"^[0-9:*,]+$"#, options: .regularExpression) != nil }
}

/// Safe RFC 3501 IMAP custom keyword validation and deterministic `$woozy_*` encoding.
/// Rejects `\Deleted`, system flags (`\Seen`, `\Flagged`, `\Draft`, `\Answered`), leading `\`,
/// whitespace, parentheses, and any non-`ATOM-CHAR` scalar.
enum IMAPKeyword {
    static let prefix = "$woozy_"
    static let maxLength = 48

    private static let blockedSystemFlags: Set<String> = [
        "\\deleted", "\\seen", "\\flagged", "\\draft", "\\answered", "\\recent", "\\*",
    ]

    /// Strict RFC 3501 §9 `ATOM-CHAR`: printable ASCII (`0x21...0x7E`) excluding `atom-specials`
    /// `(`, `)`, `{`, `%`, `*`, `"`, `\`, and `]`.
    static func isAtomChar(_ scalar: UnicodeScalar) -> Bool {
        let v = scalar.value
        guard v >= 0x21 && v <= 0x7E else { return false }
        switch v {
        case 0x28, 0x29, 0x7B, 0x25, 0x2A, 0x22, 0x5C, 0x5D:
            return false
        default:
            return true
        }
    }

    /// True when `raw` is a valid, safe `$woozy_*` IMAP custom keyword atom.
    static func isValidWoozyKeyword(_ raw: String) -> Bool {
        guard raw.count > prefix.count, raw.count <= maxLength else { return false }
        guard raw.hasPrefix(prefix), !raw.hasPrefix("\\") else { return false }
        guard !blockedSystemFlags.contains(raw.lowercased()) else { return false }
        guard !MailLabelSafety.isForbiddenSafetyLabel(raw), !MailLabelSafety.isSystemLabelID(raw) else { return false }
        return raw.unicodeScalars.allSatisfy(isAtomChar)
    }

    /// Validates an existing `$woozy_*` keyword for IMAP `STORE`.
    /// Throws `MailLabelSafetyError` for forbidden labels (`\Deleted`, `TRASH`, `SPAM`, `DRAFT`, etc.),
    /// or `MailError` for any other invalid/non-atom keyword.
    static func validate(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if MailLabelSafety.isForbiddenSafetyLabel(trimmed) || trimmed.lowercased() == "\\deleted" {
            throw MailLabelSafetyError(
                "Woozy Mail never sets \\Deleted or Trash/Spam/Draft flags via labels.",
                forbiddenLabelID: trimmed
            )
        }
        guard raw == trimmed else {
            throw MailError("IMAP keyword cannot contain leading or trailing whitespace.")
        }
        guard !raw.hasPrefix("\\"), !blockedSystemFlags.contains(raw.lowercased()) else {
            throw MailError("System IMAP flag '\(raw)' cannot be modified as a user label.")
        }
        guard isValidWoozyKeyword(raw) else {
            throw MailError("'\(raw)' is not a valid Woozy IMAP keyword.")
        }
        return raw
    }

    /// Encodes a label ID into a safe `$woozy_*` IMAP keyword atom, strictly checking RFC 3501 `ATOM-CHAR`.
    /// Rejects `\Deleted`, system flags, leading `\`, whitespace, parentheses, and non-atom characters.
    static func encode(labelID: String) throws -> String {
        let trimmed = labelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw MailError("IMAP keyword cannot be empty.")
        }
        if MailLabelSafety.isForbiddenSafetyLabel(trimmed) || trimmed.lowercased() == "\\deleted" {
            throw MailLabelSafetyError(
                "Woozy Mail never encodes \\Deleted or Trash/Spam/Draft as an IMAP keyword.",
                forbiddenLabelID: trimmed
            )
        }
        guard labelID == trimmed else {
            throw MailError("IMAP keyword cannot contain whitespace.")
        }
        guard !trimmed.hasPrefix("\\"), !blockedSystemFlags.contains(trimmed.lowercased()) else {
            throw MailError("System IMAP flag '\(trimmed)' cannot be encoded as a keyword.")
        }
        guard !MailLabelSafety.isSystemLabelID(trimmed) else {
            throw MailError("System label '\(trimmed)' cannot be encoded as a keyword.")
        }
        guard trimmed.unicodeScalars.allSatisfy(isAtomChar) else {
            throw MailError("IMAP keyword contains invalid RFC 3501 characters.")
        }
        if trimmed.hasPrefix(prefix) {
            return try validate(trimmed)
        }
        let bodyLimit = maxLength - prefix.count
        let body = String(trimmed.prefix(bodyLimit))
        guard !body.isEmpty else {
            throw MailError("IMAP keyword cannot be empty.")
        }
        return try validate(prefix + body)
    }

    /// Generates a deterministic, RFC 3501-safe `$woozy_<slug>_<shortHash>` ID from a validated label name.
    static func makeID(forName name: String) throws -> String {
        let clean = try MailLabelSafety.validateLabelName(name)
        let slug = slugify(clean)
        let hash = String(IMAPProvider.shortHash(clean.lowercased()).prefix(8))
        let maxSlug = maxLength - prefix.count - 1 - hash.count
        let clippedSlug = String(slug.prefix(maxSlug))
        let candidate = clippedSlug.isEmpty ? "\(prefix)\(hash)" : "\(prefix)\(clippedSlug)_\(hash)"
        return try validate(candidate)
    }

    private static func slugify(_ name: String) -> String {
        var out = ""
        var lastWasUnderscore = false
        for scalar in name.lowercased().unicodeScalars {
            let v = scalar.value
            let isAlphaNum = (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39)
            if isAlphaNum {
                out.unicodeScalars.append(scalar)
                lastWasUnderscore = false
            } else if !out.isEmpty && !lastWasUnderscore {
                out.append("_")
                lastWasUnderscore = true
            }
        }
        while out.hasSuffix("_") { out.removeLast() }
        return out
    }
}
