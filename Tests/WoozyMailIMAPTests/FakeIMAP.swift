// A scripted, stateful fake IMAP server for the tests: mailboxes with SPECIAL-USE flags, sign-in, STARTTLS, SELECT/EXAMINE, FETCH with BODYSTRUCTURE and sections, SEARCH, STORE, MOVE or COPY+EXPUNGE, CREATE, APPEND, THREAD, plus switches for misbehaving.
#if canImport(Network) && canImport(Security)
import Foundation
@testable import WoozyMailIMAP

final class FakeMailbox {
    var name: String
    var specialUse: String?
    /// LIST sends the name as it is (UTF-8), not in modified UTF-7, as UTF8=ACCEPT servers do.
    var listRaw = false
    var uidValidity: Int
    var uidNext: Int
    var messages: [FakeMessage]
    init(_ name: String, specialUse: String? = nil, uidValidity: Int = 7, messages: [FakeMessage] = []) {
        self.name = name; self.specialUse = specialUse; self.uidValidity = uidValidity; self.messages = messages
        uidNext = (messages.map(\.uid).max() ?? 0) + 1
    }
}

/// Everything one fake IMAP server holds. Shared by every connection to it; touched only on the server's queue.
final class FakeIMAPState: @unchecked Sendable {
    var user = "alex@mail.example.com"
    var password = "fake-app-password-1"
    var capabilities = ["IMAP4rev1", "AUTH=PLAIN", "SASL-IR", "MOVE", "UIDPLUS", "SPECIAL-USE", "LITERAL+"]
    var mailboxes: [FakeMailbox] = []
    /// Switches for the tests that need a server to misbehave.
    var greeting = "* OK fake IMAP ready"
    var offerStartTLS = true
    var refuseStartTLS = false
    /// Sends a line after the STARTTLS OK, in the same packet, as an attacker in the middle would.
    var injectAfterStartTLS = false
    /// The same, but in a packet of its own after the OK has gone.
    var injectSeparatelyAfterStartTLS = false
    /// Lines sent before the CAPABILITY answer, before TLS.
    var floodBeforeCapability = 0
    /// Closes the connection without a word on the next command after this many commands from a signed-in connection.
    var dropAfterCommands: Int?
    /// A FETCH answer for this UID put in front of every FETCH reply, asked for or not.
    var unsolicitedUID: Int?
    var refuseCopy = false
    enum CopyUID { case full, partial, none }
    /// How the COPY answer names what it copied.
    var copyUID = CopyUID.full
    /// With `copyUID == .none`: answer OK but copy nothing.
    var copyNothing = false
    /// After AUTHENTICATE's token, asks for more with another "+".
    var plusTwice = false
    /// Every BODYSTRUCTURE is answered with this text instead.
    var bodyStructureOverride: String?
    /// The THREAD answer, by UIDs: when set, the server's grouping is these groups.
    var threadGroups: [[Int]]?
    /// When set, `SELECT` and `EXAMINE` emit `* OK [PERMANENTFLAGS (...)] ok`.
    var permanentFlags: [String]?
    /// When true, `STORE` refuses any custom keyword (non-`\` flag) with `NO`.
    var refuseCustomKeywordStore = false
    /// Recorded `STORE` flag operations (e.g. `"+FLAGS.SILENT ($woozy_work_1234)"`).
    var stores: [String] = []
    var log: [String] = []
    var searches: [String] = []

    func mailbox(_ name: String) -> FakeMailbox? { mailboxes.first { $0.name.lowercased() == name.lowercased() } }
}

final class FakeIMAPSession: FakeSession {
    var link: FakeLink!
    let state: FakeIMAPState
    let tls: FakeSecurity
    private let buffer = LineBuffer()
    private var pendingLine: Data?
    private var waitingLiteral: Int?
    private var authed = false
    private var selected: FakeMailbox?
    private var readOnly = true
    private var awaitingAuth: String?

    init(state: FakeIMAPState, tls: FakeSecurity) { self.state = state; self.tls = tls }

    func started() { link.send(state.greeting + "\r\n") }

