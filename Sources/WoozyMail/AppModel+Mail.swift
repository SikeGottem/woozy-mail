// The mail-by-hand intents: star, mark unread, search all mail, the Sent list, who a reply goes to, files on replies and attachments, Forward and snooze, plus the snooze times and the file chips they share.
import AppKit
import Foundation
import WoozyMailCore

extension AppModel {
    /// What S, U, F and B act on: the open email, else the row the keys picked.
    var actionKey: String? { openKey ?? (cursorShown ? selectedKey : nil) }

    // MARK: Star and unread

    /// Stars or unstars the open email, else the keyed row. Shows at once; a refusal puts it back and says so; the toast offers
    /// Undo. Taking the star off a row in Starred moves the selection to the row after it, as the row leaves the list.
    func toggleStar(_ target: String? = nil) async {
        guard let key = target ?? actionKey, let row = row(key) else { return }
        let on = !row.thread.isStarred
        var next: String?
        if filter == .starred, !on {
            let keys = navigable.map(\.id)
            if let index = keys.firstIndex(of: key) { next = index + 1 < keys.count ? keys[index + 1] : (index > 0 ? keys[index - 1] : nil) }
        }
        guard await setStar(key, on) else { return }
        if let next, selectedKey == key || openKey == nil { selectedKey = next }
        // One star toast at a time: a new one takes the place of the last.
        if let old = starToast { dropToast(old) }
        starToast = showToast(on ? "Starred" : "Star removed", action: Verb.undo, duration: undoTime) { [weak self] in
            Task {
                guard let self else { return }
                await self.setStar(key, !on)
                if !on { self.selectedKey = key }
            }
        }
    }

    /// Sets the star at once and asks the mailbox. A refusal puts it back and says so; false then.
    @discardableResult
    private func setStar(_ key: String, _ on: Bool) async -> Bool {
        let before = starOverrides[key]
        starOverrides[key] = on
        do {
            try await service.setStarred(threadKey: key, on)
            update(key) { $0.thread.isStarred = on }
            return true
        } catch {
            starOverrides[key] = before
            showToast(error.localizedDescription, duration: .seconds(4))
            return false
        }
    }

    /// Mark as unread on a read email, else mark as read. On the open email it also goes back to the list, or the next open
    /// would mark it read again. Marking as unread offers Undo.
    func toggleUnread(_ target: String? = nil) async {
        guard let key = target ?? actionKey, let row = row(key), sendingKey == nil else { return }
        if row.thread.isUnread {
            unreadKeys.remove(key)
            readKeys.insert(key)
            await service.markRead(threadKey: key)
            update(key) { $0.thread.isUnread = false }
            offerUndoRead(key)
            return
        }
        if openKey == key {
            guard pane == .none else { return }
            back()
        }
        readKeys.remove(key)
        unreadKeys.insert(key)
        do {
            try await service.markUnread(threadKey: key)
            update(key) { $0.thread.isUnread = true }
            showToast("Marked as unread", action: Verb.undo, duration: undoTime) { [weak self] in
                Task {
                    guard let self else { return }
                    self.unreadKeys.remove(key)
                    self.readKeys.insert(key)
                    await self.service.markRead(threadKey: key)
                    self.update(key) { $0.thread.isUnread = false }
                }
            }
        } catch {
            unreadKeys.remove(key)
            showToast(error.localizedDescription, duration: .seconds(4))
        }
    }

    /// "Marked as read" with Undo, after Mark as read by hand (U or the menu). Opening an email marks it read with no toast.
    /// Undo marks it unread again; a refusal puts it back and says so.
    private func offerUndoRead(_ key: String) {
        showToast("Marked as read", action: Verb.undo, duration: undoTime) { [weak self] in
            Task {
                guard let self else { return }
                self.readKeys.remove(key)
                self.unreadKeys.insert(key)
                do {
                    try await self.service.markUnread(threadKey: key)
                    self.update(key) { $0.thread.isUnread = true }
                } catch {
                    self.unreadKeys.remove(key)
                    self.showToast(error.localizedDescription, duration: .seconds(4))
                }
            }
        }
    }

