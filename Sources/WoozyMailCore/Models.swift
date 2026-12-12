// The value types every part of Woozy Mail shares: accounts, threads, messages, Claude's brief, task links and the inbox snapshot the app draws.
import Foundation

/// `imap` is any other mailbox, read over IMAP and sent through SMTP.
public enum MailAccountKind: String, Codable, Sendable { case gmail, outlook, imap }

/// One mailbox. `id` is the email address, lowercased.
public struct MailAccount: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var email: String
    public var kind: MailAccountKind
    /// Short name shown beside the row's dot, e.g. "Personal", "Freelance", "Work".
    public var label: String
    /// Index into the theme's account dot colours.
    public var colorIndex: Int

    public init(email: String, kind: MailAccountKind, label: String, colorIndex: Int = 0) {
        self.id = email.lowercased()
        self.email = email
        self.kind = kind
        self.label = label
        self.colorIndex = colorIndex
    }
}

public struct MailAddress: Codable, Hashable, Sendable {
    public var name: String?
    public var email: String
    public init(name: String? = nil, email: String) { self.name = name; self.email = email }
    /// The name if there is one, else the part of the address before the @.
    public var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespaces).isEmpty { return name }
        return email.split(separator: "@").first.map(String.init) ?? email
    }
}

/// A file sent with a message. Only what is needed to show it and fetch it on a click: the file itself is never kept here.
public struct MailAttachment: Codable, Hashable, Identifiable, Sendable {
    /// The provider's id for the file within its message (Gmail's attachmentId).
    public var id: String
    public var messageID: String
    /// The file name as the sender gave it. Untrusted: made safe by `AttachmentNames.safe` before it touches the disk.
    public var name: String
    /// Bytes, as the provider states it.
    public var size: Int
    public var mimeType: String
    public init(id: String, messageID: String, name: String, size: Int, mimeType: String) {
        self.id = id; self.messageID = messageID; self.name = name; self.size = size; self.mimeType = mimeType
    }
}

public struct MailMessage: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var threadID: String
    public var from: MailAddress
    public var to: [MailAddress]
    public var cc: [MailAddress]
    public var subject: String
    public var date: Date
    /// Cleaned plain text: no HTML, no quoted earlier replies, no tracking junk. Untrusted data.
    public var bodyText: String
    public var snippet: String
    public var isFromMe: Bool
    /// The message's original HTML, when it had any. Untrusted. Only set on a thread fresh from a provider: the cache keeps it in
    /// its own table and hands threads out without it, so inbox snapshots stay small. Ask the service for it by message id.
    public var bodyHTML: String?
    /// Files sent with it, not counting images drawn inside the email itself.
    public var attachments: [MailAttachment]
    /// Where the sender asked for answers to go (the Reply-To header), when that is not the From address. A reply goes there.
    public var replyTo: [MailAddress]
    /// Its headers say a machine sent it (Auto-Submitted, a List-Id or List-Unsubscribe, Precedence bulk or list), as far as the
    /// provider shows them. Such a message cannot take a reply. See `AutomatedMail`.
    public var isAutomated: Bool
    /// The List-Unsubscribe header's value as sent (RFC 2369), and the List-Unsubscribe-Post header's (RFC 8058). Kept so the app can
    /// offer Unsubscribe from what the sender's headers say, never from a link in the body. Nil when the provider does not show them.
    public var listUnsubscribe: String?
    public var listUnsubscribePost: String?
    /// The quoted earlier mail the cleaner cut from `bodyText` (a reply's "On … wrote:" and what follows), cleaned and capped, so the
    /// reader can ask to see it. Untrusted data. Nil when nothing was cut. Never sent to Claude: briefs read `bodyText` only.
    public var quotedText: String?

    public init(id: String, threadID: String, from: MailAddress, to: [MailAddress] = [], cc: [MailAddress] = [],
                subject: String, date: Date, bodyText: String, snippet: String = "", isFromMe: Bool = false, bodyHTML: String? = nil,
                attachments: [MailAttachment] = [], replyTo: [MailAddress] = [], isAutomated: Bool = false,
                listUnsubscribe: String? = nil, listUnsubscribePost: String? = nil, quotedText: String? = nil) {
        self.quotedText = quotedText
        self.listUnsubscribe = listUnsubscribe; self.listUnsubscribePost = listUnsubscribePost
        self.id = id; self.threadID = threadID; self.from = from; self.to = to; self.cc = cc
        self.subject = subject; self.date = date; self.bodyText = bodyText; self.snippet = snippet; self.isFromMe = isFromMe
        self.bodyHTML = bodyHTML; self.attachments = attachments; self.replyTo = replyTo; self.isAutomated = isAutomated
    }
}