    func received(_ data: Data) {
        buffer.append(data)
        while true {
            if let n = waitingLiteral {
                guard let bytes = buffer.take(n) else { return }
                waitingLiteral = nil
                pendingLine?.append(Data("\r\n".utf8))
                pendingLine?.append(Data("{\(n)}\r\n".utf8))
                pendingLine?.append(bytes)
                continue
            }
            guard let line = buffer.nextLine() else { return }
            if let tag = awaitingAuth {
                let text = String(decoding: line, as: UTF8.self)
                if text == "*" { awaitingAuth = nil; link.send("\(tag) BAD cancelled\r\n"); continue }
                if state.plusTwice { link.send("+ more\r\n"); continue }
                awaitingAuth = nil
                finishPlain(tag: tag, token: text)
                continue
            }
            var whole = pendingLine.map { $0 + line } ?? line
            if let n = IMAPClient.trailingLiteral(line) {
                let synchronising = !String(decoding: line, as: UTF8.self).hasSuffix("+}")
                // Keep everything before the {n}; the literal is put back in its place when it arrives.
                if let open = whole.lastIndex(of: UInt8(ascii: "{")) { whole = Data(whole[whole.startIndex..<open]) }
                pendingLine = whole
                waitingLiteral = n
                if synchronising { link.send("+ go ahead\r\n") }
                continue
            }
            pendingLine = nil
            handle(whole)
        }
    }

    private var isSecure: Bool { link.isSecure }

    private func handle(_ line: Data) {
        let values = (try? IMAPWire.parse(line)) ?? []
        guard values.count >= 2, let tag = values[0].text, var command = values[1].text?.uppercased() else { return }
        var args = Array(values.dropFirst(2))
        var uid = false
        if command == "UID", let next = args.first?.text?.uppercased() { uid = true; command = next; args.removeFirst() }
        state.log.append((uid ? "UID " : "") + command)
        if authed, let left = state.dropAfterCommands {
            if left <= 0 { state.dropAfterCommands = nil; link.close(); return }
            state.dropAfterCommands = left - 1
        }
        switch command {
        case "CAPABILITY":
            var caps = state.capabilities
            if !isSecure {
                caps.removeAll { $0.hasPrefix("AUTH=") }
                if state.offerStartTLS && tls == .startTLS { caps.append("STARTTLS") }
                caps.append("LOGINDISABLED")
            }
            let flood = isSecure ? "" : String(repeating: "* OK hello\r\n", count: state.floodBeforeCapability)
            link.send(flood + "* CAPABILITY \(caps.joined(separator: " "))\r\n\(tag) OK done\r\n")
        case "STARTTLS":
            guard tls == .startTLS, !isSecure, !state.refuseStartTLS else { link.send("\(tag) NO not now\r\n"); return }
            link.startTLS(reply: "\(tag) OK begin TLS\r\n" + (state.injectAfterStartTLS ? "* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n" : ""), session: self,
                          thenInClear: state.injectSeparatelyAfterStartTLS ? "* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n" : nil)
        case "LOGIN":
            guard isSecure else { link.send("\(tag) NO not over plain text\r\n"); return }
            let user = args.first?.text ?? "", pass = args.dropFirst().first?.text ?? ""
            signIn(tag: tag, user: user, pass: pass)
        case "AUTHENTICATE":
            guard isSecure else { link.send("\(tag) NO not over plain text\r\n"); return }
            if args.count >= 2, let token = args[1].text { finishPlain(tag: tag, token: token) } else { awaitingAuth = tag; link.send("+ \r\n") }
        case "LOGOUT":
            link.send("* BYE bye\r\n\(tag) OK done\r\n")
            link.close()
        case "NOOP":
            if let selected { link.send("* \(selected.messages.count) EXISTS\r\n") }
            link.send("\(tag) OK done\r\n")
        default:
            guard authed else { link.send("\(tag) NO sign in first\r\n"); return }
            authenticated(tag: tag, command: command, args: args, uid: uid)
        }
    }

    private func finishPlain(tag: String, token: String) {
        guard let data = Data(base64Encoded: token) else { link.send("\(tag) BAD\r\n"); return }
        let parts = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        guard parts.count == 3 else { link.send("\(tag) BAD\r\n"); return }
        signIn(tag: tag, user: parts[1], pass: parts[2])
    }

    private func signIn(tag: String, user: String, pass: String) {
        if user == state.user && pass == state.password {
            authed = true
            link.send("\(tag) OK signed in\r\n")
        } else {
            link.send("\(tag) NO [AUTHENTICATIONFAILED] wrong\r\n")
        }
    }

