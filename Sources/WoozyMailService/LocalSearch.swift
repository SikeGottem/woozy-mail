// Finds mail already kept on this Mac for a search, at once, so the first results show before any mailbox has answered.
import Foundation
import WoozyMailCore

enum LocalSearch {
    /// How many stored threads the first, coarse pass hands over to be checked one by one.
    static let candidateLimit = 400

    /// The cache is looked through only when every part of the search is understood and there are words to look for. A list
    /// asked for by flags alone (Starred, Sent, Archived) is left to the mailboxes, so it never fills with everything kept.
    static func applies(_ query: MailQuery) -> Bool {
        query.unsupported.isEmpty && query.hasText
    }

    /// Words the SQL pass can look for in the stored JSON as they are: plain printable ASCII, without the quote, backslash
    /// and slash the JSON writer escapes. Anything else (accented letters, which LIKE won't fold) is left to the check after.
    static func prefilterTerms(_ query: MailQuery) -> [String] {
        (query.terms + query.from + query.to + query.subject).filter { term in
            term.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value < 0x7f && $0 != "\"" && $0 != "\\" && $0 != "/" }
        }
    }

    /// Kept threads of these accounts that match, newest first. Reads only.
    static func threads(in store: MailStore, query: MailQuery, accounts: Set<String>, limit: Int, now: Date) -> [MailThread] {
        guard applies(query), limit > 0 else { return [] }
        let candidates = store.candidateThreads(containing: prefilterTerms(query), since: query.earliest(now: now), limit: candidateLimit)
        let found = candidates.filter { candidate in
            accounts.contains(candidate.thread.accountID) && !candidate.thread.messages.isEmpty
                && query.matches(candidate.thread, inInbox: candidate.inInbox, now: now)
        }
        return Array(found.prefix(limit).map(\.thread))
    }
}
