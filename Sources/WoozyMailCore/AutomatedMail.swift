// Tells mail that cannot take a reply (no-reply senders, bulk and list mail, auto-submitted messages) from mail a person wrote, and keeps a brief of such mail from asking for a reply.
import Foundation

/// Plain rules, no model: whether anyone reads a reply to a thread, and what that means for its brief. An automated email can still
/// need him (verify an address, pay an invoice, check a sign-in), so it may stay in Needs you; it just never gets a reply.
public enum AutomatedMail {
    /// Words in an address's local part that mean nobody reads what is sent back. Matched on the whole local part with its
    /// dots, dashes, underscores and plus tags taken out ("no-reply", "do_not_reply"), or as one of its pieces ("notifications").
    static let joinedMarkers = ["noreply", "donotreply", "mailerdaemon"]
    static let pieceMarkers: Set<String> = ["notification", "notifications", "bounce", "bounces"]

    /// True for addresses like no-reply@, noreply+x@, do-not-reply@, donotreply@, notifications@, mailer-daemon@ and bounce@.
    public static func isNoReplyAddress(_ email: String) -> Bool {
        let local = (email.split(separator: "@", maxSplits: 1).first.map(String.init) ?? email).lowercased()
        let pieces = local.split(whereSeparator: { ".-_+".contains($0) }).map(String.init)
        let joined = pieces.joined()
        if joinedMarkers.contains(where: { joined.contains($0) }) { return true }
        return pieces.contains { pieceMarkers.contains($0) }
    }

    /// What the headers of one message say about who sent it: Auto-Submitted other than "no" (RFC 3834), a List-Id or
    /// List-Unsubscribe, or Precedence bulk, list or junk. Nil or empty headers say nothing.
    public static func headersSayAutomated(autoSubmitted: String?, listID: String?, listUnsubscribe: String?, precedence: String?) -> Bool {
        func value(_ header: String?) -> String { (header ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let auto = value(autoSubmitted)
        if !auto.isEmpty && !auto.hasPrefix("no") { return true }
        if !value(listID).isEmpty || !value(listUnsubscribe).isEmpty { return true }
        return ["bulk", "list", "junk"].contains(value(precedence))
    }

    /// False when a reply to the thread's newest incoming message would reach nobody who reads it: receipts and newsletters
    /// (`isBulk`), a message whose headers say a machine sent it, or a no-reply sender with no Reply-To a person reads.
    public static func takesReply(_ thread: MailThread) -> Bool {
        guard let incoming = thread.lastIncoming else { return true }
        if thread.isBulk || incoming.isAutomated { return false }
        if isNoReplyAddress(incoming.from.email) {
            return incoming.replyTo.contains { !isNoReplyAddress($0.email) }
        }
        return true
    }

    /// True when an ask is only a request for an answer by email ("Reply to confirm the booking", "Confirm by reply"), as
    /// opposed to something to do (verify, pay, check).
    public static func asksOnlyForReply(_ ask: String) -> Bool {
        let words = ask.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init)
        guard let first = words.first else { return false }
        if ["reply", "respond", "answer"].contains(first) { return true }
        if first == "write" && words.dropFirst().first == "back" { return true }
        let text = " " + words.joined(separator: " ") + " "
        return text.contains(" by reply ") || text.contains(" by replying ")
    }

    /// The brief as the app should use it. For mail that cannot take a reply it offers no reply directions, and an ask that was
    /// only for a reply is just for reading. An ask to do something keeps it in Needs you, with nothing to reply.
    public static func guarded(_ brief: Brief, for thread: MailThread) -> Brief {
        guard !takesReply(thread) else { return brief }
        var brief = brief
        brief.directions = []
        if brief.kind == .needsYou && asksOnlyForReply(brief.ask) { brief.kind = .fyi }
        return brief
    }
}