    private func authenticated(tag: String, command: String, args: [IMAPValue], uid: Bool) {
        switch command {
        case "LIST":
            var out = ""
            for box in state.mailboxes {
                let flags = ["\\HasNoChildren"] + (box.specialUse.map { [$0] } ?? [])
                let name = box.listRaw ? box.name : IMAPWire.encodeMailbox(box.name)
                out += "* LIST (\(flags.joined(separator: " "))) \"/\" \"\(name)\"\r\n"
            }
            link.send(out + "\(tag) OK done\r\n")
        case "SELECT", "EXAMINE":
            guard let name = args.first?.text, let box = state.mailbox(IMAPWire.decodeMailbox(name)) else { link.send("\(tag) NO no such mailbox\r\n"); return }
            selected = box
            readOnly = command == "EXAMINE"
            let permLine = state.permanentFlags.map { "* OK [PERMANENTFLAGS (\($0.joined(separator: " ")))] ok\r\n" } ?? ""
            link.send("* \(box.messages.count) EXISTS\r\n* OK [UIDVALIDITY \(box.uidValidity)] ok\r\n* OK [UIDNEXT \(box.uidNext)] ok\r\n\(permLine)\(tag) OK [\(readOnly ? "READ-ONLY" : "READ-WRITE")] done\r\n")
        case "CREATE":
            guard let name = args.first?.text.map(IMAPWire.decodeMailbox), state.mailbox(name) == nil else { link.send("\(tag) NO exists\r\n"); return }
            state.mailboxes.append(FakeMailbox(name, uidValidity: 99))
            link.send("\(tag) OK created\r\n")
        case "APPEND":
            guard let name = args.first?.text.map(IMAPWire.decodeMailbox), let box = state.mailbox(name), let raw = args.last?.data else {
                link.send("\(tag) NO [TRYCREATE] no such mailbox\r\n"); return
            }
            let flags = Set((args.dropFirst().first?.list ?? []).compactMap(\.text))
            var message = FakeMessage(uid: box.uidNext, flags: flags, headers: [], part: .text(""))
            message.raw = raw
            box.messages.append(message)
            box.uidNext += 1
            link.send("\(tag) OK [APPENDUID \(box.uidValidity) \(message.uid)] done\r\n")
        case "FETCH":
            fetch(tag: tag, args: args, uid: uid)
        case "SEARCH":
            guard let box = selected else { link.send("\(tag) NO select first\r\n"); return }
            var rest = args
            if rest.first?.text?.uppercased() == "CHARSET" { rest.removeFirst(2) }
            state.searches.append(args.compactMap(\.text).joined(separator: " "))
            // Every key must match, as IMAP ANDs them.
            let hits = box.messages.enumerated().filter { index, m in
                var keys = rest[...]
                var all = true
                while !keys.isEmpty { all = matches(&keys, m, seq: index + 1) && all }
                return all
            }.map(\.element)
            let numbers = hits.map { hit in uid ? hit.uid : box.messages.firstIndex { $0.uid == hit.uid }! + 1 }
            link.send("* SEARCH \(numbers.map(String.init).joined(separator: " "))\r\n\(tag) OK done\r\n")
        case "STORE":
            guard let box = selected, !readOnly else { link.send("\(tag) NO read-only\r\n"); return }
            let uids = set(args.first?.text ?? "", box: box, uid: uid)
            let mode = args.dropFirst().first?.text?.uppercased() ?? ""
            let rawFlags = (args.last?.list ?? []).compactMap(\.text)
            state.stores.append("\(mode) (\(rawFlags.joined(separator: " ")))")
            if state.refuseCustomKeywordStore && rawFlags.contains(where: { !$0.hasPrefix("\\") }) {
                link.send("\(tag) NO [CANNOT] custom keywords not allowed\r\n")
                return
            }
            let flags = Set(rawFlags)
            for i in box.messages.indices where uids.contains(box.messages[i].uid) {
                if mode.hasPrefix("+") { box.messages[i].flags.formUnion(flags) } else if mode.hasPrefix("-") { box.messages[i].flags.subtract(flags) } else { box.messages[i].flags = flags }
            }
            link.send("\(tag) OK done\r\n")
        case "COPY" where state.refuseCopy:
            link.send("\(tag) NO [OVERQUOTA] no room\r\n")
        case "MOVE", "COPY":
            guard let box = selected, !readOnly || command == "COPY" else { link.send("\(tag) NO read-only\r\n"); return }
            guard state.capabilities.contains(command == "MOVE" ? "MOVE" : "IMAP4rev1") else { link.send("\(tag) BAD unknown\r\n"); return }
            let uids = set(args.first?.text ?? "", box: box, uid: uid)
            guard let name = args.last?.text.map(IMAPWire.decodeMailbox), let target = state.mailbox(name) else { link.send("\(tag) NO [TRYCREATE] no\r\n"); return }
            // A misbehaving server may say OK and copy nothing.
            let copying = state.copyUID == .none && command == "COPY" && state.copyNothing ? [] : box.messages.filter { uids.contains($0.uid) }
            var pairs: [(Int, Int)] = []
            for message in copying {
                var copy = message
                copy.uid = target.uidNext
                target.uidNext += 1
                copy.flags.remove("\\Deleted")
                target.messages.append(copy)
                pairs.append((message.uid, copy.uid))
            }
            if command == "MOVE" { box.messages.removeAll { uids.contains($0.uid) } }
            var named = pairs
            if state.copyUID == .partial { named = Array(pairs.prefix(1)) }
            if command == "COPY", state.copyUID != .none, !named.isEmpty {
                let src = named.map { String($0.0) }.joined(separator: ","), dst = named.map { String($0.1) }.joined(separator: ",")
                link.send("\(tag) OK [COPYUID \(target.uidValidity) \(src) \(dst)] done\r\n")
            } else {
                link.send("\(tag) OK done\r\n")
            }
        case "EXPUNGE":
            guard let box = selected, !readOnly else { link.send("\(tag) NO read-only\r\n"); return }
            let only: Set<Int>? = uid ? set(args.first?.text ?? "", box: box, uid: true) : nil
            box.messages.removeAll { $0.flags.contains("\\Deleted") && (only == nil || only!.contains($0.uid)) }
            link.send("\(tag) OK done\r\n")
        case "THREAD":
            guard let box = selected else { link.send("\(tag) NO\r\n"); return }
            let groups = state.threadGroups ?? box.messages.map { [$0.uid] }
            link.send("* THREAD " + groups.map { "(" + $0.map(String.init).joined(separator: " ") + ")" }.joined() + "\r\n\(tag) OK done\r\n")
        default:
            link.send("\(tag) BAD unknown command\r\n")
        }
    }

