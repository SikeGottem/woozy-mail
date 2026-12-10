// Sets the user's answer to an invitation (accepted, tentative, declined, or back to not answered) through `gog calendar respond`, with an argument array.
import Foundation
import WoozyMailCore

extension GogCalendarSource {
    /// Google records the answer on the event; any note to the organizer is Google Calendar's own doing, as when answering in
    /// its own page. Nothing here writes or sends an email.
    public func respond(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool) async throws {
        let arguments = try Self.respondArguments(event, answer: answer, wholeSeries: wholeSeries, account: account())
        _ = try await run(arguments, failure: "Couldn't send your answer")
    }

    /// `--status` is gog's word for Google's responseStatus. The ids go after `--` so neither can be read as a flag. For the whole
    /// series of a repeating event the series' own id is used; gog's respond has no scope flag, so an occurrence's id answers
    /// only that time.
    static func respondArguments(_ event: CalendarEvent, answer: InviteAnswer, wholeSeries: Bool, account: String) throws -> [String] {
        let series = event.recurringEventID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = wholeSeries && series?.isEmpty == false ? series! : event.eventID
        guard !id.isEmpty, !event.calendarID.isEmpty else { throw MailError("This event's id isn't known, so it can't be answered here.") }
        return ["calendar", "respond", "--account=\(account)", "--json", "--no-input", "--status=\(answer.rawValue)", "--", event.calendarID, id]
    }
}
