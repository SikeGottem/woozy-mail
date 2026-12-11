// Search helpers for the list: merging what each search batch brings without moving rows already shown, and narrowing the list by Gmail-style operators (from:, is:unread, before:…).
import Foundation
import WoozyMailCore

extension AppModel {
    /// Adds a batch of search results under the rows already shown. A row that comes again (the mailbox's copy of one first found
    /// on this Mac) is freshened where it stands, so nothing jumps.
    static func merging(_ batch: [InboxRow], into rows: [InboxRow], seen: inout Set<String>) -> [InboxRow] {
        var rows = rows
        for row in batch {
            if seen.insert(row.id).inserted {
                rows.append(row)
            } else if let index = rows.firstIndex(where: { $0.id == row.id }) {
                rows[index] = row
            }
        }
        return rows
    }

    /// The parsed search when the field holds more than plain words (an operator, even one typed halfway, a "phrase" or a
    /// -word), else nil and the list keeps its plain word match.
    static func listOperators(_ text: String) -> MailQuery? {
        let query = MailQuery(text)
        let plain = query.words.joined(separator: " ").lowercased() == text.lowercased().split(separator: " ").joined(separator: " ")
        return plain ? nil : query
    }

    /// Whether a row of the list stays while the field holds operators. Words may also be found in the brief's ask and the
    /// account's name, as with plain words. An operator this can't check hides every row: the search of all mail answers it.
    /// One typed halfway ("from:") hides nothing yet.
    static func listKeeps(_ row: InboxRow, _ query: MailQuery, ask: String?, now: Date, labelNamesByID: [String: String] = [:]) -> Bool {
        query.isEmpty || query.matches(row.thread, inInbox: nil, now: now, alsoText: "\(ask ?? "") \(row.account.label)", labelNamesByID: labelNamesByID)
    }
}
