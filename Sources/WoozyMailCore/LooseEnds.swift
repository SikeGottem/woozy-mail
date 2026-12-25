// "Anything left?": the rules for what is still open across every mailbox (people he hasn't answered, people who haven't answered him, and drafts never sent), what one look at the mailboxes brought back, and the plain words for both.
import Foundation

/// An email started in the mailbox itself (Gmail, Outlook) and never sent. Only what is needed to recognise it and open it there:
/// its text is not read.
public struct UnsentDraft: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var accountID: String
    /// Display names or addresses it is to. Empty when none was filled in.
    public var to: [String]
    public var subject: String
    public var savedAt: Date
    /// Where to finish it, in the mailbox's own web page.
    public var webURL: URL?
    /// What "Not needed" on it covers: this saving of it. Working on it again brings it back.
    public var version: String { String(Int(savedAt.timeIntervalSince1970)) }
    public init(id: String, accountID: String, to: [String], subject: String, savedAt: Date, webURL: URL? = nil) {
        self.id = id; self.accountID = accountID; self.to = to; self.subject = subject; self.savedAt = savedAt; self.webURL = webURL
    }
}

/// A search that says what it could not read, so a list built from it never passes for the whole.
public struct SearchReading: Sendable {
    public var threads: [MailThread]
    /// Threads the mailbox listed that could not be read.
    public var missed: Int
    /// The mailbox held more than was asked for or paged through.
    public var cutShort: Bool
    public init(threads: [MailThread], missed: Int = 0, cutShort: Bool = false) {
        self.threads = threads; self.missed = missed; self.cutShort = cutShort
    }
}

/// Where a progressive search notes what it left out, for `searchReading`.
public final class SearchGaps: @unchecked Sendable {
    private let lock = NSLock()
    private var _missed = 0
    private var _cutShort = false
    public init() {}
    public var missed: Int { lock.withLock { _missed } }
    public var cutShort: Bool { lock.withLock { _cutShort } }
    public func miss(_ count: Int = 1) { lock.withLock { _missed += count } }
    public func cut() { lock.withLock { _cutShort = true } }
}

/// What one look at every mailbox brought back. Reads only.
public struct LooseEndsCheck: Hashable, Sendable {
    /// Inbox and sent threads of the last `LookingForLooseEnds.days` days, each once.
    public var rows: [InboxRow]
    /// The keys of those that are in an inbox. One he archived is dealt with, whoever wrote last.
    public var inInbox: Set<String>
    public var drafts: [UnsentDraft]
    /// Accounts that were read, in the app's order.
    public var checked: [MailAccount]
    /// Accounts that could not be read, or not whole, and why. Nothing may be called finished while this holds any.
    public var problems: [String: String]
    /// Accounts with more mail in those days than one look reads.
    public var cutShort: Set<String>
    /// Accounts whose own drafts this app can't list.
    public var draftsUnread: Set<String>
    /// Thread key to the newest message when he said nothing more is needed, and a draft's id to its `version`. A newer message, or
    /// a newer saving, ends it.
    public var letGo: [String: String]
    public var at: Date

    public init(rows: [InboxRow] = [], inInbox: Set<String> = [], drafts: [UnsentDraft] = [], checked: [MailAccount] = [], problems: [String: String] = [:],
                cutShort: Set<String> = [], draftsUnread: Set<String> = [], letGo: [String: String] = [:], at: Date) {
        self.rows = rows; self.inInbox = inInbox; self.drafts = drafts; self.checked = checked; self.problems = problems; self.cutShort = cutShort
        self.draftsUnread = draftsUnread; self.letGo = letGo; self.at = at
    }
}

