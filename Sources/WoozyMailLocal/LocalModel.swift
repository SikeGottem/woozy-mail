// The seam to Apple's built-in on-device language model: what the engine asks of it, and the one type that really calls it through the Foundation Models framework.
import Foundation
import FoundationModels

/// Whether the on-device model can be used right now.
enum LocalAvailability: Equatable, Sendable {
    case ready
    /// Why not, in words the status line can show.
    case off(String)
}

enum LocalModelError: Error, Equatable {
    /// The email did not fit in what the model can read at once. The engine tries again with less of it.
    case tooLong
    case failed(String)
}

/// A small language model on this Mac. It has no tools: it turns text into fields or into text, and nothing else.
protocol LocalModel: Sendable {
    func availability() -> LocalAvailability
    /// About how many characters of email it can be given at once, beside the instructions and its answer.
    var readingBudget: Int { get }
    /// The brief's fields, shaped as `BriefValidator` reads them.
    func brief(instructions: String, prompt: String) async throws -> [String: Any]
    /// One event's fields ("title", "quote", "date", "time", "end_time", "place").
    func event(instructions: String, prompt: String) async throws -> [String: Any]
    func text(instructions: String, prompt: String) async throws -> String
}

/// The first of two short readings of a thread: what it is about and what to do. A small model does each job better alone
/// than both at once, and it writes fields in this order, so the summary comes before the label that depends on it.
@Generable
struct SummaryFields {
    @Guide(description: "One or two plain sentences saying what the newest message asks the user to do, or tells the user. Write about the sender by name, as an outsider would: never I, we, me or you.")
    var want: String
    @Guide(description: "needsYou when the sender is waiting on the user to reply, decide or do something. fyi when there is nothing for the user to do. Automated or no-reply mail is needsYou only when the user must act, such as verify, pay or check a sign-in.", .anyOf(["needsYou", "fyi"]))
    var kind: String
    @Guide(description: "At most 8 words. For needsYou, what the user is asked to do, starting with the verb, never the sender's name or the due day. For fyi, what the email tells the user.")
    var ask: String
    @Guide(description: "Different definite answers the user might give to what was asked, each 2 to 6 words, written as the user would say it. None for fyi or for automated or no-reply mail.", .maximumCount(3))
    var directions: [String]
    @Guide(description: "What the user should do next about this email, starting with a verb and naming the person or thing.")
    var taskTitle: String
    @Guide(description: "high when someone is waiting and there is a near deadline, money or a client. critical only when due within a day. low for minor things.", .anyOf(["critical", "high", "medium", "low"]))
    var taskPriority: String
}

/// The second reading: only the words that state a day. No dates are asked for. The day and time are worked out in Swift from
/// the quoted words, which the model finds far more reliably than it adds up a date.
@Generable
struct DatesFields {
    @Guide(description: "The whole sentence, copied exactly from the email, that states the day and time of a meeting, call, visit, class or other event the user is invited to. Empty when the email mentions no such event.")
    var eventQuote: String
    @Guide(description: "A short name for that event, or empty")
    var eventTitle: String
    @Guide(description: "Where that event is, in the email's own words, or empty")
    var eventPlace: String
    @Guide(description: "The whole sentence, copied exactly from the email, that says by which day the user must send, finish or answer something. Empty when no such day is stated. Never guess: soon or ASAP is empty.")
    var deadlineQuote: String
}

extension SummaryFields {
    /// The nested shape `BriefValidator` reads, with the dates reading folded in. An empty quote means "none stated".
    func object(with dates: DatesFields) -> [String: Any] {
        var object: [String: Any] = [
            "kind": kind, "ask": ask, "want": want, "directions": directions,
            "task": ["title": taskTitle, "priority": taskPriority] as [String: Any],
        ]
        if !dates.deadlineQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            object["deadline"] = ["quote": dates.deadlineQuote]
        }
        if !dates.eventQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            object["event"] = ["quote": dates.eventQuote, "title": dates.eventTitle, "place": dates.eventPlace]
        }
        return object
    }
}

