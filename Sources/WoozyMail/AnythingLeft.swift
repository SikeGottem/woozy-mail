// "Anything left?" in the app: one list of who is waiting on him, who hasn't answered him and what he never sent, across every inbox. It looks when he opens or refreshes it, says what it checked and what it couldn't, and does nothing by itself.
import SwiftUI
import WoozyMailCore

/// One thing started and never sent: here, or in the mailbox itself.
enum LeftDraft: Identifiable, Equatable {
    /// The new email he was writing here.
    case newEmail(to: String, subject: String)
    /// A reply typed here and left.
    case reply(InboxRow)
    /// One saved in Gmail or Outlook.
    case mailbox(UnsentDraft, MailAccount?)

    var id: String {
        switch self {
        case .newEmail: "new-email"
        case .reply(let row): "reply-\(row.id)"
        case .mailbox(let draft, _): draft.id
        }
    }
    var name: String {
        switch self {
        case .newEmail(let to, _): to.isEmpty ? "New email" : "To \(to)"
        case .reply(let row): "To \(row.senderName)"
        case .mailbox(let draft, _): draft.to.isEmpty ? "To no one yet" : "To \(draft.to.joined(separator: ", "))"
        }
    }
    var subject: String {
        let words = switch self {
        case .newEmail(_, let subject): subject
        case .reply(let row): row.thread.subject
        case .mailbox(let draft, _): draft.subject
        }
        return words.isEmpty ? "No subject" : words
    }
}

extension AppModel {
    /// The list is on show, not a label picked over it.
    var showsLeft: Bool { filter == .left && selectedLabelKey == nil }

    // MARK: Looking

    /// Asks every mailbox. A look inside `labelFreshFor` is kept unless `force` (Refresh, Try again) or it missed something.
    /// Reads only.
    func lookForLeft(force: Bool = false) async {
        if leftLooking, !force { return }
        if !force, let check = leftCheck, check.problems.isEmpty, !check.checked.isEmpty, now.timeIntervalSince(check.at) < Self.labelFreshFor { return }
        leftGeneration += 1
        let generation = leftGeneration
        let started = now
        leftLooking = true
        var check = await service.looseEnds()
        guard leftGeneration == generation else { return }
        leftLooking = false
        // Nothing could be reached: what was found last time stays, under the line saying so.
        if check.checked.isEmpty, let kept = leftCheck, !kept.checked.isEmpty {
            check.rows = kept.rows; check.inInbox = kept.inInbox; check.drafts = kept.drafts; check.letGo = kept.letGo
        }
        leftCheck = check
        leftDone = leftDone.filter { $0.value >= started }
    }

    // MARK: What is left

    /// Everything still open. The inbox on this Mac counts at once; what the look found joins it.
    var leftEnds: LooseEnds {
        noteOutgoing()
        if let cachedLeft, cachedLeft.version == groupsVersion { return cachedLeft.value }
        let inbox = snapshotRowIDs
        let found = (leftCheck?.rows ?? []).filter { !inbox.contains($0.id) && leftDone[$0.id] == nil }
        let rows = (snapshot.rows + found).map(withLink)
        var leaving = hiddenKeys.union(snapshot.snoozed.map(\.id)).union(heldSends.map(\.key))
        for row in rows where scheduledReply(row.id) != nil { leaving.insert(row.id) }
        let ends = LookingForLooseEnds.find(rows: rows, inInbox: inbox.union(leftCheck?.inInbox ?? []), drafts: leftCheck?.drafts ?? [],
                                            letGo: leftCheck?.letGo ?? [:], followUps: snapshot.followUps, leaving: leaving, now: now)
        cachedLeft = (groupsVersion, ends)
        return ends
    }