/// What is still open, sorted into the three lists the app shows.
public struct LooseEnds: Equatable, Sendable {
    /// They wrote last and want something. Longest waiting first.
    public var owed: [InboxRow]
    /// He wrote last and nobody has answered. Longest silence first. Each row's `followUp` says since when.
    public var silent: [InboxRow]
    /// Never sent, newest first.
    public var drafts: [UnsentDraft]
    public init(owed: [InboxRow] = [], silent: [InboxRow] = [], drafts: [UnsentDraft] = []) {
        self.owed = owed; self.silent = silent; self.drafts = drafts
    }
    public var count: Int { owed.count + silent.count + drafts.count }
    public var isEmpty: Bool { count == 0 }
}

/// Plain rules, no model and no network. They only sort mail into lists: nothing is sent, archived or marked by any of it.
public enum LookingForLooseEnds {
    /// How far back a look goes.
    public static let days = 60
    /// Days of silence before an email he sent counts as unanswered: the same three the Sent note offers.
    public static let quietDays = FollowingUp.quickDays
    /// How many threads one look reads from the inbox, and again from Sent, of each account.
    public static let limit = 100
    public static let draftLimit = 50
    public static let inboxQuery = "in:inbox newer_than:\(days)d"
    public static let sentQuery = "in:sent newer_than:\(days)d"

    /// - Parameters:
    ///   - rows: threads to go through, each with its brief when there is one, and his handled mark.
    ///   - inInbox: the keys of those still in an inbox: only they can be waiting on him.
    ///   - followUps: "Remind me if no reply" by thread. One still waiting keeps its thread out until its own time.
    ///   - leaving: threads already dealt with another way (snoozed, a reply scheduled, archived a moment ago).
    public static func find(rows: [InboxRow], inInbox: Set<String>, drafts: [UnsentDraft], letGo: [String: String] = [:], followUps: [String: FollowUp] = [:],
                            leaving: Set<String> = [], now: Date) -> LooseEnds {
        var ends = LooseEnds()
        var seen: Set<String> = []
        let oldest = now.addingTimeInterval(-Double(days) * 86_400)
        for row in rows where !leaving.contains(row.id) && seen.insert(row.id).inserted {
            guard let last = row.thread.lastMessage else { continue }
            let reminder = followUps[row.id].flatMap { FollowingUp.isAnswered($0, thread: row.thread) ? nil : $0 }
            // He asked to see it again by a time of his own: that decides, whatever the rules below would say.
            if let reminder, !FollowingUp.isDue(reminder, now: now) { continue }
            let open = last.date >= oldest && letGo[row.id] != last.id
            if last.isFromMe {
                guard reminder != nil || (open && isSilent(row, last: last, now: now)) else { continue }
                var row = row
                row.followUp = FollowUp(threadKey: row.id, due: now, since: last.date)
                ends.silent.append(row)
            } else if open, inInbox.contains(row.id), isOwed(row) {
                ends.owed.append(row)
            }
        }
        func older(_ a: InboxRow, _ b: InboxRow) -> Bool {
            a.thread.lastDate != b.thread.lastDate ? a.thread.lastDate < b.thread.lastDate : a.id < b.id
        }
        ends.owed.sort(by: older)
        ends.silent.sort(by: older)
        ends.drafts = drafts.filter { $0.savedAt >= oldest && letGo[$0.id] != $0.version }.sorted { $0.savedAt != $1.savedAt ? $0.savedAt > $1.savedAt : $0.id < $1.id }
        return ends
    }

    /// Someone wrote last and is waiting. The brief decides when it is about that message. Older mail was never read by the
    /// model, so there the message itself has to ask for something, from a person, to him.
    static func isOwed(_ row: InboxRow) -> Bool {
        let thread = row.thread
        guard let incoming = thread.lastIncoming, !row.isHandled, !thread.isBulk || thread.isStarred else { return false }
        if let brief = row.brief, brief.messageID == incoming.id {
            if brief.label == .promo, brief.importance == .low, !thread.isStarred { return false }
            return brief.kind == .needsYou
        }
        guard AutomatedMail.takesReply(thread) else { return false }
        let me = row.account.email.lowercased()
        let toHim = incoming.to.contains { $0.email.lowercased() == me } || thread.messages.contains(where: \.isFromMe)
        return toHim && asks(incoming.bodyText)
    }