    private func set(_ text: String, box: FakeMailbox, uid: Bool) -> Set<Int> {
        var out: Set<Int> = []
        for piece in text.split(separator: ",") {
            let bounds = piece.split(separator: ":").map { $0 == "*" ? Int.max : Int($0) ?? 0 }
            let lo = bounds.first ?? 0, hi = bounds.last ?? lo
            for (index, message) in box.messages.enumerated() {
                let key = uid ? message.uid : index + 1
                if key >= min(lo, hi) && key <= max(lo, hi) { out.insert(message.uid) }
            }
        }
        return out
    }

    /// The search keys the provider uses: ALL, TEXT, HEADER, OR, NOT, FROM, TO, CC, SUBJECT, UNSEEN, SEEN, FLAGGED, SINCE, BEFORE.
    private func matches(_ keys: inout ArraySlice<IMAPValue>, _ m: FakeMessage, seq: Int) -> Bool {
        guard let key = keys.first?.text?.uppercased() else { return true }
        keys.removeFirst()
        // A sequence set as a key ("40:64"), followed by the rest of the keys, all of which must match.
        if IMAPClient.isSet(key) {
            let bounds = key.split(separator: ":").map { $0 == "*" ? Int.max : Int($0) ?? 0 }
            let inside = seq >= (bounds.first ?? 0) && seq <= (bounds.last ?? 0)
            return inside && matches(&keys, m, seq: seq)
        }
        switch key {
        case "ALL": return true
        case "TEXT":
            let word = keys.removeFirst().text ?? ""
            return String(decoding: m.full, as: UTF8.self).range(of: word, options: .caseInsensitive) != nil
        case "HEADER":
            let name = keys.removeFirst().text ?? "", value = keys.removeFirst().text ?? ""
            let headers = MailHeaders(m.full)
            return headers.fields.contains { $0.name.lowercased() == name.lowercased() && $0.value.range(of: value, options: .caseInsensitive) != nil }
        case "OR":
            let a = matches(&keys, m, seq: seq)
            let b = matches(&keys, m, seq: seq)
            return a || b
        case "NOT":
            return !matches(&keys, m, seq: seq)
        case "FROM", "TO", "CC", "SUBJECT":
            let value = keys.removeFirst().text ?? ""
            let headers = MailHeaders(m.full)
            return headers.fields.contains { $0.name.uppercased() == key && $0.value.range(of: value, options: .caseInsensitive) != nil }
        case "UNSEEN": return !m.flags.contains("\\Seen")
        case "SEEN": return m.flags.contains("\\Seen")
        case "FLAGGED": return m.flags.contains("\\Flagged")
        case "SINCE", "BEFORE":
            // Days compared in Sydney, against the Date header.
            let day = keys.removeFirst().text ?? ""
            let dayFormat = DateFormatter()
            dayFormat.locale = Locale(identifier: "en_US_POSIX")
            dayFormat.timeZone = TimeZone(identifier: "Australia/Sydney")
            dayFormat.dateFormat = "d-MMM-yyyy"
            let headerFormat = DateFormatter()
            headerFormat.locale = Locale(identifier: "en_US_POSIX")
            headerFormat.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
            guard let start = dayFormat.date(from: day), let sent = MailHeaders(m.full).first("Date").flatMap(headerFormat.date(from:)) else { return false }
            return key == "SINCE" ? sent >= start : sent < start
        default: return false
        }
    }

