// Replies written ahead for mail that needs an answer, what the calendar adds to a draft, and changing a draft by saying what to change.
import Foundation
import WoozyMailCore

extension AppModel {
    /// How many emails have a reply written ahead at once: the ones at the top of the list.
    static let predraftLimit = 6

    /// The reply written ahead for this row, while it still answers the newest message and nothing he typed has replaced it.
    func predraft(for row: InboxRow) -> Predraft? {
        guard let made = predrafts[row.id], made.messageID == row.thread.lastIncoming?.id, !row.thread.isReplied, !hasKeptDraft(row.id),
              scheduledReply(row.id) == nil,
              !withHandled(row).isHandled else { return nil }
        return made
    }

    /// The reply waiting for this email, shown under its brief while the reply pane is closed: one he left earlier, or one
    /// written ahead.
    func waitingReply(for row: InboxRow) -> WaitingReply? {
        if let kept = keptDraft(row.id) {
            let newest = row.thread.lastIncoming?.id
            let behind = kept.answering != nil && newest != nil && kept.answering != newest
            return WaitingReply(text: kept.text, kept: true, saying: nil, calendar: nil, newerSince: behind, maySent: kept.maySent)
        }
        if let ahead = predraft(for: row) {
            return WaitingReply(text: signedDraft(ahead.text, accountID: row.thread.accountID), kept: false, saying: ahead.line, calendar: ahead.calendar, newerSince: false, maySent: false)
        }
        return nil
    }

    /// A reply waiting under an email's brief.
    struct WaitingReply: Equatable {
        var text: String
        /// His own words left earlier, as opposed to a reply written for him.
        var kept: Bool
        /// What a reply written for him was written to say ("yes, Friday works"): the choice the app made, shown so it is seen
        /// before Send.
        var saying: String?
        var calendar: String?
        /// Someone wrote on the thread after this was left. It is not sent from the card until he has opened it.
        var newerSince: Bool
        /// A send of it ended with no clear answer.
        var maySent: Bool
        /// Send is offered on the card only when nothing about the reply needs a look first.
        var canSendFromCard: Bool { !newerSince && !maySent }
    }

    /// What the calendar says about the time this email names, as a fact for the model and as words for the user. The fact is in
    /// his own voice, because told about "the user" the small model answers "you can join". A clash is told without the other
    /// event's name: that is his business, not the sender's.
    func calendarFacts(for row: InboxRow) -> (facts: [String], words: String?) {
        // The event this email led to, once it is on the calendar, is not something else in the way of itself.
        guard let event = event(for: row), let words = calendar.availability(for: event, apart: row.event?.created.id) else { return ([], nil) }
        let when = deadlineLabel(day: event.date, time: event.time, now: now)?.full ?? event.date
        // Only what the calendar shows. Whether he goes is his to say, and the event's title is the email's own words, so
        // neither is in the fact: a free hour is not a yes.
        if words.hasPrefix("Clashes") { return (["My calendar already has something else on at \(when)."], words) }
        return (["My calendar has nothing on at \(when)."], words)
    }

    /// Drops replies written ahead that no longer answer anything: the email is gone, answered, or has a newer message.
    func prunePredrafts(_ rows: [InboxRow]) {
        guard !predrafts.isEmpty else { return }
        predrafts = predrafts.filter { key, made in
            rows.contains { $0.id == key && !$0.thread.isReplied && $0.thread.lastIncoming?.id == made.messageID }
        }
    }

    /// The next email to write ahead for: among the first few that need him, the first with no reply waiting.
    /// Reads `allGroups.need` so predrafting continues regardless of active list filter or search query.
    func nextToPredraft() -> InboxRow? {
        // Settings' "Write replies ahead" off: none is started (any already written stay).
        guard predrafting, preferences.draftsAhead, !isOffline else { return nil }
        return allGroups.need.filter { !$0.thread.isReplied }.prefix(Self.predraftLimit).first { row in
            guard let incoming = row.thread.lastIncoming, !predraftSkipped.contains(incoming.id) else { return false }
            // One that failed waits a while before it is tried again.
            if let failed = predraftFailures[incoming.id], failed.retryAt > now { return false }
            if hasKeptDraft(row.id) || predraft(for: row) != nil { return false }
            // The reply pane is open on it: whatever is written there is his to decide.
            if openKey == row.id && pane == .draft { return false }
            return Self.autoDirection(row) != nil
        }
    }

    /// How many times one email's reply is tried before it is left for him to ask for, and how long between tries.
    static let predraftTries = 3
    static let predraftRetry: TimeInterval = 600

    /// Starts the writing, unless it is already going. One at a time: the model is one shared thing.
    func schedulePredrafts() {
        guard predrafting, predraftTask == nil, nextToPredraft() != nil else { return }
        predraftGeneration += 1
        let generation = predraftGeneration
        predraftTask = Task { [weak self] in
            await self?.writePredrafts(generation: generation)
            guard let self, self.predraftGeneration == generation else { return }
            self.predraftTask = nil
        }
    }