    /// Unsent writing: here first, then the mailboxes'. A reply left on an email already in the list is marked on its row instead.
    var leftDrafts: [LeftDraft] {
        _ = groups
        let ends = leftEnds
        let listed = Set((ends.owed + ends.silent).map(\.id))
        let words = listQuery.lowercased().split(separator: " ").map(String.init)
        let account = shownAccountFilter
        var out: [LeftDraft] = []
        if !compose.isEmpty, account == nil || compose.accountID == account {
            out.append(.newEmail(to: compose.to.trimmingCharacters(in: .whitespaces), subject: compose.subject.trimmingCharacters(in: .whitespaces)))
        }
        for key in keptDraftKeys where !listed.contains(key) && scheduledReply(key) == nil {
            if let row = row(key), account == nil || row.account.id == account { out.append(.reply(row)) }
        }
        out += ends.drafts.filter { account == nil || $0.accountID == account }
            .map { draft in .mailbox(draft, accounts.first { $0.id == draft.accountID }) }
        guard !words.isEmpty else { return out }
        return out.filter { draft in
            let text = "\(draft.name) \(draft.subject)".lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// The last look, narrowed to the account on show, so its words are about what the list holds.
    private var shownLeftCheck: LooseEndsCheck? {
        guard var check = leftCheck, let account = shownAccountFilter else { return leftCheck }
        check.checked = check.checked.filter { $0.id == account }
        check.problems = check.problems.filter { $0.key == account }
        check.cutShort = check.cutShort.filter { $0 == account }
        check.draftsUnread = check.draftsUnread.filter { $0 == account }
        return check
    }

    struct LeftHead: Equatable {
        var title: String
        var detail: String?
        /// The first look is still out. A later one shows its dot beside the tab instead.
        var busy = false
        var tryAgain = false
    }

    /// The lines over the list: how much is left, what was checked, and what wasn't. It never says "Nothing left." before every
    /// mailbox has answered.
    var leftHead: LeftHead {
        let shown = accounts.filter { shownAccountFilter == nil || $0.id == shownAccountFilter }
        guard let check = shownLeftCheck else {
            return LeftHead(title: shown.isEmpty ? "Checking your mail" : "Checking \(LookingForLooseEnds.list(shown.map(\.label)))", busy: true)
        }
        guard !check.checked.isEmpty else {
            return LeftHead(title: "Couldn't check your mail.", detail: check.problems.values.sorted().first, tryAgain: !leftLooking)
        }
        let groups = groups
        let title = LookingForLooseEnds.summary(owed: groups.owed.count, silent: groups.silent.count, drafts: leftDrafts.count,
                                                whole: check.problems.isEmpty && check.cutShort.isEmpty && check.draftsUnread.isEmpty)
        let lines = [LookingForLooseEnds.covered(check)] + LookingForLooseEnds.gaps(check, accounts: accounts)
        return LeftHead(title: title, detail: lines.joined(separator: " "), tryAgain: !check.problems.isEmpty && !leftLooking)
    }

    /// He wrote last on it and it is listed under Haven't replied.
    func isLeftSilent(_ key: String) -> Bool { filter == .left && leftEnds.silent.contains { $0.id == key } }

    // MARK: Letting go

    /// Keeps, or takes back, "nothing more is needed" on a thread or a draft, and shows it at once.
    func keepLetGo(_ key: String, _ version: String?) async throws {
        try await service.setLetGo(threadKey: key, messageID: version)
        leftCheck?.letGo[key] = version
    }

    /// No reply needed. An email under Needs you is marked handled, so the inbox agrees; any other is only let go of here. Either
    /// way it comes back when someone writes on it again. Nothing is archived or sent.
    func noReplyNeeded(_ key: String) async {
        if canToggleHandled(key), row(key)?.isHandled == false { return markHandled(key) }
        guard let row = row(key), let newest = row.thread.lastMessage?.id else { return }
        await letGo(key, newest, saying: "No reply needed to \(row.senderName)")
    }

    /// Not needed, on a draft kept in the mailbox: it leaves this list and stays where it is.
    func draftNotNeeded(_ draft: UnsentDraft) async { await letGo(draft.id, draft.version, saying: "Off this list. The draft is still in your mailbox") }

    private func letGo(_ key: String, _ version: String, saying words: String) async {
        do { try await keepLetGo(key, version) } catch {
            showToast("Not kept: \(error.localizedDescription)", duration: .seconds(4))
            return
        }
        showToast(words, action: Verb.undo, duration: undoTime) { [weak self] in Task { try? await self?.keepLetGo(key, nil) } }
    }

    /// Goes on with one: here in the app, or in the mailbox's own page.
    func openLeftDraft(_ draft: LeftDraft) {
        switch draft {
        case .newEmail: startCompose()
        case .reply(let row): resumeReply(row.id)
        case .mailbox(let draft, _): if let url = draft.webURL { openURL(url) }
        }
    }
}

/// How much is left, what was checked and what wasn't, over the list.
struct LeftHeadView: View {
    @Bindable var model: AppModel

    var body: some View {
        let head = model.leftHead
        EmptyState(title: head.title, detail: head.detail, busy: head.busy,
                   action: head.tryAgain ? EmptyState.Action(title: Verb.tryAgain) { Task { await model.lookForLeft(force: true) } } : nil)
            .padding(.leading, Edge.text - Edge.box)
            .padding(.trailing, Space.m)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xs)
    }
}

/// Reply and No reply needed on their own line at the foot of a row under Waiting on you.
struct OwedActions: View {
    @Bindable var model: AppModel
    var key: String

    var body: some View {
        HStack(spacing: Space.xs) {
            TextButton(title: Verb.reply, tone: .accent, help: "Write back") { model.reply(to: key) }
            TextButton(title: "No reply needed", tone: .quiet, help: "Take it off this list until they write again") { Task { await model.noReplyNeeded(key) } }
        }
    }
}

/// Unsent drafts: written here, or saved in a mailbox.
struct LeftDraftList: View {
    @Bindable var model: AppModel

    var body: some View {
        let drafts = model.leftDrafts
        if !drafts.isEmpty {
            SectionHeader(title: "Unsent drafts", count: drafts.count).padding(.leading, Edge.text - Edge.box)
            ForEach(drafts) { LeftDraftRow(model: model, draft: $0) }
        }
    }
}

/// One unsent draft, laid out like a scheduled email's row.
struct LeftDraftRow: View {
    @Bindable var model: AppModel
    var draft: LeftDraft
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: Space.hair) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(draft.name).type(.body).foregroundStyle(ink.primary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if case .mailbox(let saved, _) = draft {
                    Text(timeLabel(saved.savedAt, now: model.now)).type(.note).foregroundStyle(ink.secondary).monospacedDigit().fixedSize()
                }
            }
            Text(draft.subject).type(.note).foregroundStyle(ink.secondary).lineLimit(1)
            HStack(spacing: Space.xs) {
                if case .mailbox(let saved, let account) = draft {
                    if saved.webURL != nil {
                        TextButton(title: account?.kind == .outlook ? "Open in Outlook" : "Open in Gmail", tone: .accent, leaves: true) { model.openLeftDraft(draft) }
                    }
                    TextButton(title: "Not needed", tone: .quiet, help: "Take it off this list. The draft stays in your mailbox") {
                        Task { await model.draftNotNeeded(saved) }
                    }
                } else {
                    TextButton(title: "Go on writing", tone: .accent) { model.openLeftDraft(draft) }
                }
            }
            .padding(.top, Space.xs)
        }
        .padding(.leading, Edge.text - Edge.box)
        .padding(.trailing, Space.m)
        .padding(.vertical, Space.s)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Unsent draft, \(draft.name), \(draft.subject)")
    }
}