extension MailMessage {
    /// Messages cached before attachments were kept have no `attachments` field; they read as having none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        threadID = try c.decode(String.self, forKey: .threadID)
        from = try c.decode(MailAddress.self, forKey: .from)
        to = try c.decode([MailAddress].self, forKey: .to)
        cc = try c.decode([MailAddress].self, forKey: .cc)
        subject = try c.decode(String.self, forKey: .subject)
        date = try c.decode(Date.self, forKey: .date)
        bodyText = try c.decode(String.self, forKey: .bodyText)
        snippet = try c.decode(String.self, forKey: .snippet)
        isFromMe = try c.decode(Bool.self, forKey: .isFromMe)
        bodyHTML = try c.decodeIfPresent(String.self, forKey: .bodyHTML)
        attachments = try c.decodeIfPresent([MailAttachment].self, forKey: .attachments) ?? []
        replyTo = try c.decodeIfPresent([MailAddress].self, forKey: .replyTo) ?? []
        isAutomated = try c.decodeIfPresent(Bool.self, forKey: .isAutomated) ?? false
        listUnsubscribe = try c.decodeIfPresent(String.self, forKey: .listUnsubscribe)
        listUnsubscribePost = try c.decodeIfPresent(String.self, forKey: .listUnsubscribePost)
        quotedText = try c.decodeIfPresent(String.self, forKey: .quotedText)
    }
}

public struct MailThread: Codable, Hashable, Identifiable, Sendable {
    /// The provider's own thread (Gmail) or conversation (Outlook) id.
    public var id: String
    public var accountID: String
    public var subject: String
    /// Oldest first. Never empty for a thread a provider returns.
    public var messages: [MailMessage]
    public var isUnread: Bool
    /// Receipts, newsletters, no-reply senders. Never briefed by Claude; folded into "Everything else".
    public var isBulk: Bool
    public var webURL: URL?
    /// Starred in Gmail (flagged in Outlook). A starred thread is never folded with receipts and newsletters.
    public var isStarred: Bool
    /// Marked important by Gmail. Kept so the Important list can show what this Mac already has before Gmail is asked.
    public var isImportant: Bool
    /// User-managed label IDs applied to this thread, normalized and sorted (system labels excluded).
    public var labelIDs: [String]

    public init(id: String, accountID: String, subject: String, messages: [MailMessage], isUnread: Bool = false,
                isBulk: Bool = false, webURL: URL? = nil, isStarred: Bool = false, isImportant: Bool = false,
                labelIDs: [String] = []) {
        self.id = id; self.accountID = accountID; self.subject = subject; self.messages = messages
        self.isUnread = isUnread; self.isBulk = isBulk; self.webURL = webURL; self.isStarred = isStarred
        self.isImportant = isImportant; self.labelIDs = MailLabelSafety.normalizeUserLabelIDs(labelIDs)
    }

    /// True when any message carries a file.
    public var hasAttachments: Bool { messages.contains { !$0.attachments.isEmpty } }

    /// Unique across accounts: "<accountID>/<thread id>".
    public var key: String { "\(accountID)/\(id)" }
    public var lastMessage: MailMessage? { messages.last }
    public var lastDate: Date { messages.last?.date ?? .distantPast }
    /// The newest message not written by the user: who a reply goes to and whose ask the brief describes.
    public var lastIncoming: MailMessage? { messages.last(where: { !$0.isFromMe }) }
    /// True when the user wrote the newest message.
    public var isReplied: Bool { messages.last?.isFromMe ?? false }
}

extension MailThread {
    /// Threads cached before stars and Gmail's important mark were kept have neither field; they read as not starred and not important.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        accountID = try c.decode(String.self, forKey: .accountID)
        subject = try c.decode(String.self, forKey: .subject)
        messages = try c.decode([MailMessage].self, forKey: .messages)
        isUnread = try c.decode(Bool.self, forKey: .isUnread)
        isBulk = try c.decode(Bool.self, forKey: .isBulk)
        webURL = try c.decodeIfPresent(URL.self, forKey: .webURL)
        isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
        isImportant = try c.decodeIfPresent(Bool.self, forKey: .isImportant) ?? false
        labelIDs = MailLabelSafety.normalizeUserLabelIDs(
            try c.decodeIfPresent([String].self, forKey: .labelIDs) ?? []
        )
    }
}