    /// Changes a row kept outside the snapshot (archived, found by search, Sent) the way the service just changed it.
    func update(_ key: String, _ change: (inout InboxRow) -> Void) {
        for index in archivedRows.indices where archivedRows[index].id == key { change(&archivedRows[index]) }
        for index in searchResults.indices where searchResults[index].id == key { change(&searchResults[index]) }
        for index in sentRows.indices where sentRows[index].id == key { change(&sentRows[index]) }
        if let index = leftCheck?.rows.firstIndex(where: { $0.id == key }), var row = leftCheck?.rows[index] {
            change(&row)
            leftCheck?.rows[index] = row
        }
        for index in starredRows.indices where starredRows[index].id == key { change(&starredRows[index]) }
        for index in importantRows.indices where importantRows[index].id == key { change(&importantRows[index]) }
        for index in archivedMailRows.indices where archivedMailRows[index].id == key { change(&archivedMailRows[index]) }
        for labelKey in Array(userLabelRows.keys) {
            guard var rows = userLabelRows[labelKey] else { continue }
            var changed = false
            for index in rows.indices where rows[index].id == key {
                change(&rows[index])
                changed = true
            }
            if changed { userLabelRows[labelKey] = rows }
        }
        if var current = openedRow, current.id == key {
            change(&current)
            openedRow = current
        }
    }

    // MARK: Search all mail

    /// How many results a search of all mail asks for.
    static let searchLimit = 30

    /// Return in the list's search field: searches all of Gmail for what it holds.
    func submitSearch() { searchAllMail() }

    /// What goes in front of the words, so a search inside a filter stays inside it.
    static func searchPrefix(_ filter: ListFilter) -> String {
        switch filter {
        case .all, .left, .snoozed, .scheduled: ""
        case .unread: "is:unread "
        case .important: "is:important "
        case .starred: "is:starred "
        case .sent: "in:sent "
        case .archived: archivedQuery + " "
        }
    }

    /// The heading over what a search of all mail found: "From all mail", "From all starred mail".
    var allMailHeading: String {
        if let list = searchedFilter.list { return "From all \(list.mailWords)" }
        return searchedFilter == .unread ? "From all unread mail" : "From all mail"
    }

