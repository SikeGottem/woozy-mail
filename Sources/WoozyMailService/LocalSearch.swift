// Finds mail already kept on this Mac for a search, at once, so the first results show before any mailbox has answered.
import Foundation
import WoozyMailCore

enum LocalSearch {
    /// How many stored threads the first, coarse pass hands over to be checked one by one.
    static let candidateLimit = 400

    /// The cache is looked through when every part of the search is understood and there are words or labels to look for. A list
    /// asked for by mailbox flags alone (Starred, Sent, Archived) is left to the mailboxes, so it never fills with everything kept.
    static func applies(_ query: MailQuery) -> Bool {
        query.unsupported.isEmpty && (query.hasText || !query.labels.isEmpty)
    }

    /// Words the FTS5 index can prefilter on; `unicode61 remove_diacritics 2` handles accents and punctuation token boundaries.
    static func prefilterTerms(_ query: MailQuery) -> [String] {
        query.terms + query.from + query.to + query.subject
    }

    /// Kept threads of these accounts that match, newest first. Reads only.
    static func threads(in store: MailStore, query: MailQuery, accounts: Set<String>, limit: Int, now: Date) -> [MailThread] {
        guard applies(query), limit > 0, !accounts.isEmpty else { return [] }
        let candidates = store.candidateThreads(containing: prefilterTerms(query), accounts: accounts, since: query.earliest(now: now), limit: candidateLimit)
        let labelNamesByAccount: [String: [String: String]]
        if !query.labels.isEmpty || !query.excludedLabels.isEmpty {
            let lowerAccounts = Set(accounts.map { $0.lowercased() })
            var map: [String: [String: String]] = [:]
            for label in store.labels() where lowerAccounts.contains(label.accountID) {
                map[label.accountID, default: [:]][label.id] = label.name
            }
            labelNamesByAccount = map
        } else {
            labelNamesByAccount = [:]
        }
        let found = candidates.filter { candidate in
            let names = labelNamesByAccount[candidate.thread.accountID.lowercased()] ?? [:]
            return accounts.contains(candidate.thread.accountID) && !candidate.thread.messages.isEmpty
                && query.matches(candidate.thread, inInbox: candidate.inInbox, now: now, labelNamesByID: names)
        }
        return Array(found.prefix(limit).map(\.thread))
    }
}