public enum BriefKind: String, Codable, Sendable {
    /// Someone is waiting on the user.
    case needsYou
    /// Worth reading, nothing to do.
    case fyi
}

public enum TaskPriority: String, Codable, CaseIterable, Sendable { case critical, high, medium, low }

/// A deadline the email itself states. Never invented: `quote` is the exact words it came from.
public struct BriefDeadline: Codable, Hashable, Sendable {
    /// "YYYY-MM-DD", Sydney calendar day.
    public var date: String
    /// "HH:MM" 24-hour, when the email gives a time.
    public var time: String?
    public var quote: String
    public init(date: String, time: String? = nil, quote: String) { self.date = date; self.time = time; self.quote = quote }
}

/// An event the email itself states (a meeting, a site walk, a webinar). Never invented: `quote` is the exact words its day came
/// from, in the email or, when `source` is set, on the event page the email links to.
public struct BriefEvent: Codable, Hashable, Sendable {
    public var title: String
    /// "YYYY-MM-DD", Sydney calendar day.
    public var date: String
    /// "HH:MM" 24-hour start in Sydney time. Nil is an all-day event.
    public var time: String?
    /// "HH:MM" 24-hour end, only when one is stated. An event with a start and no end is written as one hour.
    public var endTime: String?
    public var place: String?
    public var quote: String
    /// The event page this was read from, when it did not come from the email's own words.
    public var source: URL?
    public init(title: String, date: String, time: String? = nil, endTime: String? = nil, place: String? = nil, quote: String, source: URL? = nil) {
        self.title = title; self.date = date; self.time = time; self.endTime = endTime; self.place = place; self.quote = quote; self.source = source
    }
}

/// What Add to calendar writes.
public struct NewEvent: Hashable, Sendable {
    public var event: BriefEvent
    /// The Google account whose main calendar gets the event.
    public var accountEmail: String
    /// Goes in the event's description: who the email was from and a link back to it.
    public var notes: String
    public init(event: BriefEvent, accountEmail: String, notes: String = "") {
        self.event = event; self.accountEmail = accountEmail; self.notes = notes
    }
}

/// An event this app added, with what is needed to find it again or take it back out.
public struct CreatedEvent: Codable, Hashable, Sendable {
    public var id: String
    public var calendarID: String
    public var accountEmail: String
    /// The event in Google Calendar on the web, when the calendar gave a link back.
    public var webURL: URL?
    public init(id: String, calendarID: String, accountEmail: String, webURL: URL? = nil) {
        self.id = id; self.calendarID = calendarID; self.accountEmail = accountEmail; self.webURL = webURL
    }
}

/// A calendar event made from a thread.
public struct EventLink: Codable, Hashable, Sendable {
    public var threadKey: String
    public var created: CreatedEvent
    public var event: BriefEvent
    public var createdAt: Date
    public init(threadKey: String, created: CreatedEvent, event: BriefEvent, createdAt: Date) {
        self.threadKey = threadKey; self.created = created; self.event = event; self.createdAt = createdAt
    }
}

/// What one fetched event page gave: the event its own structured data states, if it has any, and its visible words for a
/// model to read otherwise. All of it is untrusted text written by whoever runs the page.
public struct EventPage: Hashable, Sendable {
    /// Where the fetch ended up after redirects.
    public var url: URL
    public var event: BriefEvent?
    public var title: String
    /// Visible words only, capped.
    public var text: String
    public init(url: URL, event: BriefEvent? = nil, title: String = "", text: String = "") {
        self.url = url; self.event = event; self.title = title; self.text = text
    }
}

public struct SuggestedTask: Codable, Hashable, Sendable {
    public var title: String
    public var project: String?
    public var priority: TaskPriority
    public init(title: String, project: String? = nil, priority: TaskPriority = .medium) {
        self.title = title; self.project = project; self.priority = priority
    }
}

/// Intelligent semantic label assigned by the AI scanner in the same single brief pass (zero extra API calls).
public enum BriefLabel: String, Codable, CaseIterable, Hashable, Sendable {
    case action
    case finance
    case meeting
    case travel
    case shipping
    case updates
    case personal
    case promo

