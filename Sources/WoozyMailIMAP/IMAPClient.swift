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

    struct MailboxInfo: Sendable, Equatable {
        var exists: Int
        var uidValidity: Int
        var uidNext: Int?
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
        let greeting = try await readResponse()
        let words = String(decoding: greeting, as: UTF8.self)
        let upper = words.uppercased()
        if upper.hasPrefix("* BYE") { throw MailError("\(settings.host) turned the connection away.") }
        switch settings.security {
        case .tls:
            guard upper.hasPrefix("* OK") || upper.hasPrefix("* PREAUTH") else { throw MailError("\(settings.host) doesn't look like an IMAP server.") }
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
            throw MailError("\(settings.host) didn't accept the username or app password. Check them, and that IMAP is turned on for the account.")
        }
        capabilities = Self.capabilities(in: try await command([.text("CAPABILITY")]))
    }

    private func authenticateWithContinuation(_ token: String) async throws -> CommandResult {
        tag += 1
        let label = "W\(tag)"
        try await connection.write(Data("\(label) AUTHENTICATE PLAIN\r\n".utf8))
        while true {
            let response = try await readResponse()
            if response.first == UInt8(ascii: "+") {
                try await connection.write(Data("\(token)\r\n".utf8))
                continue
            }
            if response.first == UInt8(ascii: "*") { continue }
            let text = String(decoding: response, as: UTF8.self)
            let parts = text.split(separator: " ", maxSplits: 2).map(String.init)
            guard parts.first == label else { continue }
            return CommandResult(untagged: [], status: parts.count > 1 ? parts[1].uppercased() : "BAD", text: "")
        }
    }

    // MARK: Commands

    /// A string argument: quoted when it is plain ASCII, else a literal. Never anything with CR, LF or NUL.
    func argument(_ text: String) throws -> [CommandPiece] {
        guard !IMAPWire.containsForbidden(text) else { throw MailError("That text can't be sent to the mail server.") }
        if IMAPWire.needsLiteral(text) { return [.literal(Data(text.utf8))] }
        return [.text(try IMAPWire.quoted(text))]
    }

    func mailboxArgument(_ name: String) throws -> [CommandPiece] { try argument(IMAPWire.encodeMailbox(name)) }

    /// Sends one command and reads until its tagged answer. Throws `IMAPRefusal` on NO or BAD unless `throwing` is false.
    @discardableResult
    func command(_ pieces: [CommandPiece], beforeTLS: Bool = false, throwing: Bool = true) async throws -> CommandResult {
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
                        let response = try await readResponse()
                        if response.first == UInt8(ascii: "+") { break }
                        if response.first == UInt8(ascii: "*") { untagged.append(Self.untagged(response)); continue }
                        let result = Self.tagged(response, label: label, untagged: untagged)
                        if let result {
                            if throwing { throw IMAPRefusal(command: Self.verb(pieces), status: result.status, text: Self.short(result.text)) }
                            return result
                        }
                    }
                }
                pending.append(data)
            }
        }
        pending.append(Data("\r\n".utf8))
        try await connection.write(pending, beforeTLS: beforeTLS)
        while true {
            let response = try await readResponse()
            if response.first == UInt8(ascii: "*") { untagged.append(Self.untagged(response)); continue }
            if response.first == UInt8(ascii: "+") { continue }
            if let result = Self.tagged(response, label: label, untagged: untagged) {
                if result.status == "BYE" || untagged.contains(where: { $0.kind == "BYE" }) && result.status != "OK" {
                    connection.close()
                }
                if throwing && result.status != "OK" {
                    throw IMAPRefusal(command: Self.verb(pieces), status: result.status, text: Self.short(result.text))
                }
                return result
            }
        }
    }

    /// One response with its literals: a line, and when it ends in {n}, n bytes and the rest of the line, and so on.
    private func readResponse() async throws -> Data {
        var whole = try await connection.readLine()
        while let n = Self.trailingLiteral(whole) {
            guard n <= 50_000_000 else { throw MailError("The mail server sent something far too big to read.") }
            whole.append(contentsOf: [13, 10])
            whole.append(try await connection.read(count: n))
            whole.append(try await connection.readLine())
        }
        return whole
    }

    static func trailingLiteral(_ line: Data) -> Int? {
        guard line.last == UInt8(ascii: "}"), let open = line.lastIndex(of: UInt8(ascii: "{")) else { return nil }
        let inner = String(decoding: line[line.index(after: open)..<line.index(before: line.endIndex)], as: UTF8.self)
        return Int(inner.hasSuffix("+") ? String(inner.dropLast()) : inner)
    }

    private static func untagged(_ response: Data) -> UntaggedResponse {
        let body = response.dropFirst(2)
        let lineEnd = body.firstIndex(of: 13) ?? body.endIndex
        return UntaggedResponse(values: IMAPWire.parse(Data(body)), line: String(decoding: body[body.startIndex..<lineEnd], as: UTF8.self))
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
            return ListedMailbox(name: IMAPWire.decodeMailbox(raw), attributes: attributes)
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
        return info
    }

    /// A NOOP picks up new mail in the open mailbox.
    private func refresh(_ info: MailboxInfo) async throws -> MailboxInfo {
        let result = try await command([.text("NOOP")])
        var info = info
        for response in result.untagged {
            if response.kind == "EXISTS", let n = response.number { info.exists = n }
            if response.kind == "EXPUNGE" { info.exists = max(0, info.exists - 1) }
        }
        if let current = selected { selected = (current.name, current.readOnly, info) }
        return info
    }

    static func mailboxInfo(_ result: CommandResult) -> MailboxInfo {
        var info = MailboxInfo(exists: 0, uidValidity: 0, uidNext: nil)
        for response in result.untagged {
            if response.kind == "EXISTS", let n = response.number { info.exists = n }
            if let value = code("UIDVALIDITY", in: response.line) { info.uidValidity = value }
            if let value = code("UIDNEXT", in: response.line) { info.uidNext = value }
        }
        if let value = code("UIDVALIDITY", in: result.text) { info.uidValidity = value }
        return info
    }

    private static func code(_ name: String, in line: String) -> Int? {
        guard let range = line.range(of: "[\(name) ", options: .caseInsensitive) else { return nil }
        let rest = line[range.upperBound...].prefix { $0.isNumber }
        return Int(rest)
    }

    func create(_ mailbox: String) async throws {
        try await command([.text("CREATE ")] + mailboxArgument(mailbox))
    }

    // MARK: Messages

    func uidSearch(_ criteria: [CommandPiece]) async throws -> [Int] {
        var pieces: [CommandPiece] = [.text("UID SEARCH ")]
        if criteria.contains(where: { if case .literal = $0 { true } else { false } }) { pieces = [.text("UID SEARCH CHARSET UTF-8 ")] }
        let result = try await command(pieces + criteria)
        return result.untagged.filter { $0.kind == "SEARCH" }.flatMap { $0.values.dropFirst().compactMap(\.int) }
    }

    /// FETCH by sequence numbers (`uid: false`) or UIDs. `items` is the parenthesised list without its parentheses.
    func fetch(_ set: String, items: String, uid: Bool = true) async throws -> [FetchItems] {
        guard Self.isSet(set) else { throw MailError("Asked for messages in a form the mail server can't take.") }
        let result = try await command([.text("\(uid ? "UID FETCH" : "FETCH") \(set) (\(items))")])
        return result.untagged.filter { $0.kind == "FETCH" }.compactMap { response in
            guard response.values.count >= 3, let list = response.values[2].list else { return nil }
            return FetchItems(list)
        }
    }

    func store(_ uids: [Int], _ change: String) async throws {
        guard !uids.isEmpty else { return }
        try await command([.text("UID STORE \(Self.set(uids)) \(change)")])
    }

    /// Moves messages to another mailbox. With MOVE it is one step. Without it, only with UIDPLUS: copy, mark just those
    /// originals deleted, and expunge just those UIDs. A plain EXPUNGE would also remove anything else marked deleted in that
    /// mailbox (by another mail app), so with neither extension this refuses rather than risk it.
    func move(_ uids: [Int], to mailbox: String) async throws {
        guard !uids.isEmpty else { return }
        let set = Self.set(uids)
        if capabilities.contains("MOVE") {
            try await command([.text("UID MOVE \(set) ")] + mailboxArgument(mailbox))
        } else if capabilities.contains("UIDPLUS") {
            try await command([.text("UID COPY \(set) ")] + mailboxArgument(mailbox))
            try await command([.text("UID STORE \(set) +FLAGS.SILENT (\\Deleted)")])
            try await command([.text("UID EXPUNGE \(set)")])
        } else {
            throw MailError("This mail server can't move mail without risking other deleted mail, so nothing was moved.")
        }
    }

    func append(_ mailbox: String, flags: [String], message: Data) async throws {
        try await command([.text("APPEND ")] + mailboxArgument(mailbox) + [.text(" (\(flags.joined(separator: " "))) "), .literal(message)])
    }

    /// The server's own threads (RFC 5256 REFERENCES), as groups of UIDs.
    func threads(_ set: String) async throws -> [[Int]] {
        guard Self.isSet(set) else { return [] }
        let result = try await command([.text("UID THREAD REFERENCES UTF-8 UID \(set)")])
        var groups: [[Int]] = []
        for response in result.untagged where response.kind == "THREAD" {
            for value in response.values.dropFirst() {
                var members: [Int] = []
                func collect(_ v: IMAPValue) {
                    if let n = v.int { members.append(n) }
                    for child in v.list ?? [] { collect(child) }
                }
                collect(value)
                if !members.isEmpty { groups.append(members) }
            }
        }
        return groups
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
