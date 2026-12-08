// Asks Apple's on-device model (FoundationModels) to clean up a typed task's title and describe its date; nothing leaves the Mac.
import Foundation
import FoundationModels
import WoozyTodoCore

/// Reads a typed task. Tests leave the panel's reader nil, so the deterministic parser is all they see.
protocol CaptureReader: Sendable {
    func read(_ text: String, now: Date) async throws -> ModelReading
}

@Generable
struct GeneratedTask {
    @Guide(description: "The task as a short, clean to-do title in sentence case. Fix typos and capitalise names. Remove filler like 'remind me to', 'I need to', 'gotta'. Remove the date and time words. Keep every name, number and specific detail. Do not add anything that was not typed.")
    var title: String

    @Guide(description: "How the date was given. none when no date or day is mentioned.")
    var dateKind: DateKind

    @Guide(description: "For weekday: the day name in lowercase, e.g. friday. Otherwise empty.")
    var weekday: String

    @Guide(description: "For weekday: true only if the text says 'next' before the day name.")
    var nextWeek: Bool

    @Guide(description: "For inDays: how many days from today, e.g. 'in 3 days' is 3. Otherwise 0.")
    var days: Int

    @Guide(description: "For dayMonth: the day of the month. Otherwise 0.")
    var day: Int

    @Guide(description: "For dayMonth: the month number 1-12. Otherwise 0.")
    var month: Int

    @Guide(description: "A time of day only if one was typed, as HH:mm on a 24-hour clock (7pm is 19:00, arvo is 15:00, morning is 09:00, tonight is 19:00). Empty if no time.")
    var time: String
}

@Generable
enum DateKind {
    case none, today, tomorrow, weekday, inDays, dayMonth
}

struct AppleCaptureReader: CaptureReader {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func prewarm() {
        guard isAvailable else { return }
        LanguageModelSession(instructions: instructions).prewarm()
    }

    private static let instructions = """
        You turn quick, messy to-do notes typed by a university student in Sydney into clean task titles and say when they're due. \
        Australian slang is common: arvo = afternoon, tmrw = tomorrow. Never invent a date that wasn't typed: \
        if no day or date words appear, dateKind is none.
        Titles start with a capital, capitalise people's names, brands and course codes, and expand lazy spellings (abt = about, w = with).
        Examples:
        "need to email nadia about the kelp posts by friday" -> title "Email Nadia about the Kelp posts", weekday friday
        "remind me to call kofi abt drift site this arvo" -> title "Call Kofi about the Drift site", today, 15:00
        "buy milk" -> title "Buy milk", none
        "mktg1140 quiz" -> title "MKTG1140 quiz", none
        """

    func read(_ text: String, now: Date) async throws -> ModelReading {
        let session = LanguageModelSession(instructions: Self.instructions)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_AU")
        formatter.timeZone = TodoDatabase.timeZone
        formatter.dateFormat = "EEEE d MMMM yyyy, h:mm a"
        let prompt = "Today is \(formatter.string(from: now)).\nTask typed: \(text)"
        let response = try await session.respond(to: prompt, generating: GeneratedTask.self,
                                                 options: GenerationOptions(sampling: .greedy))
        let g = response.content
        let date: ModelDate
        switch g.dateKind {
        case .none: date = .none
        case .today: date = .today
        case .tomorrow: date = .tomorrow
        case .inDays: date = .inDays(g.days)
        case .dayMonth: date = .dayMonth(day: g.day, month: g.month, year: nil)
        case .weekday:
            let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            let key = g.weekday.lowercased().trimmingCharacters(in: .whitespaces)
            if let index = names.firstIndex(where: { $0.hasPrefix(String(key.prefix(3))) && key.count >= 3 }) {
                date = .weekday(index + 1, next: g.nextWeek)
            } else {
                date = .none
            }
        }
        let time = g.time.trimmingCharacters(in: .whitespaces)
        return ModelReading(title: g.title, date: date, time: time.isEmpty ? nil : time)
    }
}