    public var displayName: String {
        switch self {
        case .action: "Action"
        case .finance: "Finance"
        case .meeting: "Meeting"
        case .travel: "Travel"
        case .shipping: "Delivery"
        case .updates: "Update"
        case .personal: "Personal"
        case .promo: "Promo"
        }
    }

    public var symbolName: String {
        switch self {
        case .action: "bolt.fill"
        case .finance: "creditcard"
        case .meeting: "calendar"
        case .travel: "airplane"
        case .shipping: "shippingbox"
        case .updates: "bell"
        case .personal: "person"
        case .promo: "tag"
        }
    }
}

/// AI-assessed importance level for auto-sorting genuine urgent/VIP mail above low-signal noise.
public enum BriefImportance: String, Codable, CaseIterable, Hashable, Sendable {
    case high
    case normal
    case low
}

/// What Claude prepared for a thread before it is opened. A brief never contains a drafted reply.
public struct Brief: Codable, Hashable, Sendable {
    public var threadKey: String
    /// The message this brief was written for. A newer incoming message makes the brief stale.
    public var messageID: String
    public var kind: BriefKind
    /// What is asked, verb first and without the sender's name or the due day (both shown beside it), e.g. "Draft the 4 December posts".
    public var ask: String
    /// One or two sentences on what is being asked, or "Nothing to reply to." detail for an fyi.
    public var want: String
    public var deadline: BriefDeadline?
    /// 0 to 3 short reply directions, e.g. "Yes, Friday works". Labels only, never reply text.
    public var directions: [String]
    public var task: SuggestedTask
    /// An event the thread states, for Add to calendar. Nil when it states none, and in briefs written before events were read.
    public var event: BriefEvent?
    /// Optional semantic category for intelligent inbox labeling (nil on older cached briefs).
    public var label: BriefLabel?
    /// Optional importance signal for auto-sorting (nil on older cached briefs).
    public var importance: BriefImportance?
    /// Optional calibrated probability (0.0–1.0) that this email is low-value noise/promo (e.g. from Jev System 1).
    public var noiseConfidence: Double?
    /// Optional calibrated probability (0.0–1.0) that a human expects a reply/action (e.g. from Jev System 1).
    public var needsReplyConfidence: Double?
    /// Optional AI-suggested user labels for this thread (nil on older cached briefs or when none match).
    public var suggestedLabels: [SuggestedLabel]?
    public var generatedAt: Date

    public init(threadKey: String, messageID: String, kind: BriefKind, ask: String, want: String, deadline: BriefDeadline? = nil,
                directions: [String] = [], task: SuggestedTask, event: BriefEvent? = nil,
                label: BriefLabel? = nil, importance: BriefImportance? = nil,
                noiseConfidence: Double? = nil, needsReplyConfidence: Double? = nil,
                suggestedLabels: [SuggestedLabel]? = nil, generatedAt: Date) {
        self.threadKey = threadKey; self.messageID = messageID; self.kind = kind; self.ask = ask; self.want = want
        self.deadline = deadline; self.directions = directions; self.task = task; self.event = event
        self.label = label; self.importance = importance
        self.noiseConfidence = noiseConfidence; self.needsReplyConfidence = needsReplyConfidence
        self.suggestedLabels = suggestedLabels
        self.generatedAt = generatedAt
    }
}

/// A Woozy Todo task made from a thread.
public struct TaskLink: Codable, Hashable, Sendable {
    public var threadKey: String
    public var taskID: Int
    public var title: String
    public var project: String?
    /// "YYYY-MM-DD" when the task has a due date.
    public var dueDate: String?
    public var done: Bool
    public var createdAt: Date
    /// Woozy Todo's id for the change that made the task, which is what Undo hands back to it. Nil for tasks made before Undo existed.
    public var changeID: String?
    public init(threadKey: String, taskID: Int, title: String, project: String? = nil, dueDate: String? = nil, done: Bool = false, createdAt: Date, changeID: String? = nil) {
        self.threadKey = threadKey; self.taskID = taskID; self.title = title; self.project = project
        self.dueDate = dueDate; self.done = done; self.createdAt = createdAt; self.changeID = changeID
    }
}

/// What the user confirmed in the Make task strip.
public struct NewTask: Hashable, Sendable {
    public var title: String
    public var project: String?
    public var priority: TaskPriority
    /// Only ever the brief's deadline, which carries its quote. Nil means no due date is written.
    public var deadline: BriefDeadline?
    /// Goes in the task description so the task opens the email again.
    public var threadURL: URL?
    public var senderLine: String
    public init(title: String, project: String? = nil, priority: TaskPriority = .medium, deadline: BriefDeadline? = nil, threadURL: URL? = nil, senderLine: String = "") {
        self.title = title; self.project = project; self.priority = priority; self.deadline = deadline
        self.threadURL = threadURL; self.senderLine = senderLine
    }
}

