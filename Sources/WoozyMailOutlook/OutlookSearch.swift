// Searches an Outlook mailbox with Microsoft Graph's $search (KQL), then fetches each conversation it hits whole and hands them over in batches, newest first.
import Foundation
import WoozyMailCore

extension OutlookGraphProvider {
    /// How many pages of hits are read, and how many conversations go in each batch handed over.
    static let searchPages = 2
    static let searchBatch = 12

    public func search(_ query: String, limit: Int) async throws -> [MailThread] {
        var all: [MailThread] = []
        for try await batch in searchProgressively(query, limit: limit) { all += batch }
        return all
    }

    public func searchReading(_ query: String, limit: Int) async throws -> SearchReading {
        let gaps = SearchGaps()
        var all: [MailThread] = []
        for try await batch in searchProgressively(query, limit: limit, gaps: gaps) { all += batch }
        return SearchReading(threads: all, missed: gaps.missed, cutShort: gaps.cutShort)
    }

    /// Graph's `$search` on messages takes no `$orderby` and no `$filter`, and hands hits back newest sent first, so: one
    /// `$search` with `$top`, at most `searchPages` pages; is:unread and dates are checked here on each hit; the hits'
    /// conversations are then fetched whole (so the user's own replies are in them) three at a time, and each batch is
    /// sorted by its newest message. Single `label:` queries use `$filter=categories/any(...)`; compound `label:` + `$search`
    /// queries and unsupported terms return nothing so local filtering handles them cleanly. A conversation that can't be
    /// fetched is left out, as in the inbox.
    public func searchProgressively(_ query: String, limit: Int) -> AsyncThrowingStream<[MailThread], Error> {
        searchProgressively(query, limit: limit, gaps: nil)
    }

    private func searchProgressively(_ query: String, limit: Int, gaps: SearchGaps?) -> AsyncThrowingStream<[MailThread], Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let parsed = MailQuery(query)
                    guard limit > 0, let url = Self.searchURL(parsed, top: min(100, max(25, limit * 2))) else { continuation.finish(); return }
                    let now = Date()
                    var hits: [GraphMessage] = []
                    var seenConversations: Set<String> = []
                    var next: URL? = url
                    var pages = 0
                    while let page = next, pages < Self.searchPages, seenConversations.count < limit {
                        try Task.checkCancellation()
                        let answer = try await getPage(page)
                        let kept = answer.value.filter { Self.keeps($0, parsed, now: now) }
                        hits += kept
                        for m in kept { seenConversations.insert(m.conversation) }
                        next = answer.nextLink.flatMap(Self.validatedGraphURL)
                        pages += 1
                    }
                    if next != nil { gaps?.cut() }
                    let conversations = Array(GraphParsing.group(hits).prefix(limit))
                    let mine = await myAddresses()
                    var sent = 0
                    var firstError: Error?
                    var start = 0
                    while start < conversations.count, !Task.isCancelled {
                        let chunk = Array(conversations[start..<min(start + Self.searchBatch, conversations.count)])
                        start += chunk.count
                        let (threads, error) = await wholeConversations(chunk, myAddresses: mine)
                        firstError = firstError ?? error
                        if error != nil { gaps?.miss(chunk.count - threads.count) }
                        if !threads.isEmpty { continuation.yield(threads); sent += threads.count }
                    }
                    if sent == 0, let firstError { throw firstError }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Who each draft is to, its subject and when it was last saved; its text is not asked for.
    public func unsentDrafts(limit: Int) async throws -> [UnsentDraft]? {
        guard limit > 0 else { return [] }
        let page = try await getPage(URLBuilder.url(Self.graphBase + "/me/mailFolders/drafts/messages", [
            ("$select", "id,subject,toRecipients,lastModifiedDateTime,receivedDateTime,sentDateTime,webLink,isDraft"),
            ("$orderby", "lastModifiedDateTime desc"),
            ("$top", String(min(100, limit))),
        ]))
        return page.value.filter { $0.isDraft != false }.map { draft in
            UnsentDraft(id: "\(account.id)/\(draft.id)", accountID: account.id,
                        to: (draft.toRecipients ?? []).compactMap { GraphParsing.address($0)?.displayName },
                        subject: HeaderText.oneLine(draft.subject ?? ""), savedAt: GraphParsing.date(draft.lastModifiedDateTime) ?? draft.date,
                        webURL: draft.webLink.flatMap(URL.init(string:)))
        }
    }