    /// He wrote last, to someone who can answer, and it has been quiet long enough. An email that started the thread counts as
    /// waiting; one that ended a conversation counts only when it asked something, so "Thanks!" never does.
    static func isSilent(_ row: InboxRow, last: MailMessage, now: Date) -> Bool {
        guard now.timeIntervalSince(last.date) >= Double(quietDays) * 86_400, !row.thread.isBulk else { return false }
        let me = row.account.email.lowercased()
        let others = (last.to + last.cc).filter { $0.email.lowercased() != me }
        guard others.contains(where: { !AutomatedMail.isNoReplyAddress($0.email) }) else { return false }
        return row.thread.lastIncoming == nil || asks(last.bodyText)
    }

    private static let link = try! NSRegularExpression(pattern: #"(https?://|www\.)\S+"#, options: .caseInsensitive)
    private static let request = try! NSRegularExpression(
        pattern: #"\b(let (me|us) know|get back to (me|us)|(could|can|would|will) you|are you (able|free|happy|keen|available)|hear (back )?from you|your thoughts|please (send|confirm|advise|review|reply|respond|share|provide|check|sign|fill|complete|approve|choose|pick|let))\b"#,
        options: .caseInsensitive)

    /// Whether the words ask for something: a question mark outside a web address, or a plain request.
    public static func asks(_ text: String) -> Bool {
        // A long email asks near its start or its end; the cap only keeps a huge one cheap.
        let capped = text.count > 12_000 ? String(text.prefix(6_000)) + "\n" + String(text.suffix(6_000)) : text
        let plain = link.stringByReplacingMatches(in: capped, range: NSRange(capped.startIndex..., in: capped), withTemplate: " ")
        if plain.contains("?") { return true }
        let straight = plain.replacingOccurrences(of: "\u{2019}", with: "'")
        return request.firstMatch(in: straight, range: NSRange(straight.startIndex..., in: straight)) != nil
    }

    // MARK: Words

    /// "2 waiting on you, 5 haven't replied, 1 unsent draft." With none of them, "Nothing left." only when every mailbox was read
    /// `whole`.
    public static func summary(owed: Int, silent: Int, drafts: Int, whole: Bool) -> String {
        var parts: [String] = []
        if owed > 0 { parts.append("\(owed) waiting on you") }
        if silent > 0 { parts.append(silent == 1 ? "1 hasn't replied" : "\(silent) haven't replied") }
        if drafts > 0 { parts.append(drafts == 1 ? "1 unsent draft" : "\(drafts) unsent drafts") }
        if parts.isEmpty { return whole ? "Nothing left." : "Nothing left in what could be checked." }
        return parts.joined(separator: ", ") + "."
    }

    /// What was looked at, so an empty list says what it covers: "Checked Personal and Careers, the last 60 days."
    public static func covered(_ check: LooseEndsCheck) -> String {
        guard !check.checked.isEmpty else { return "" }
        return "Checked \(list(check.checked.map(\.label))), the last \(days) days."
    }

    /// What this look could not see, one line each. Empty when it saw everything it set out to.
    public static func gaps(_ check: LooseEndsCheck, accounts: [MailAccount]) -> [String] {
        func names(_ ids: some Collection<String>) -> [String] {
            let set = Set(ids)
            let known = accounts.filter { set.contains($0.id) }.map(\.label)
            return known.isEmpty ? set.sorted() : known
        }
        var lines: [String] = []
        if !check.problems.isEmpty { lines.append("Couldn't check all of \(list(names(check.problems.keys))), so this may be missing some.") }
        if !check.cutShort.isEmpty { lines.append("Only the newest \(limit) emails were checked in \(list(names(check.cutShort))).") }
        if !check.draftsUnread.isEmpty { lines.append("Drafts saved in \(list(names(check.draftsUnread))) aren't checked.") }
        return lines
    }

    public static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