/// What the model fills in for one event, from an event page or from a thread the user asked to put in the calendar.
@Generable
struct PageEventFields {
    @Guide(description: "The exact words copied from the text that state the day and time of the event, under 16 words. Empty when the text states no day for an event.")
    var quote: String
    @Guide(description: "A short name for the event that says what it is, and who it is with when the text says")
    var title: String
    @Guide(description: "The event day as YYYY-MM-DD, or empty")
    var date: String
    @Guide(description: "The start as HH:MM in 24-hour time, or empty")
    var time: String
    @Guide(description: "The end as HH:MM in 24-hour time, or empty")
    var endTime: String
    @Guide(description: "Where it is, in the text's own words, or empty")
    var place: String

    var object: [String: Any] {
        ["quote": quote, "title": title, "date": date, "time": time, "end_time": endTime, "place": place]
    }
}

/// Apple's on-device model. Every call gets a fresh session, so nothing one email says can carry into the next.
struct AppleLocalModel: LocalModel {
    func availability() -> LocalAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.appleIntelligenceNotEnabled):
            return .off("Apple Intelligence is turned off, so new emails aren't sorted. Turn it on in System Settings.")
        case .unavailable(.modelNotReady):
            return .off("The on-device model is still getting ready, so new emails aren't sorted yet.")
        case .unavailable(.deviceNotEligible):
            return .off("This Mac can't run the on-device model, so new emails aren't sorted.")
        case .unavailable:
            return .off("The on-device model isn't available, so new emails aren't sorted.")
        }
    }

    /// The model's window is counted in tokens. Room is left for the instructions, the field descriptions and the answer, and
    /// three characters a token is a safe reading of ordinary English.
    var readingBudget: Int {
        var tokens = 4_096
        if #available(macOS 26.4, *) { tokens = SystemLanguageModel.default.contextSize }
        return min(max((tokens - 1_900) * 3, 2_400), 12_000)
    }

    func brief(instructions: String, prompt: String) async throws -> [String: Any] {
        try await run {
            // Two fresh sessions: neither reading sees the other's answer.
            let summary = try await LanguageModelSession(instructions: instructions)
                .respond(to: prompt, generating: SummaryFields.self, options: GenerationOptions(sampling: .greedy)).content
            let dates = try await LanguageModelSession(instructions: instructions)
                .respond(to: prompt, generating: DatesFields.self, options: GenerationOptions(sampling: .greedy)).content
            return summary.object(with: dates)
        }
    }

    func event(instructions: String, prompt: String) async throws -> [String: Any] {
        try await run {
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: prompt, generating: PageEventFields.self, options: GenerationOptions(sampling: .greedy)).content.object
        }
    }

    func text(instructions: String, prompt: String) async throws -> String {
        try await run {
            let session = LanguageModelSession(instructions: instructions)
            // Warm enough that a note comes back in other words; at 0.3 it came back as it went in.
            return try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.8)).content
        }
    }

    private func run<Value>(_ work: () async throws -> Value) async throws -> Value {
        do {
            return try await work()
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: throw LocalModelError.tooLong
            case .guardrailViolation: throw LocalModelError.failed("The on-device model's safety filter stopped this one.")
            case .refusal: throw LocalModelError.failed("The on-device model declined this one.")
            case .unsupportedLanguageOrLocale: throw LocalModelError.failed("The on-device model doesn't read this email's language.")
            case .assetsUnavailable: throw LocalModelError.failed("The on-device model isn't ready yet.")
            case .rateLimited, .concurrentRequests: throw LocalModelError.failed("The on-device model was busy.")
            default: throw LocalModelError.failed("The on-device model couldn't read this one.")
            }
        } catch let error as LocalModelError {
            throw error
        } catch {
            throw LocalModelError.failed("The on-device model couldn't read this one.")
        }
    }
}
