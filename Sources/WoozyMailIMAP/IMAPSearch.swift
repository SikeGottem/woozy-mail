// Turns a parsed search (from:, to:, subject:, is:unread, before:, after:, words, "phrases") into IMAP SEARCH keys and the mailboxes to look in.
import Foundation
import WoozyMailCore

/// One part of a SEARCH: a keyword sent as it is (FROM, UNSEEN, a date) or a string sent quoted or as a literal.
enum SearchAtom: Equatable {
    case word(String)
    case value(String)
}

enum IMAPSearch {
    /// True when IMAP can answer the search as asked. Gmail's categories, `is:important`, and user labels (`label:` / `-label:`)
    /// have no reliable server-side IMAP SEARCH form (IMAP user labels live in Woozy's local store with optional custom keywords),
    /// so those queries defer cleanly to local filtering rather than issuing a misleading remote IMAP SEARCH.
    static func canAnswer(_ query: MailQuery) -> Bool {
        query.unsupported.isEmpty
            && !query.isEmpty
            && !query.important
            && query.labels.isEmpty
            && query.excludedLabels.isEmpty
    }

    /// Inbox, Archive and Sent, narrowed by in: and -in:. Two different in: places name a message in both, which no IMAP
    /// message is, and drafts, spam and the bin are never looked through.
    static func mailboxes(_ query: MailQuery, _ boxes: Mailboxes) -> [String] {
        guard query.inBoxes.count <= 1 else { return [] }
        let looked: [(MailQuery.Box, String?)] = [(.inbox, boxes.inbox), (.archive, boxes.archive), (.sent, boxes.sent)]
        var names: [String] = []
        for (box, name) in looked where (query.inBoxes.isEmpty || query.inBoxes.contains(box)) && !query.notInBoxes.contains(box) {
            if let name, !names.contains(name) { names.append(name) }
        }
        return names
    }

    /// The keys, ANDed as IMAP does: FROM, TO or CC, SUBJECT, TEXT for each word and phrase, NOT TEXT for each -word, UNSEEN or
    /// SEEN, FLAGGED, SINCE and BEFORE (dates as Sydney days; SINCE keeps its day, BEFORE leaves its day out). ALL when there
    /// is nothing else. has:attachment has no key: the threads built are checked for files afterwards.
    static func keys(_ query: MailQuery, now: Date) -> [SearchAtom] {
        var atoms: [SearchAtom] = []
        for name in query.from { atoms += [.word("FROM"), .value(name)] }
        for name in query.to { atoms += [.word("OR"), .word("TO"), .value(name), .word("CC"), .value(name)] }
        for words in query.subject { atoms += [.word("SUBJECT"), .value(words)] }
        for term in query.terms { atoms += [.word("TEXT"), .value(term)] }
        for term in query.excluded { atoms += [.word("NOT"), .word("TEXT"), .value(term)] }
        if let unread = query.unread { atoms.append(.word(unread ? "UNSEEN" : "SEEN")) }
        if query.starred { atoms.append(.word("FLAGGED")) }
        if let earliest = query.earliest(now: now) { atoms += [.word("SINCE"), .word(MailQuery.Day.of(earliest).imap)] }
        if let before = query.before { atoms += [.word("BEFORE"), .word(before.imap)] }
        return atoms.isEmpty ? [.word("ALL")] : atoms
    }

    /// The keys as the command sends them, after `prefix` (a range of the newest messages, or nothing). Strings go through
    /// `argument`, so CR and LF are refused and anything outside plain ASCII goes as a literal.
    static func pieces(_ atoms: [SearchAtom], prefix: String?, argument: (String) throws -> [CommandPiece]) throws -> [CommandPiece] {
        var pieces: [CommandPiece] = []
        var first = true
        if let prefix { pieces.append(.text(prefix)); first = false }
        for atom in atoms {
            let gap = first ? "" : " "
            first = false
            switch atom {
            case .word(let word): pieces.append(.text(gap + word))
            case .value(let value):
                if !gap.isEmpty { pieces.append(.text(gap)) }
                pieces += try argument(value)
            }
        }
        return pieces
    }

    /// The keys written out the way they read on the wire with every string quoted, for tests and the log.
    static func render(_ atoms: [SearchAtom]) -> String {
        atoms.map { atom in
            switch atom {
            case .word(let word): word
            case .value(let value): "\"" + value + "\""
            }
        }.joined(separator: " ")
    }
}