    /// Once typing has paused for `searchPause` with three or more characters, searches all of Gmail. Another keystroke calls it off.
    func scheduleAutoSearch() {
        autoSearchTask?.cancel()
        autoSearchTask = nil
        guard searchesAsYouType else { return }
        let query = listQuery.trimmingCharacters(in: .whitespaces)
        guard query.count >= Self.autoSearchLength, !(searchedQuery == query && searchedFilter == filter && searchState != .idle) else { return }
        let pause = searchPause
        autoSearchTask = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled, let self, self.listQuery.trimmingCharacters(in: .whitespaces) == query else { return }
            self.searchAllMail()
        }
    }

    /// Looks through all of Gmail, not just the inbox, inside the filter on show. A new search calls off the one before it. The
    /// first hits show at once and the rest follow. Reads only.
    func searchAllMail() {
        let query = listQuery.trimmingCharacters(in: .whitespaces)
        // Scheduled emails are on this Mac only: the search narrows that list and asks Gmail nothing.
        guard !query.isEmpty, filter != .scheduled else { return }
        autoSearchTask?.cancel()
        autoSearchTask = nil
        searchTask?.cancel()
        searchedQuery = query
        searchedFilter = filter
        searchState = .looking
        searchResults = []
        let service = self.service
        let full = Self.searchPrefix(filter) + query
        let filter = self.filter
        searchTask = Task { [weak self] in
            do {
                var seen = Set<String>()
                for try await batch in service.searchProgressively(full, limit: Self.searchLimit) {
                    guard !Task.isCancelled, let self, self.searchedQuery == query, self.searchedFilter == filter else { return }
                    self.searchResults = Self.merging(batch, into: self.searchResults, seen: &seen)
                }
                guard !Task.isCancelled, let self, self.searchedQuery == query, self.searchedFilter == filter else { return }
                self.searchState = .done
            } catch {
                guard !Task.isCancelled, !(error is CancellationError), let self, self.searchedQuery == query, self.searchedFilter == filter else { return }
                self.searchState = .failed("Couldn't search all mail. \(error.localizedDescription)")
            }
        }
    }

    /// Esc, or the clear button: the field empties and any search of all mail stops.
    func clearSearch() {
        listQuery = ""
        autoSearchTask?.cancel()
        searchTask?.cancel()
        searchTask = nil
        searchResults = []
        searchedQuery = ""
        searchState = .idle
    }

    /// The state of a search of all mail for what the field holds now. Idle once the words or the filter change.
    var allMailState: SearchState {
        searchedQuery == listQuery.trimmingCharacters(in: .whitespaces) && searchedFilter == filter ? searchState : .idle
    }

    // MARK: Label lists: Important, Starred, Sent and Archived

    /// Gmail's own words for mail the user sent in the last two months.
    static let sentQuery = "in:sent newer_than:60d"
    /// Gmail's own words for its starred mail and for what it marks important. Each list is the newest of them.
    static let starredQuery = "is:starred"
    static let importantQuery = "is:important"
    /// Mail that has left the inbox and is not sent, a draft, spam or in the bin.
    static let archivedQuery = "-in:inbox -in:sent -in:drafts -in:spam -in:trash"
    /// How many threads those lists ask Gmail for.
    static let labelLimit = 50
    /// How long a label list is shown as it is before a click on its filter asks for it again.
    static let labelFreshFor: TimeInterval = 120

    func query(_ list: LabelList) -> String {
        switch list {
        case .important: Self.importantQuery
        case .starred: Self.starredQuery
        case .sent: Self.sentQuery
        case .archived: Self.archivedQuery
        }
    }

    func labelRows(_ list: LabelList) -> [InboxRow] {
        switch list {
        case .important: importantRows
        case .starred: starredRows
        case .sent: sentRows
        case .archived: archivedMailRows
        }
    }

    private func setLabelRows(_ list: LabelList, _ rows: [InboxRow]) {
        switch list {
        case .important: importantRows = rows
        case .starred: starredRows = rows
        case .sent: sentRows = rows
        case .archived: archivedMailRows = rows
        }
    }

    func labelState(_ list: LabelList) -> SearchState {
        switch list {
        case .important: importantState
        case .starred: starredState
        case .sent: sentState
        case .archived: archivedMailState
        }
    }

    private func setLabelState(_ list: LabelList, _ state: SearchState) {
        switch list {
        case .important: importantState = state
        case .starred: starredState = state
        case .sent: sentState = state
        case .archived: archivedMailState = state
        }
    }

    /// True while the list is being fetched again with rows already on show: they stay, and a dot sits beside the tab.
    func isRefreshing(_ list: LabelList) -> Bool { labelState(list) == .looking && !labelRows(list).isEmpty }
    /// True while the first batches are being added to an empty list: the list ends in a "Loading more" row.
    func isLoadingMore(_ list: LabelList) -> Bool { labelAppending.contains(list) && labelState(list) == .looking && !labelRows(list).isEmpty }

    /// The words of a failed refresh over rows that are on show: "Couldn't refresh Sent. Showing what was loaded at 2:02 pm."
    func labelBanner(_ list: LabelList) -> String? {
        guard case .failed = labelState(list), !labelRows(list).isEmpty else { return nil }
        guard let at = labelLoadedAt[list] else { return "Couldn't refresh \(list.name)." }
        return "Couldn't refresh \(list.name). Showing what was loaded at \(Words.clock(at))."
    }

    /// Fetches one label list from Gmail, in batches. An empty list fills as each batch lands; a list with rows keeps them at full
    /// strength until the new one is complete. One that arrived inside `labelFreshFor` is kept as it is unless `force` (Refresh,
    /// Try again) asks anyway. A failure keeps what is on show and says so.
    func loadLabel(_ list: LabelList, force: Bool = false) async {
        if labelState(list) == .looking {
            guard force else { return }
            labelTasks[list]?.cancel()
            labelTasks[list] = nil
        }
        if !force, labelState(list) == .done, let at = labelLoadedAt[list], now.timeIntervalSince(at) < Self.labelFreshFor { return }
        let generation = (labelGenerations[list] ?? 0) + 1
        labelGenerations[list] = generation
        let appending = labelRows(list).isEmpty
        setLabelState(list, .looking)
        if appending { labelAppending.insert(list) }
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.labelGenerations[list] == generation {
                    if Task.isCancelled && self.labelState(list) == .looking {
                        self.setLabelState(list, .failed("Couldn't refresh \(list.name). Timed out."))
                    }
                    self.labelAppending.remove(list)
                    self.labelTasks[list] = nil
                }
            }
            var found: [InboxRow] = []
            var seen = Set<String>()
            do {
                for try await batch in self.service.searchProgressively(self.query(list), limit: Self.labelLimit) {
                    guard !Task.isCancelled, self.labelGenerations[list] == generation else { return }
                    let fresh = batch.filter { seen.insert($0.id).inserted }
                    found += fresh
                    if appending { self.setLabelRows(list, self.labelRows(list) + fresh) }
                }
                guard !Task.isCancelled, self.labelGenerations[list] == generation else { return }
                if list == .sent {
                    // A just-sent email the search can't see yet stays at the top; match normalized subject (ignoring Re:/Fwd:)
                    // and drop stale placeholders older than 5 minutes.
                    let foundSubjects = Set(found.map { Self.normalizedSubject($0.thread.subject) })
                    let cutoff = self.now.addingTimeInterval(-300)
                    let local = self.sentRows.filter { row in
                        row.id.hasPrefix("sent-here/")
                            && row.thread.lastDate >= cutoff
                            && !foundSubjects.contains(Self.normalizedSubject(row.thread.subject))
                    }
                    self.setLabelRows(list, local + found)
                } else {
                    self.setLabelRows(list, found)
                }
                self.labelLoadedAt[list] = self.now
                self.setLabelState(list, .done)
            } catch {
                guard self.labelGenerations[list] == generation else { return }
                if Task.isCancelled || error is CancellationError {
                    self.setLabelState(list, .failed("Couldn't refresh \(list.name). Timed out."))
                    return
                }
                self.setLabelState(list, .failed("Couldn't load \(list.name). \(error.localizedDescription)"))
            }
        }
        labelTasks[list] = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Cancels in-flight label fetches and invalidates cached label timestamps when accounts change.
    func invalidateLabelCachesForAccountChange() {
        for list in LabelList.allCases {
            labelGenerations[list] = (labelGenerations[list] ?? 0) + 1
            labelTasks[list]?.cancel()
            labelTasks[list] = nil
            labelAppending.remove(list)
            if labelState(list) == .looking {
                setLabelState(list, .idle)
            }
        }
        labelLoadedAt.removeAll()
        importantPreloaded = false
    }

    private static func normalizedSubject(_ subject: String) -> String {
        var s = subject.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while true {
            if s.hasPrefix("re:") { s = String(s.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            else if s.hasPrefix("fwd:") { s = String(s.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
            else if s.hasPrefix("fw:") { s = String(s.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            else { break }
        }
        return s
    }

    /// The first sync is in: every label list is fetched quietly, the one on show first, one after another.
    func preloadLabels() async {
        var order = LabelList.allCases
        if let shown = filter.list { order = [shown] + order.filter { $0 != shown } }
        for list in order { await loadLabel(list) }
    }

    func loadSent(force: Bool = false) async { await loadLabel(.sent, force: force) }

    /// Everything starred in Gmail, however old, so the Starred list is not just what this Mac has seen.
    func loadStarred(force: Bool = false) async { await loadLabel(.starred, force: force) }

    /// What Gmail marks as important, in or out of the inbox.
    func loadImportant(force: Bool = false) async { await loadLabel(.important, force: force) }

    /// A new email just went: it tops the Sent list at once, drawn from what was sent, before Gmail is asked again.
    func noteSent(_ email: OutgoingEmail) {
        let fallback = MailAccount(email: email.accountID, kind: .gmail, label: "")
        let me = MailAddress(name: "You", email: email.accountID)
        let id = UUID().uuidString
        let message = MailMessage(id: id, threadID: id, from: me, to: email.to.map { MailAddress(email: $0) }, cc: email.cc.map { MailAddress(email: $0) },
                                  subject: email.subject, date: now, bodyText: email.body, snippet: String(email.body.prefix(140)), isFromMe: true)
        let thread = MailThread(id: id, accountID: "sent-here", subject: email.subject, messages: [message])
        if let known = accounts.first(where: { $0.id == email.accountID }) {
            sentRows.insert(InboxRow(thread: thread, account: known), at: 0)
            labelLoadedAt[.sent] = nil
            if filter == .sent { Task { await loadSent() } }
            return
        }
        Task { [weak self] in
            guard let self else { return }
            let real = await self.service.accounts().first { $0.id == email.accountID } ?? fallback
            self.sentRows.insert(InboxRow(thread: thread, account: real), at: 0)
            self.labelLoadedAt[.sent] = nil
            if self.filter == .sent { await self.loadSent() }
        }
    }

    /// A reply just went: it tops the Sent list at once, as a new email does, under the thread's own subject so Gmail's copy
    /// replaces it when the list is next fetched.
    func noteSentReply(_ reply: OutgoingReply, to row: InboxRow) {
        let to = ReplyRecipients.compute(thread: row.thread, me: [row.account.email], replyAll: reply.replyAll).to.map(\.email)
        noteSent(OutgoingEmail(accountID: row.account.id, to: to, subject: row.thread.subject, body: reply.body))
    }

    // MARK: Reply recipients and files

    /// Who the reply goes to as one quiet line, the name the Send button gives when it is one person, and whether anyone besides
    /// the sender would get it (only then is there a choice to make).
    /// Before the pane is open (the waiting reply's Send), it is whom the reply would go to: a reply left there keeps its own,
    /// else Settings' "Reply goes to".
    func replyWords(_ row: InboxRow) -> (line: String, sendTo: String, others: Bool, sender: String) {
        let me = [row.account.email]
        let all = ReplyRecipients.compute(thread: row.thread, me: me, replyAll: true)
        let replyAll = pane == .draft && openKey == row.id ? draft.replyAll : keptDraft(row.id)?.replyAll ?? (preferences.replyDefault == .replyAll)
        let chosen = ReplyRecipients.compute(thread: row.thread, me: me, replyAll: replyAll)
        func names(_ list: [MailAddress]) -> String { list.map { firstName($0) }.joined(separator: ", ") }
        var line = "To \(names(chosen.to))"
        if !chosen.cc.isEmpty { line += "  Cc \(names(chosen.cc))" }
        let count = chosen.to.count + chosen.cc.count
        let sender = all.to.first.map(firstName) ?? row.senderName
        let sendTo = count == 1 ? chosen.to.first.map(firstName) ?? sender : (chosen.to.first.map(firstName).map { "\($0) and \(count - 1) more" } ?? sender)
        return (line, sendTo, all.to.count + all.cc.count > 1, sender)
    }

    /// The names the reply pane's sentence uses: everyone a reply all reaches ("Maren and Priya"), the sender alone, whether
    /// there is anyone besides the sender, and the To and Cc line for the current choice, shown as a tooltip.
    func replyNames(_ row: InboxRow) -> (everyone: String, sender: String, others: Bool, line: String) {
        let all = ReplyRecipients.compute(thread: row.thread, me: [row.account.email], replyAll: true)
        let names = (all.to + all.cc).map(firstName)
        let sender = all.to.first.map(firstName) ?? row.senderName
        return (Self.peopleWords(names.isEmpty ? [sender] : names), sender, names.count > 1, replyWords(row).line)
    }

    /// "Maren", "Maren and Priya", "Maren, Priya and Kofi", "Maren and 3 others".
    static func peopleWords(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        case 3: return "\(names[0]), \(names[1]) and \(names[2])"
        default: return "\(names[0]) and \(names.count - 1) others"
        }
    }

    /// Files dropped on, or picked for, the reply pane.
    func addReplyFiles(_ urls: [URL]) {
        guard pane == .draft else { return }
        for url in urls where !draft.files.contains(where: { $0.localURL == url }) {
            if let file = ComposeFile(local: url) { draft.files.append(file) }
        }
        if !draft.files.isEmpty { draft.missingAttachment = false }
    }

    func removeReplyFile(_ id: String) { draft.files.removeAll { $0.id == id } }

    // MARK: Attachments

    /// By message and name: Gmail's attachment ids can change from one fetch to the next.
    static func fileKey(_ attachment: MailAttachment) -> String { "\(attachment.messageID)#\(attachment.name)" }

    func fileURL(_ attachment: MailAttachment) -> URL? { fetchedFiles[Self.fileKey(attachment)] }

    /// Fetches the file on the first click and opens it in Quick Look. With `then`, the file is handed on instead (open with
    /// the default app, save). Nothing is fetched until the user clicks.
    func openAttachment(_ attachment: MailAttachment, in key: String, then: ((URL) -> Void)? = nil) async {
        let fileKey = Self.fileKey(attachment)
        if let ready = fetchedFiles[fileKey], FileManager.default.fileExists(atPath: ready.path) {
            if let then { then(ready) } else { previewURL = ready }
            return
        }
        guard !fetchingFiles.contains(fileKey) else { return }
        fetchingFiles.insert(fileKey)
        defer { fetchingFiles.remove(fileKey) }
        do {
            let url = try await service.attachment(threadKey: key, messageID: attachment.messageID, attachmentID: attachment.id, name: attachment.name)
            fetchedFiles[fileKey] = url
            fetchedFilesOrder.removeAll { $0 == fileKey }
            fetchedFilesOrder.append(fileKey)
            if fetchedFilesOrder.count > 200 {
                let oldest = fetchedFilesOrder.removeFirst()
                fetchedFiles[oldest] = nil
            }
            if let then { then(url) } else { previewURL = url }
        } catch {
            showToast(error.localizedDescription, duration: .seconds(4))
        }
    }

    /// Copies a fetched file into Downloads off the main actor, without overwriting one already there.
    func saveToDownloads(_ url: URL) {
        Task { [weak self] in
            let outcome: Result<String, Error> = await Task.detached {
                let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
                let target = Self.freeName(for: url.lastPathComponent, in: downloads)
                do {
                    try FileManager.default.copyItem(at: url, to: target)
                    return .success(target.lastPathComponent)
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self else { return }
            switch outcome {
            case .success(let name): self.showToast("Saved to Downloads: \(name)")
            case .failure(let error): self.showToast("Couldn't save it: \(error.localizedDescription)", duration: .seconds(4))
            }
        }
    }

    /// "proof.pdf", else "proof 2.pdf", "proof 3.pdf" and so on.
    nonisolated static func freeName(for name: String, in folder: URL) -> URL {
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(number)" : "\(stem) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    // MARK: Forward

    /// Forward (F): the compose pane opens with the subject, the forwarded text and the files, To empty and focused. It sends
    /// only from its Send.
    func forward(_ target: String? = nil) {
        guard let key = target ?? actionKey, let row = row(key), let message = row.thread.lastMessage, sendingKey == nil else { return }
        guard compose.isEmpty else {
            showToast("Send or discard the email you're writing first.")
            startCompose()
            return
        }
        show(.mail)
        commandOpen = false
        snoozeMenuKey = nil
        compose.startForward(threadKey: key, thread: row.thread, message: message)
    }

    // MARK: Snooze

    /// The row's snooze as the latest snapshot has it: asleep in the Snoozed list, or woken and back in the inbox.
    func snoozeState(_ key: String) -> Snooze? {
        guard inboxOverride[key] == nil else { return nil }
        _ = snapshot
        return snoozedByID[key]?.snooze ?? snapshotRowsByID[key]?.snooze
    }

    /// Opens the snooze menu on the open email or a row; `picking` opens it at its date and time picker.
    func openSnoozeMenu(_ key: String, picking: Bool = false) {
        guard row(key) != nil else { return }
        snoozeSelection = 0
        snoozePicking = picking
        closeFollowUpMenu()
        closeLabelPicker()
        snoozeMenuKey = key
    }

    /// Up and Down move through the menu, Return picks, Esc closes. Nil lets the key go on to the rest of the app.
    func handleSnoozeMenu(_ key: Key) -> Bool? {
        let options = snoozeOptions
        switch key {
        case .up, .k: snoozeSelection = max(0, snoozeSelection - 1)
        case .down, .j: snoozeSelection = min(options.count - 1, snoozeSelection + 1)
        case .returnKey:
            // While the picker shows, Return belongs to its fields.
            guard !snoozePicking else { return nil }
            guard options.indices.contains(snoozeSelection) else { return true }
            let until = options[snoozeSelection].date
            Task { await snooze(until: until) }
        case .escape, .b: snoozeMenuKey = nil
        default: return nil
        }
        return true
    }

    /// Hides the email here until `until`, then selects the next row as Archive does. Undo brings it straight back. Nothing is
    /// sent to Gmail.
    func snooze(until: Date, _ target: String? = nil) async {
        guard let key = target ?? snoozeMenuKey ?? actionKey, row(key) != nil, !isArchived(key), sendingKey == nil else { return }
        snoozeMenuKey = nil
        let wasOpen = openKey == key
        if wasOpen && pane != .none { return }
        let keys = navigable.map(\.id)
        var next: String?
        if let index = keys.firstIndex(of: key) {
            next = index + 1 < keys.count ? keys[index + 1] : (index > 0 ? keys[index - 1] : nil)
        }
        hiddenKeys.insert(key)
        snoozingKeys.insert(key)
        if wasOpen {
            screen = .inbox
            if let next, opensNextAfterArchive { open(next) } else { selectedKey = next }
        } else if selectedKey == key {
            selectedKey = next
        }
        do {
            try await service.snooze(threadKey: key, until: until)
            lastSnoozeKey = key
            showToast("Snoozed until \(SnoozeTimes.words(until, now: now))", action: Verb.undo, duration: undoTime) { [weak self] in
                Task { await self?.undoSnooze(key, reopen: wasOpen) }
            }
        } catch {
            hiddenKeys.remove(key)
            snoozingKeys.remove(key)
            showToast("Not snoozed: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    /// The snooze menu's times now, at the hours Settings' Snooze section names. The menu, its keys and the command bar all
    /// read these, so their words and times agree.
    var snoozeOptions: [(label: String, date: Date)] {
        SnoozeTimes.options(now: now, morning: preferences.snoozeMorningHour, weekend: preferences.snoozeWeekendHour,
                            laterHours: preferences.snoozeLaterHours)
    }

    /// The custom picker's starting time: tomorrow morning at Settings' morning hour, else a day on.
    var snoozePickerStart: Date {
        snoozeOptions.first { $0.label == "Tomorrow morning" }?.date ?? now.addingTimeInterval(86_400)
    }

    /// Undo straight after a snooze: the email is back where it was, selected, and open again if it was.
    func undoSnooze(_ key: String, reopen: Bool) async {
        await service.unsnooze(threadKey: key)
        hiddenKeys.remove(key)
        snoozingKeys.remove(key)
        lastSnoozeKey = nil
        selectedKey = key
        if reopen { open(key) }
        showToast("Back in your inbox")
    }

    /// Wake now, from the Snoozed list: the row is in the inbox at once, before the service answers.
    func wakeNow(_ key: String) async {
        if var woken = row(key) {
            woken.snooze = nil
            inboxOverride[key] = woken
        }
        await service.unsnooze(threadKey: key)
        showToast("Back in your inbox")
    }
}

/// When a snooze can end, in Sydney time, and how to say it.
enum SnoozeTimes {
    /// Later today (`laterHours` on, to the nearest hour, between 5 am and 6 pm, while that is still today), tomorrow morning at `morning` (this morning
    /// before 5 am), this weekend on Saturday at `weekend` (not on a weekend) and next week on Monday at `morning`. The defaults
    /// are Settings' own: 3 hours, 8 and 9.
    static func options(now: Date, morning: Int = 8, weekend: Int = 9, laterHours: Int = 3) -> [(label: String, date: Date)] {
        let calendar = LocalTime.calendar
        let hour = calendar.component(.hour, from: now)
        let today = calendar.startOfDay(for: now)
        func at(_ hour: Int, daysOn: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: daysOn, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
        }
        var options: [(label: String, date: Date)] = []
        if (5..<18).contains(hour) {
            let later = now.addingTimeInterval(TimeInterval(laterHours) * 3600)
            let start = calendar.dateInterval(of: .hour, for: later)?.start ?? later
            let rounded = later.timeIntervalSince(start) >= 1800 ? start.addingTimeInterval(3600) : start
            // Several hours on from early evening can pass midnight: then it isn't today, and isn't offered.
            if calendar.isDate(rounded, inSameDayAs: now) { options.append(("Later today", rounded)) }
        }
        options.append(hour < 5 ? ("This morning", at(morning, daysOn: 0)) : ("Tomorrow morning", at(morning, daysOn: 1)))
        let weekday = calendar.component(.weekday, from: now)  // 1 is Sunday, 7 is Saturday.
        if weekday != 1 && weekday != 7 {
            options.append(("This weekend", at(weekend, daysOn: 7 - weekday)))
        }
        let toMonday = (9 - weekday) % 7
        options.append(("Next week", at(morning, daysOn: toMonday == 0 ? 7 : toMonday)))
        return options
    }

    /// "5 pm today", "tomorrow 8 am", "Saturday 9 am", else "Mon 7 Dec, 8 am".
    static func words(_ date: Date, now: Date) -> String {
        let days = Words.dayOffset(date, from: now)
        switch days {
        case 0: return "\(Words.clock(date)) today"
        case 1: return "tomorrow \(Words.clock(date))"
        case 2...6: return "\(Words.weekday(date, long: true)) \(Words.clock(date))"
        default: return "\(Words.weekday(date)) \(Words.dayMonth(date, now: now)), \(Words.clock(date))"
        }
    }
}

/// A file going out with a new email or a reply: one picked or dropped from this Mac, or one carried over from the email being
/// forwarded, which is fetched only when Send is clicked.
struct ComposeFile: Identifiable, Hashable, Codable {
    enum Source: Hashable, Codable {
        case local(URL)
        case forwarded(threadKey: String, MailAttachment)
    }

    var id: String
    var name: String
    var size: Int
    var source: Source

    /// Gmail refuses a message over 25 MB, so a total over 20 MB is a warning and over 25 MB stops Send.
    static let warnBytes = 20_000_000
    static let refuseBytes = 25_000_000
    static let limitWords = "Gmail may refuse more than 25 MB"

    init(id: String, name: String, size: Int, source: Source) {
        self.id = id; self.name = name; self.size = size; self.source = source
    }

    /// A file on this Mac, or nil when it can't be read (a folder, or gone).
    init?(local url: URL) {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue else { return nil }
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        self.init(id: url.path, name: url.lastPathComponent, size: size, source: .local(url))
    }

    init(forwarding attachment: MailAttachment, from threadKey: String) {
        self.init(id: "\(attachment.messageID)#\(attachment.id)", name: attachment.name, size: attachment.size,
                  source: .forwarded(threadKey: threadKey, attachment))
    }

    var localURL: URL? {
        if case .local(let url) = source { return url }
        return nil
    }

    static func total(_ files: [ComposeFile]) -> Int { files.reduce(0) { $0 + $1.size } }
}