    /// Each conversation fetched whole, `parallelConversations` at a time, newest first. The first failure comes back with them.
    private func wholeConversations(_ conversations: [(id: String, messages: [GraphMessage])], myAddresses: Set<String>) async -> ([MailThread], Error?) {
        struct SearchConversationOutcome: Sendable {
            let index: Int
            let messages: [GraphMessage]?
            let error: (any Error)?
        }
        var full: [Int: [GraphMessage]] = [:]
        var firstError: Error?
        await withTaskGroup(of: SearchConversationOutcome.self) { group in
            var nextIndex = 0
            func addNext() {
                guard !Task.isCancelled, nextIndex < conversations.count else { return }
                let index = nextIndex, id = conversations[index].id
                nextIndex += 1
                group.addTask { [index, id] in
                    do {
                        try Task.checkCancellation()
                        return SearchConversationOutcome(index: index, messages: try await self.conversationMessages(id), error: nil)
                    } catch {
                        return SearchConversationOutcome(index: index, messages: nil, error: error)
                    }
                }
            }
            for _ in 0..<Self.parallelConversations { addNext() }
            while let outcome = await group.next() {
                if let messages = outcome.messages {
                    full[outcome.index] = messages
                } else if let error = outcome.error {
                    firstError = firstError ?? error
                }
                if Task.isCancelled {
                    group.cancelAll()
                } else {
                    addNext()
                }
            }
        }
        let threads = conversations.indices.compactMap { index -> MailThread? in
            guard let messages = full[index] else { return nil }
            return GraphParsing.thread(conversationID: conversations[index].id, messages: messages.isEmpty ? conversations[index].messages : messages,
                                       account: account, myAddresses: myAddresses)
        }
        return (threads.sorted { $0.lastDate != $1.lastDate ? $0.lastDate > $1.lastDate : $0.id < $1.id }, firstError)
    }

    // MARK: Building the request

    /// The `$search` or folder/flag/category listing request for a parsed search, or nil when Graph can't be asked it as written.
    static func searchURL(_ query: MailQuery, top: Int) -> URL? {
        guard query.unsupported.isEmpty, !query.important, let path = folderPath(query) else { return nil }
        if let kql = kql(query) {
            // Graph disallows combining `$search` with `$filter` (categories); fall back cleanly to local filtering.
            guard query.labels.isEmpty, query.excludedLabels.isEmpty else { return nil }
            return URLBuilder.url(graphBase + path, [
                ("$search", "\"" + kql + "\""),
                ("$select", GraphParsing.messageFields),
                ("$top", String(top)),
            ])
        }
        // Multiple `label:` terms fall back cleanly to local filtering.
        guard query.labels.count <= 1 else { return nil }
        // Single `label:` queries via `$filter=categories/any(...)`, folder views (Sent, Archived),
        // Starred (`is:starred`), or unread/date filters with no search words.
        let hasLabelFilter = query.labels.count == 1
        let hasFolderOrFilter = hasLabelFilter || path != "/me/messages" || query.starred || query.unread != nil
            || query.earliest(now: Date()) != nil || query.latest != nil
        guard hasFolderOrFilter, query.excluded.isEmpty else { return nil }
        var params: [(String, String)] = [
            ("$select", GraphParsing.messageFields),
            ("$top", String(top)),
        ]
        if let label = query.labels.first {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let escaped = trimmed.replacingOccurrences(of: "'", with: "''")
            // No `$orderby`: Graph v1.0 rejects `$orderby=receivedDateTime desc` combined with `$filter=categories/any(...)`
            // as HTTP 400 InefficientFilter; results are sorted client-side by `lastDate`.
            params.append(("$filter", "categories/any(c:c eq '\(escaped)')"))
        } else if query.starred {
            params.append(("$filter", "flag/flagStatus eq 'flagged'"))
        } else {
            params.append(("$orderby", "receivedDateTime desc"))
        }
        return URLBuilder.url(graphBase + path, params)
    }

