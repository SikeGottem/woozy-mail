// Remind me if no reply: a reminder kept on this Mac on a thread the user wrote last, when it comes back, and when a reply ends it.
import Foundation

/// "Remind me if no reply" on one thread. Kept on this Mac only: nothing is sent and nothing in the mailbox moves, ever.
public struct FollowUp: Codable, Hashable, Sendable {
    public var threadKey: String
    /// When the thread comes back if nobody has answered.
    public var due: Date
    /// When he last wrote on the thread as the reminder was set. A message from someone else after this is the reply it waits for.
    public var since: Date
    public init(threadKey: String, due: Date, since: Date) {
        self.threadKey = threadKey; self.due = due; self.since = since
    }

    /// A reminder on `thread` for `due`, waiting from his newest message on it (or from `now`, before that message is kept).
    public init(thread: MailThread, due: Date, now: Date) {
        let mine = thread.messages.filter(\.isFromMe).map(\.date).max()
        self.init(threadKey: thread.key, due: due, since: mine.map { min($0, now) } ?? now)
    }
}

public enum FollowingUp {
    /// The choices the reminder menu offers, in days.
    public static let choices: [(label: String, days: Int)] = [("1 day", 1), ("3 days", 3), ("1 week", 7)]
    /// What the Sent note offers in one click.
    public static let quickDays = 3

    /// True when he wrote last: the thread can wait on a reply.
    public static func canWait(_ thread: MailThread) -> Bool {
        thread.lastMessage?.isFromMe == true
    }

    /// Someone other than him has written since he did: the reminder is over.
    public static func isAnswered(_ followUp: FollowUp, thread: MailThread) -> Bool {
        thread.messages.contains { !$0.isFromMe && $0.date > followUp.since }
    }

    public static func isDue(_ followUp: FollowUp, now: Date) -> Bool { followUp.due <= now }

    /// Puts each reminder that has come back on its row. Rows whose reminder is due and unanswered lead `rows`, oldest wait first;
    /// a reminder still waiting leaves its row as it is (the snapshot's `followUps` holds every one). `kept` are threads
    /// out of the inbox (archived, Sent) whose reminder is due, made into rows here, on this Mac only. `answered` lists the
    /// reminders a reply has ended, for clearing.
    public static func apply(_ followUps: [String: FollowUp], to rows: [InboxRow], kept: [InboxRow] = [], now: Date)
        -> (rows: [InboxRow], answered: [String]) {
        guard !followUps.isEmpty else { return (rows, []) }
        var due: [InboxRow] = []
        var rest: [InboxRow] = []
        var answered: [String] = []
        let present = Set(rows.map(\.id))
        for var row in rows + kept.filter({ !present.contains($0.id) }) {
            let inInbox = present.contains(row.id)
            guard let followUp = followUps[row.id] else { if inInbox { rest.append(row) }; continue }
            if isAnswered(followUp, thread: row.thread) {
                answered.append(row.id)
                if inInbox { rest.append(row) }
                continue
            }
            if isDue(followUp, now: now) {
                row.followUp = followUp
                due.append(row)
            } else if inInbox {
                rest.append(row)
            }
        }
        due.sort { $0.followUp!.since != $1.followUp!.since ? $0.followUp!.since < $1.followUp!.since : $0.id < $1.id }
        return (due + rest, answered)
    }

    /// "No reply in a day", "No reply in 3 days", "No reply in 2 weeks", counted from when he wrote.
    public static func words(_ followUp: FollowUp, now: Date) -> String {
        let hours = max(0, now.timeIntervalSince(followUp.since)) / 3600
        let days = Int((hours / 24).rounded(.down))
        switch days {
        case ..<1: return "No reply yet"
        case 1: return "No reply in a day"
        case 2...13: return "No reply in \(days) days"
        default: return "No reply in \(days / 7) weeks"
        }
    }
}