public struct CreatedTask: Hashable, Sendable {
    public var id: Int
    public var title: String
    /// Woozy Todo's id for the change, for Undo.
    public var changeID: String?
    public init(id: Int, title: String, changeID: String? = nil) { self.id = id; self.title = title; self.changeID = changeID }
}

/// A new email, not a reply. Plain text only.
public struct OutgoingEmail: Hashable, Sendable {
    /// The account it is sent from.
    public var accountID: String
    /// Bare addresses, already checked by `Recipients`.
    public var to: [String]
    public var cc: [String]
    /// Bare addresses no other recipient sees.
    public var bcc: [String]
    public var subject: String
    public var body: String
    /// Files on this Mac to send with it.
    public var attachments: [URL]
    public init(accountID: String, to: [String], cc: [String] = [], bcc: [String] = [], subject: String, body: String, attachments: [URL] = []) {
        self.accountID = accountID; self.to = to; self.cc = cc; self.bcc = bcc; self.subject = subject; self.body = body
        self.attachments = attachments
    }
}

/// Reads what was typed in a To or Cc field: addresses separated by commas, semicolons or new lines, each either bare or as
/// "Name <address>". Only a plain, complete address is accepted, so nothing typed there can become anything but a recipient.
public enum Recipients {
    static let address = try! NSRegularExpression(pattern: #"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}$"#)

    /// The addresses in order, without repeats, and whatever could not be read as one.
    public static func read(_ text: String) -> (valid: [String], invalid: [String]) {
        var valid: [String] = []
        var invalid: [String] = []
        for piece in text.split(whereSeparator: { ",;\n".contains($0) }) {
            var entry = piece.trimmingCharacters(in: .whitespaces)
            guard !entry.isEmpty else { continue }
            if let open = entry.lastIndex(of: "<"), entry.hasSuffix(">") {
                entry = String(entry[entry.index(after: open)..<entry.index(before: entry.endIndex)]).trimmingCharacters(in: .whitespaces)
            }
            let lower = entry.lowercased()
            if entry.count <= 254, address.firstMatch(in: entry, range: NSRange(entry.startIndex..., in: entry)) != nil {
                if !valid.contains(where: { $0.lowercased() == lower }) { valid.append(entry) }
            } else {
                invalid.append(entry)
            }
        }
        return (valid, invalid)
    }
}

/// Directions the app itself hands to a reply draft, as opposed to ones the user picked or typed.
public enum ReplyDirection {
    /// For an email that needs an answer when the brief offers no direction. It is an instruction to the writer, never words
    /// for the reply, so nothing may reword it into the reply or check the reply against it.
    public static let plainAnswer = "Answer what they asked, briefly. Where a decision of {me}'s is needed and {me} has not given it, say {me} will confirm."
}

public struct OutgoingReply: Hashable, Sendable {
    public var threadKey: String
    public var body: String
    /// True sends to everyone on the last incoming message, as Gmail's Reply all does. False sends to its sender alone.
    public var replyAll: Bool
    /// Files on this Mac to send with it.
    public var attachments: [URL]
    /// The newest incoming message when the reply was written. If someone has written on the thread since, the reply is held
    /// back, so it never goes to a person or a message the pane did not show. Nil skips the check.
    public var answering: String?
    public init(threadKey: String, body: String, replyAll: Bool = true, attachments: [URL] = [], answering: String? = nil) {
        self.threadKey = threadKey; self.body = body; self.replyAll = replyAll; self.attachments = attachments; self.answering = answering
    }
}

/// Whether Claude can read mail right now. The app works as a plain mail client in every state but `.ready`.
public enum EngineStatus: Hashable, Sendable {
    case ready
    /// The `claude` CLI is installed but not signed in. `fix` is the command to run, e.g. "claude auth login".
    case signedOut(fix: String)
    case missing
    case failing(message: String)
}

/// How the user signs off, per kind of recipient. Passed to the draft call.
/// Whose mail this is and how they write: the name replies are signed with and the model is told about, the two sign-offs,
/// and a few lines on their style. It is theirs to set, kept in `profile.json` in the app's own folder.
public struct VoiceProfile: Hashable, Sendable, Codable {
    /// The first name, as the model is told it and as a sign-off uses it: "Alex".
    public var name: String
    /// "Alex Chen".
    public var fullName: String
    /// For people they know: "Cheers,\nAlex C".
    public var casualSignOff: String
    /// For formal or new contacts: "Kind Regards,\nAlex".
    public var formalSignOff: String
    /// How they write, in their own words. Handed to the model as it is.
    public var style: String
    /// The kind of person they sound like, in a few words, for the small on-device model that has no room for `style`:
    /// "someone capable and friendly". It follows "like" in a sentence.
    public var likeness: String

