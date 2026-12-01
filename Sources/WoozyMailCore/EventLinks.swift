// Picks the link in an email most likely to lead to an event page (tickets, RSVP, registration), so the app can offer to read it. Never a link that does something when fetched.
import Foundation

public enum EventLinks {
    public struct Candidate: Hashable, Sendable {
        /// The words the email put on the link, or its site name when it was a bare address.
        public var label: String
        public var url: URL
        /// The site, without "www.".
        public var site: String
    }

    /// Sites whose pages are event pages.
    static let eventSites = ["eventbrite.", "lu.ma", "luma.com", "meetup.com", "humanitix.com", "trybooking.com", "ticketek.", "ticketmaster.",
                             "moshtix.", "partiful.com", "eventbee.", "tickettailor.com", "dice.fm", "ti.to", "addevent.com", "events.northfield.example"]
    /// Words on a link, or in its address, that say it leads to an event.
    static let eventWords = try! NSRegularExpression(pattern: #"\b(event|events|rsvp|register|registration|tickets?|book(?:ing)?s?|webinar|workshop|meetup|conference|invite|invitation|sign[ -]?up)\b"#, options: [.caseInsensitive])
    /// Links that act when fetched, or that are about the account and not an event. Fetching one of these is never offered.
    static let actingWords = try! NSRegularExpression(pattern: #"unsubscribe|opt[-_ ]?out|preferences|confirm|verify|verification|activate|accept|decline|reset|password|login|log[-_ ]?in|sign[-_ ]?in|token|magic|approve|reject|pay(?:ment)?|invoice|checkout|cancel|delete|remove|track(?:ing)?|click\\.|view[-_ ]?in[-_ ]?browser|privacy|terms"#, options: [.caseInsensitive])

    /// The best candidate in the newest incoming message, or nil. Only https links are ever offered.
    public static func candidate(in thread: MailThread) -> Candidate? {
        guard let message = thread.lastIncoming ?? thread.messages.last else { return nil }
        return candidates(in: message.bodyText).first
    }

    /// Candidates in the order they should be offered: known event sites first, then links whose words say "event".
    public static func candidates(in bodyText: String) -> [Candidate] {
        var known: [Candidate] = []
        var worded: [Candidate] = []
        var seen: Set<String> = []
        for piece in BodyText.pieces(bodyText) {
            guard case .link(let label, let url) = piece, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { continue }
            let address = url.absoluteString
            guard seen.insert(address).inserted, !matches(actingWords, label), !matches(actingWords, address) else { continue }
            let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            let candidate = Candidate(label: label, url: url, site: site)
            if eventSites.contains(where: { site.contains($0) }) {
                known.append(candidate)
            } else if matches(eventWords, label) || matches(eventWords, url.path) {
                worded.append(candidate)
            }
        }
        return known + worded
    }

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