    func writePredrafts(generation: Int? = nil) async {
        let activeGeneration = generation ?? predraftGeneration
        while !Task.isCancelled, predraftGeneration == activeGeneration,
              let row = nextToPredraft(), let incoming = row.thread.lastIncoming, let first = Self.autoDirection(row) {
            predraftingKey = row.id
            let known = calendarFacts(for: row)
            do {
                let text = try await service.draft(threadKey: row.id, direction: first.direction, facts: known.facts)
                guard predraftGeneration == activeGeneration else { return }
                // Written while he was away from it; if he has since opened the pane, typed a reply, turned predrafting off,
                // discarded/replied to the thread, or marked it handled, drop the background draft.
                let latestRow = self.row(row.id)
                if predrafting, !Task.isCancelled, !predraftSkipped.contains(incoming.id),
                   !hasKeptDraft(row.id), !(openKey == row.id && pane == .draft),
                   latestRow?.isHandled != true, latestRow?.thread.isReplied != true {
                    predrafts[row.id] = Predraft(text: text, line: first.chip.map(Self.inSentence) ?? "a short answer", chip: first.chip,
                                                 messageID: incoming.id, calendar: known.words)
                }
            } catch {
                if error is CancellationError || Task.isCancelled {
                    if predraftGeneration == activeGeneration { predraftingKey = nil }
                    return
                }
                guard predraftGeneration == activeGeneration else { return }
                // Tried again later, a few times: what failed may be something that passes (the model busy, a login that lapsed).
                // After that it is left: Reply still drafts it on request, and says why if it cannot.
                let tries = (predraftFailures[incoming.id]?.tries ?? 0) + 1
                Log.failure("draft", "a reply was not written ahead (try \(tries))", error)
                if tries >= Self.predraftTries {
                    predraftFailures[incoming.id] = nil
                    if predraftSkipped.count >= 500 { predraftSkipped.removeAll() }
                    predraftSkipped.insert(incoming.id)
                } else {
                    if predraftFailures.count >= 500 {
                        let cutoff = now
                        predraftFailures = predraftFailures.filter { $0.value.retryAt > cutoff }
                    }
                    predraftFailures[incoming.id] = (tries, now.addingTimeInterval(Self.predraftRetry))
                }
            }
            if predraftGeneration == activeGeneration { predraftingKey = nil }
        }
    }

    /// Throw away the reply waiting for this email. One written ahead is not written again.
    func discardWaitingReply(_ row: InboxRow) {
        if let incoming = row.thread.lastIncoming { predraftSkipped.insert(incoming.id) }
        let ahead = predrafts[row.id]
        let kept = takeKeptDraft(row.id)
        predrafts[row.id] = nil
        showToast("Draft discarded", action: Verb.undo, duration: undoTime) { [weak self] in
            guard let self else { return }
            if let incoming = row.thread.lastIncoming { self.predraftSkipped.remove(incoming.id) }
            if let ahead { self.predrafts[row.id] = ahead }
            if let kept { self.keepDraft(kept, for: row.id) }
        }
    }

    /// Send on the waiting reply: the pane opens with it and it goes the one way any reply goes. If Send stops to ask (a file
    /// mentioned and none attached), the pane is there to answer in.
    func sendWaitingReply() async {
        guard pane == .none, let key = openKey, let row = row(key), let waiting = waitingReply(for: row), waiting.canSendFromCard else { return }
        startDraft()
        await sendReply()
    }

    // MARK: Change the reply

    /// The one-click changes offered under a reply.
    static let quickChanges = ["Shorter", "More formal", "Friendlier"]

    /// True when the reply in the box can be changed by asking: there are words, and nothing else is working on them.
    var canAdjust: Bool {
        pane == .draft && !draft.sending && !draft.writing && draft.adjusting == nil && draftHasWords
    }

    /// Return in "Change it", or one of its chips: the reply in the box is changed as asked and the rest is left alone.
    /// The words stay on show while it works, and the old ones come back with Undo. Nothing is sent.
    func adjustDraft(_ instruction: String) async {
        let instruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAdjust, let key = openKey, !instruction.isEmpty else { return }
        cancelDraftWork?()
        cancelDraftWork = nil
        draftGeneration += 1
        let generation = draftGeneration
        let before = draft.text
        // The model changes the words, not the signature: it never sees it, and what is under the words stays as it is.
        let (words, tail) = SignatureText.split(before)
        draft.adjusting = instruction
        draft.error = nil
        let service = self.service
        let work = Task { try await service.adjustDraft(threadKey: key, draft: words, instruction: instruction) }
        cancelDraftWork = { work.cancel() }
        defer { if generation == draftGeneration { cancelDraftWork = nil } }
        do {
            var text = try await work.value
            if !tail.isEmpty { text = SignatureText.dropSignOffName(text, profile: currentProfile()) + tail }
            guard generation == draftGeneration, pane == .draft, openKey == key else { return }
            draft.adjusting = nil
            // He typed while it worked: his words stay.
            guard draft.text == before else { return }
            draft.text = text
            draft.written = text
            draft.adjustLine = ""
            showToast("Reply changed", action: Verb.undo, duration: undoTime) { [weak self] in
                guard let self, self.openKey == key, self.pane == .draft, !self.draft.sending, self.draft.text == text else { return }
                self.draft.text = before
            }
        } catch {
            guard generation == draftGeneration, pane == .draft, openKey == key else { return }
            draft.adjusting = nil
            if error is CancellationError { return }
            draft.error = "Couldn't change it: \(error.localizedDescription)"
        }
    }

    func adjustFromLine() async { await adjustDraft(draft.adjustLine) }
}