    public init(name: String, fullName: String, casualSignOff: String, formalSignOff: String, style: String = VoiceProfile.plainStyle,
                likeness: String = VoiceProfile.plainLikeness) {
        self.name = name; self.fullName = fullName; self.casualSignOff = casualSignOff; self.formalSignOff = formalSignOff; self.style = style
        self.likeness = likeness
    }

    public static let plainLikeness = "someone capable and friendly"

    /// A profile saved before `likeness` was kept reads with the plain one.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        fullName = try c.decodeIfPresent(String.self, forKey: .fullName) ?? name
        casualSignOff = try c.decodeIfPresent(String.self, forKey: .casualSignOff) ?? "Cheers,\n\(name)"
        formalSignOff = try c.decodeIfPresent(String.self, forKey: .formalSignOff) ?? "Kind Regards,\n\(name)"
        style = try c.decodeIfPresent(String.self, forKey: .style) ?? VoiceProfile.plainStyle
        likeness = try c.decodeIfPresent(String.self, forKey: .likeness) ?? VoiceProfile.plainLikeness
    }

    /// A style that suits most people, offered at first launch for them to change.
    public static let plainStyle = """
    Polite but casual-professional, short and to the point. Warm, direct and relaxed, like someone capable writing to a person they \
    get on with: leads with the answer, uses contractions and plain everyday words, and is as casual as the sender is. Never \
    "I'd be happy to", "feel free", "I hope this finds you well" or "Just wanted to". Plain words, no filler, no exclamation marks, \
    no em dashes.
    """

    /// What a full name suggests: "Alex Chen" gives "Alex", "Cheers,\nAlex C" and "Kind Regards,\nAlex". One name gives no initial.
    public static func suggested(fullName: String) -> VoiceProfile {
        let parts = fullName.split(separator: " ").map(String.init)
        let first = parts.first ?? ""
        let initial = parts.count > 1 ? parts.last!.prefix(1).uppercased() : ""
        let short = initial.isEmpty ? first : "\(first) \(initial)"
        return VoiceProfile(name: first, fullName: parts.joined(separator: " "), casualSignOff: "Cheers,\n\(short)", formalSignOff: "Kind Regards,\n\(first)")
    }

    /// What the model is told about how to write: their style, then the opening and the two closings, then the one rule that
    /// is not theirs to change.
    public var guidance: String {
        func inline(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: "\\n") }
        return """
        \(style.trimmingCharacters(in: .whitespacesAndNewlines)) Open with "Hi <first name>,". Sign off "\(inline(casualSignOff))" for people \(name) knows, \
        "\(inline(formalSignOff))" for formal or new contacts. Never promise a date or fact that is not in the thread or the chosen direction.
        """
    }

    /// True when there is enough to sign a reply with.
    public var isUsable: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The made-up person the sample mail, the pictures and the tests are written for.
    public static let sample = suggested(fullName: "Alex Chen")

    /// Whose mail this is, right now. The app sets it at launch from `profile.json` and again when the setup is saved; until
    /// then, and in tests and pictures, it is the sample person.
    public static var current: VoiceProfile {
        get { holder.get() }
        set { holder.set(newValue) }
    }
    private static let holder = ProfileHolder()

    /// True when a line is how this person signs their name: the first name, the full name, or the first name and an initial.
    public func signs(_ line: String) -> Bool {
        let plain = line.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let parts = fullName.lowercased().split(separator: " ").map(String.init)
        var forms: Set<String> = [name.lowercased(), fullName.lowercased()]
        if parts.count > 1, let first = parts.first, let last = parts.last { forms.insert("\(first) \(last.prefix(1))") }
        return !plain.isEmpty && forms.contains(plain)
    }

    /// Prompts are written once with `{me}`, `{me-full}` and `{me-like}` where the person goes. This puts them in.
    public func fill(_ template: String) -> String {
        template.replacingOccurrences(of: "{me-full}", with: fullName).replacingOccurrences(of: "{me-like}", with: likeness)
            .replacingOccurrences(of: "{me}", with: name)
    }

    /// Reads a saved profile. Nil when there is none or it cannot be read.
    public static func load(from url: URL) -> VoiceProfile? {
        guard let data = try? Data(contentsOf: url), let profile = try? JSONDecoder().decode(VoiceProfile.self, from: data), profile.isUsable else { return nil }
        return profile
    }

    /// Writes the profile as a private file, in one step.
    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try PlatformPaths.writeAtomically(try encoder.encode(self), to: url, privatePermissions: true)
    }
}