    private func fetch(tag: String, args: [IMAPValue], uid: Bool) {
        guard let box = selected else { link.send("\(tag) NO select first\r\n"); return }
        let wanted = set(args.first?.text ?? "", box: box, uid: uid)
        let items: [String] = (args.dropFirst().first?.list ?? Array(args.dropFirst())).compactMap(\.text).map { $0.uppercased() }
        var out = Data()
        if let extra = state.unsolicitedUID {
            out.append(Data("* 99 FETCH (UID \(extra) FLAGS () BODY[2] {4}\r\nEVIL)\r\n".utf8))
        }
        for (index, message) in box.messages.enumerated() where wanted.contains(message.uid) {
            var parts: [Data] = []
            func add(_ s: String) { parts.append(Data(s.utf8)) }
            func literal(_ key: String, _ d: Data) { parts.append(Data("\(key) {\(d.count)}\r\n".utf8) + d) }
            add("UID \(message.uid)")
            for item in items {
                switch item {
                case "UID": break
                case "FLAGS": add("FLAGS (\(message.flags.sorted().joined(separator: " ")))")
                case "INTERNALDATE": add("INTERNALDATE \"\(message.internalDate)\"")
                case "RFC822.SIZE": add("RFC822.SIZE \(message.full.count)")
                case "BODYSTRUCTURE": add("BODYSTRUCTURE \(message.bodyStructureOverride ?? state.bodyStructureOverride ?? message.part.bodyStructure())")
                default:
                    guard item.hasPrefix("BODY.PEEK[") || item.hasPrefix("BODY[") else { continue }
                    if item.hasPrefix("BODY[") && !readOnly {
                        // A plain BODY[] would mark the message read: the tests check the provider never does this.
                        box.messages[index].flags.insert("\\Seen")
                    }
                    let inner = item[item.index(after: item.firstIndex(of: "[")!)..<item.firstIndex(of: "]")!]
                    var partial: (Int, Int)?
                    if let lt = item.firstIndex(of: "<") {
                        let nums = item[item.index(after: lt)..<item.index(before: item.endIndex)].split(separator: ".").compactMap { Int($0) }
                        if nums.count == 2 { partial = (nums[0], nums[1]) }
                    }
                    var data: Data
                    if inner == "HEADER" { data = message.raw.map { MailHeadersBytes.header($0) } ?? message.header }
                    else if inner.isEmpty { data = message.full }
                    else { data = message.part.section(inner.split(separator: ".").compactMap { Int($0) }) ?? Data() }
                    var key = "BODY[\(inner)]"
                    if let (start, length) = partial {
                        data = Data(data.dropFirst(start).prefix(length))
                        key += "<\(start)>"
                    }
                    literal(key, data)
                }
            }
            out.append(Data("* \(index + 1) FETCH (".utf8))
            out.append(parts.reduce(into: Data()) { acc, p in if !acc.isEmpty { acc.append(0x20) }; acc.append(p) })
            out.append(Data(")\r\n".utf8))
        }
        out.append(Data("\(tag) OK done\r\n".utf8))
        link.send(out)
    }
}

enum MailHeadersBytes {
    static func header(_ raw: Data) -> Data {
        guard let r = raw.firstRange(of: Data("\r\n\r\n".utf8)) else { return raw }
        return Data(raw[raw.startIndex..<r.upperBound])
    }
}
#endif