    /// The KQL inside `$search`'s quotes, from the properties Graph documents for messages: plain words (from, subject and
    /// body), from:, recipients: (To, Cc and Bcc, as to: is read everywhere else here), subject: and hasAttachments:true.
    /// -words go as KQL's `-`. Nil when there is no word to look for: Graph needs one.
    static func kql(_ query: MailQuery) -> String? {
        var parts: [String] = []
        parts += query.terms.map(kqlValue)
        parts += query.from.map { "from:" + kqlValue($0) }
        parts += query.to.map { "recipients:" + kqlValue($0) }
        parts += query.subject.map { "subject:" + kqlValue($0) }
        if query.hasAttachment { parts.append("hasAttachments:true") }
        guard !parts.isEmpty else { return nil }
        parts += query.excluded.map { "-" + kqlValue($0) }
        return parts.joined(separator: " ")
    }

    /// A plain word as it is; anything with a space or a sign KQL reads as syntax goes in escaped quotes, the way Graph's
    /// `$search` rules say (a quote or backslash inside is escaped with a backslash). Quotes and backslashes typed in the
    /// words themselves are dropped first.
    static func kqlValue(_ text: String) -> String {
        let clean = String(text.filter { $0 != "\"" && $0 != "\\" })
        let plain = clean.range(of: #"^[\p{L}\p{N}@._'-]+$"#, options: .regularExpression) != nil && !clean.hasPrefix("-")
        if plain && !["AND", "OR", "NOT", "NEAR"].contains(clean) { return clean }
        return "\\\"" + clean + "\\\""
    }

    /// Where the search looks: every folder, or the one in: names. -in:inbox with -in:sent is the Archive folder (the app's
    /// Archived list). Nil for what Graph can't narrow to: two in: places, or leaving out just the inbox or just Sent.
    static func folderPath(_ query: MailQuery) -> String? {
        let folders: [MailQuery.Box: String] = [.inbox: "inbox", .sent: "sentitems", .archive: "archive", .drafts: "drafts",
                                                .spam: "junkemail", .trash: "deleteditems"]
        if query.inBoxes.count > 1 { return nil }
        if let box = query.inBoxes.first {
            guard !query.notInBoxes.contains(box), let folder = folders[box] else { return nil }
            return "/me/mailFolders/\(folder)/messages"
        }
        let leftOut = query.notInBoxes.intersection([.inbox, .sent])
        if leftOut.count == 2 { return "/me/mailFolders/archive/messages" }
        if !leftOut.isEmpty { return nil }
        return "/me/messages"
    }

    /// What `$search` can't say, checked on each hit: is:unread or is:read, is:starred, labels, and the days asked for.
    static func keeps(_ message: GraphMessage, _ query: MailQuery, now: Date) -> Bool {
        if message.isDraft == true { return false }
        if query.starred, message.flag?.flagStatus?.lowercased() != "flagged" { return false }
        if let unread = query.unread, (message.isRead == false) != unread { return false }
        if let earliest = query.earliest(now: now), message.date < earliest { return false }
        if let latest = query.latest, message.date >= latest { return false }
        if !query.excludedLabels.isEmpty {
            let categories = MailLabelSafety.normalizeUserLabelIDs(message.categories ?? [])
            for excluded in query.excludedLabels {
                if categories.contains(where: { $0.compare(excluded, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                    return false
                }
            }
        }
        if !query.labels.isEmpty, let rawCategories = message.categories {
            let categories = MailLabelSafety.normalizeUserLabelIDs(rawCategories)
            for required in query.labels {
                if !categories.contains(where: { $0.compare(required, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                    return false
                }
            }
        }
        return true
    }
}