private final class ProfileHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var value = VoiceProfile.suggested(fullName: "Alex Chen")
    func get() -> VoiceProfile { lock.withLock { value } }
    func set(_ new: VoiceProfile) { lock.withLock { value = new } }
}

/// What a reply draft is written with besides the thread and the note: things the app worked out itself, so a small model
/// does not have to hold them in its window or guess them.
public struct DraftContext: Hashable, Sendable {
    /// One-line facts about the user's side that the reply may use, each worked out in code: "the user's calendar is free at that time."
    public var facts: [String]
    /// How he opened his last email to this person ("Hey"), when he has written to them before.
    public var greeting: String?
    /// How he signed that email off ("Cheers,\nAlex C").
    public var signOff: String?
    /// Compact dated summaries of recent prior threads with this sender (untrusted historical context from local mail.db).
    public var history: [String]
    /// Short examples of real emails the user recently sent (for natural voice & brevity matching).
    public var voiceSamples: [String]
    public init(facts: [String] = [], greeting: String? = nil, signOff: String? = nil, history: [String] = [], voiceSamples: [String] = []) {
        self.facts = facts
        self.greeting = greeting
        self.signOff = signOff
        self.history = history
        self.voiceSamples = voiceSamples
    }
    public static let none = DraftContext()

    private static let quotedHeaderRegex = try! NSRegularExpression(pattern: #"^On .+ wrote:$"#)
    private static let greetingRegex = try! NSRegularExpression(pattern: #"^(hi|hey|hello|dear|morning|good morning|good afternoon)\b"#, options: [.caseInsensitive])
    private static let signOffRegex = try! NSRegularExpression(pattern: #"^(cheers|kind regards|regards|best|best regards|thanks|thank you|many thanks|warm regards|talk soon)[,.!]?$"#, options: [.caseInsensitive])

    private static func firstMatch(_ regex: NSRegularExpression, in text: String) -> NSTextCheckingResult? {
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
    }

    /// The greeting word and sign-off of the newest message the user wrote to `email` in `threads`, newest thread first. Only a
    /// short opening line ("Hey Maren,") and a short closing block ending in his name count: anything else is left for the default.
    public static func habits(with email: String, in threads: [MailThread]) -> (greeting: String?, signOff: String?) {
        var mine: [MailMessage] = []
        for thread in threads {
            for message in thread.messages where message.isFromMe && message.to.contains(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
                mine.append(message)
            }
        }
        if mine.count > 1 {
            mine.sort { $0.date > $1.date }
        }
        for message in mine.prefix(5) {
            let lines = message.bodyText.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
            // Stop at the quoted email below his own words.
            let own = Array(lines.prefix { !$0.hasPrefix(">") && firstMatch(quotedHeaderRegex, in: $0) == nil })
            var greeting: String?
            if let first = own.first(where: { !$0.isEmpty }),
               first.count <= 40,
               let match = firstMatch(greetingRegex, in: first),
               let range = Range(match.range, in: first) {
                let word = String(first[range])
                greeting = word.prefix(1).uppercased() + word.dropFirst().lowercased()
            }
            var signOff: String?
            let tail = own.filter { !$0.isEmpty }.suffix(2)
            if tail.count == 2, let close = tail.first, let name = tail.last,
               firstMatch(signOffRegex, in: close) != nil,
               VoiceProfile.current.signs(name) {
                signOff = close + "\n" + name
            }
            if greeting != nil || signOff != nil { return (greeting, signOff) }
        }
        return (nil, nil)
    }
}

/// One inbox row: a thread with whatever is known about it.
/// The user's standing choice for one sender: always in the main list, or always folded with receipts and newsletters.
public enum SenderRule: String, Codable, Hashable, Sendable {
    case show, fold
}

public struct InboxRow: Hashable, Identifiable, Sendable {
    public var thread: MailThread
    public var account: MailAccount
    /// Set when the user's rule for this sender decided `thread.isBulk`, rather than the automatic checks.
    public var senderRule: SenderRule?
    /// The address a sender rule is keyed on: whoever wrote the newest incoming message, lowercased.
    public var ruleAddress: String? { InboxRow.ruleAddress(for: thread) }
    public static func ruleAddress(for thread: MailThread) -> String? {
        let email = (thread.lastIncoming?.from ?? thread.messages.first?.from)?.email.lowercased() ?? ""
        return email.isEmpty ? nil : email
    }
    /// The thread with the user's sender rule applied on top of the automatic bulk check.
    public static func applying(_ rules: [String: SenderRule], to thread: MailThread) -> (MailThread, SenderRule?) {
        guard let address = ruleAddress(for: thread), let rule = rules[address] else { return (thread, nil) }
        var thread = thread
        thread.isBulk = rule == .fold
        return (thread, rule)
    }
    /// Nil while Claude has not read it (or cannot). The row then shows the subject.
    public var brief: Brief?
    public var link: TaskLink?
    /// The calendar event made from this thread, if one was.
    public var event: EventLink?
    /// Set while the row is snoozed on this Mac, and once it has woken until it is next opened.
    public var snooze: Snooze?
    /// Set once "Remind me if no reply" on this thread has come back unanswered, on this Mac: the row leads under No reply yet.
    public var followUp: FollowUp?
    /// The newest incoming message's id when he marked the email as handled by hand. A newer message from someone else
    /// leaves it behind, so the email can need him again.
    public var handled: String?
    /// True while his mark still covers the newest incoming message: the email reads as handled, not as needing him.
    public var isHandled: Bool { handled != nil && handled == thread.lastIncoming?.id }
    public var id: String { thread.key }
    public init(thread: MailThread, account: MailAccount, brief: Brief? = nil, link: TaskLink? = nil, event: EventLink? = nil) {
        self.thread = thread; self.account = account; self.brief = brief; self.link = link; self.event = event
    }
}

/// Everything the inbox screen draws, published whole each time anything changes.
public struct InboxSnapshot: Hashable, Sendable {
    /// Newest first. Includes bulk threads; the app folds those.
    public var rows: [InboxRow]
    public var engine: EngineStatus
    /// When mail was last fetched successfully from every account. Nil before the first sync.
    public var lastSync: Date?
    /// The newest brief's time: "Claude has read everything up to …". Nil when nothing is briefed.
    public var readUpTo: Date?
    /// Account id to a short error, for accounts whose last fetch failed. Old rows from that account stay, marked stale by this.
    public var accountErrors: [String: String]
    /// Inbox threads snoozed on this Mac and still asleep, soonest to wake first. They are not in `rows`.
    public var snoozed: [InboxRow]
    /// Inbox threads older than the fetch reaches: still in the mailbox, not in `rows`. The list says how many, so a short list
    /// is never read as the whole inbox.
    public var olderNotFetched: Int
    /// Every "Remind me if no reply" kept on this Mac, waiting or come back, by thread key: also those on mail out of the inbox.
    public var followUps: [String: FollowUp] = [:]
    /// All known user labels across connected accounts, sorted by account and name.
    public var labels: [MailLabel] = []
    /// Total known threads bearing each label, keyed by `MailLabel.key` ("<accountID>/<id>").
    public var labelCounts: [String: Int] = [:]
    /// Unread threads bearing each label, keyed by `MailLabel.key` ("<accountID>/<id>").
    public var labelUnreadCounts: [String: Int] = [:]
    public init(rows: [InboxRow] = [], engine: EngineStatus = .ready, lastSync: Date? = nil, readUpTo: Date? = nil, accountErrors: [String: String] = [:],
                snoozed: [InboxRow] = [], olderNotFetched: Int = 0, labels: [MailLabel] = [], labelCounts: [String: Int] = [:],
                labelUnreadCounts: [String: Int] = [:]) {
        self.rows = rows; self.engine = engine; self.lastSync = lastSync; self.readUpTo = readUpTo; self.accountErrors = accountErrors
        self.snoozed = snoozed; self.olderNotFetched = olderNotFetched
        self.labels = labels; self.labelCounts = labelCounts; self.labelUnreadCounts = labelUnreadCounts
    }
}
