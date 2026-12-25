// Remind me if no reply in the app: the reminder menu and its keys, setting and clearing it with Undo, Nudge, the offer on the Sent note, and the No reply yet group's words.
import SwiftUI
import WoozyMailCore

/// Which thread the reminder menu is open on, and which of its lines the arrow keys are on.
struct FollowUpMenuState: Equatable {
    var key: String?
    var selection = 1
}

extension AppModel {
    // MARK: State

    /// The reminder on a thread as the latest snapshot has it: waiting, or come back.
    func followUp(_ key: String) -> FollowUp? {
        _ = snapshot
        return snapshot.followUps[key] ?? snapshotRowsByID[key]?.followUp
    }

    /// True once the reminder has come back with no reply: the thread is under No reply yet.
    func followUpIsDue(_ key: String) -> Bool {
        followUp(key).map { FollowingUp.isDue($0, now: now) } ?? false
    }

    /// He wrote last on it, so it can wait on a reply. Never while a reply on it is going out.
    func canRemind(_ key: String) -> Bool {
        guard let row = row(key), sendingKey == nil else { return false }
        return FollowingUp.canWait(row.thread)
    }

    // MARK: The menu

    /// W, or the toolbar's Remind me: opens the menu on the thread, on 3 days.
    func openFollowUpMenu(_ key: String) {
        guard canRemind(key) || followUp(key) != nil else { return }
        snoozeMenuKey = nil
        closeLabelPicker()
        followUpMenu = FollowUpMenuState(key: key, selection: 1)
    }

    func closeFollowUpMenu() { followUpMenu = FollowUpMenuState() }

    /// The menu's own keys while it is open: Up and Down move, Return picks, Esc or W closes. Nil lets the key through.
    func handleFollowUpMenu(_ key: Key) -> Bool? {
        let count = FollowingUp.choices.count
        switch key {
        case .up, .k: followUpMenu.selection = max(0, followUpMenu.selection - 1)
        case .down, .j: followUpMenu.selection = min(count - 1, followUpMenu.selection + 1)
        case .returnKey:
            guard FollowingUp.choices.indices.contains(followUpMenu.selection) else { return true }
            let days = FollowingUp.choices[followUpMenu.selection].days
            Task { await remindIfNoReply(days: days) }
        case .escape, .w: closeFollowUpMenu()
        default: return nil
        }
        return true
    }

    // MARK: Set and clear

    /// When a reminder set now for `days` comes back.
    func followUpDue(days: Int) -> Date { now.addingTimeInterval(TimeInterval(days) * 86_400) }

    /// Keeps "Remind me if no reply" on the thread, on this Mac only. Nothing is ever sent by it. Undo puts back what was there.
    /// `sentAt` is when a reply just went, from the Sent note: the list may not have that reply yet, so it waits from then.
    func remindIfNoReply(days: Int, _ target: String? = nil, sentAt: Date? = nil) async {
        guard let key = target ?? followUpMenu.key ?? actionKey, let row = row(key) else { return }
        closeFollowUpMenu()
        guard sentAt != nil || FollowingUp.canWait(row.thread) else { return }
        let before = followUp(key)
        let due = followUpDue(days: days)
        let followUp = sentAt.map { FollowUp(threadKey: key, due: due, since: $0) } ?? FollowUp(thread: row.thread, due: due, now: now)
        do {
            try await service.setFollowUp(followUp)
            showToast("Back \(SnoozeTimes.words(due, now: now)) if nobody replies", action: Verb.undo, duration: undoTime) { [weak self] in
                Task { await self?.putBack(before, key: key) }
            }
        } catch {
            showToast("No reminder set: \(error.localizedDescription)", duration: .seconds(4))
        }
    }

    /// Done waiting: the reminder goes, and the thread leaves No reply yet. Undo puts the same reminder back, come back or not.
    /// "Anything left?" lets go of it too, until someone writes on it again.
    func doneWaiting(_ target: String? = nil) async {
        guard let key = target ?? followUpMenu.key ?? actionKey else { return }
        let before = followUp(key)
        guard before != nil || isLeftSilent(key) else { return }
        closeFollowUpMenu()
        let newest = row(key)?.thread.lastMessage?.id
        do {
            if let newest { try await keepLetGo(key, newest) }
        } catch where before == nil {
            showToast("Still waiting: \(error.localizedDescription)", duration: .seconds(4))
            return
        } catch {}
        if before != nil { await service.clearFollowUp(threadKey: key) }
        showToast("Done waiting", action: Verb.undo, duration: undoTime) { [weak self] in
            Task {
                try? await self?.keepLetGo(key, nil)
                if let before { await self?.putBack(before, key: key) }
            }
        }
    }

    /// Undo: the reminder as it was before, or none.
    private func putBack(_ before: FollowUp?, key: String) async {
        if let before {
            do { try await service.setFollowUp(before) } catch { showToast(error.localizedDescription, duration: .seconds(4)) }
        } else {
            await service.clearFollowUp(threadKey: key)
        }
    }

    /// Nudge: opens the email with an empty reply. Nothing is written for him unless he asks for a draft, and nothing sends but
    /// his own Send. Sending it ends the reminder.
    func nudge(_ key: String) {
        closeFollowUpMenu()
        reply(to: key)
    }

    // MARK: The Sent note

    /// "Sent to Maren. Remind me if no reply?" with In 3 days, after a reply went. Cmd-Z never takes it up: it offers, it undoes
    /// nothing.
    func showSentToast(_ text: String, key: String) {
        guard row(key) != nil else {
            showToast(text)
            return
        }
        let sentAt = now
        showToast("\(text). Remind me if no reply?", action: "In \(FollowingUp.quickDays) days", duration: .seconds(6), offer: true) { [weak self] in
            Task { await self?.remindIfNoReply(days: FollowingUp.quickDays, key, sentAt: sentAt) }
        }
    }
}

extension FollowingUp {
    /// The second line's lead on a row that has come back: "No reply in 3 days. "
    static func lead(_ followUp: FollowUp, now: Date) -> String { words(followUp, now: now) + ". " }
}

/// The reminder menu, a card under what opened it: 1 day, 3 days or 1 week, and the line saying nothing is sent. With a reminder
/// already on the thread it says when, and offers to stop waiting.
struct FollowUpMenu: View {
    @Bindable var model: AppModel
    var key: String
    static let width: CGFloat = 290
    @Environment(\.ink) private var ink
    @State private var hoveredIndex: Int?
    @State private var hoveringDone = false

    var body: some View {
        let current = model.followUp(key)
        VStack(alignment: .leading, spacing: Space.hair) {
            SectionHeader(title: "Remind me if no reply") {
                IconButton(icon: "xmark", label: "Close", help: "Close, Esc") { model.closeFollowUpMenu() }
                    .padding(.trailing, -Space.xs)
            }
            .padding(.top, -Space.xl)
            .padding(.leading, 10)
            ForEach(Array(FollowingUp.choices.enumerated()), id: \.offset) { index, choice in
                let due = model.followUpDue(days: choice.days)
                let on = index == model.followUpMenu.selection || hoveredIndex == index
                Button { Task { await model.remindIfNoReply(days: choice.days, key) } } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text("In \(choice.label)").type(.body).foregroundStyle(ink.primary)
                        Spacer(minLength: Space.m)
                        Text(SnoozeMenu.short(due, now: model.now)).type(.note).foregroundStyle(ink.secondary).monospacedDigit()
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: Height.regular)
                    .background(RoundedRectangle(cornerRadius: ink.radius.control - 2, style: .continuous)
                        .fill(on ? ink.wash : .clear))
                    .animation(Moves.hover, value: on)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.control - 2))
                .onHover { inside in
                    if inside {
                        hoveredIndex = index
                        model.followUpMenu.selection = index
                    } else if hoveredIndex == index {
                        hoveredIndex = nil
                    }
                }
                .disabled(!model.canRemind(key))
                .accessibilityLabel("In \(choice.label), \(SnoozeTimes.words(due, now: model.now))")
            }
            if let current {
                Rectangle().fill(ink.rule).frame(height: ink.hairline).padding(.vertical, 6).padding(.horizontal, 10)
                Button { Task { await model.doneWaiting(key) } } label: {
                    Text("Done waiting").type(.body).foregroundStyle(ink.primary)
                        .padding(.horizontal, 10).frame(minHeight: Height.regular)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: ink.radius.control - 2, style: .continuous)
                            .fill(hoveringDone ? ink.wash : .clear))
                        .animation(Moves.hover, value: hoveringDone)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle(radius: ink.radius.control - 2))
                .onHover { hoveringDone = $0 }
                Text(FollowingUp.isDue(current, now: model.now)
                     ? "\(FollowingUp.words(current, now: model.now))."
                     : "Set for \(SnoozeTimes.words(current.due, now: model.now)).")
                    .type(.note).foregroundStyle(ink.secondary)
                    .padding(.horizontal, 10).padding(.top, 6)
            }
            Text("Comes back here if nobody writes. Nothing is sent.")
                .type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10).padding(.top, current == nil ? 6 : 0)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .frame(width: Self.width, alignment: .leading)
        .elevation(.floating, radius: ink.radius.box)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Remind me if no reply")
    }
}

/// Where the reminder menu hangs: the bounds of what opened it, by thread key ("toolbar" for the open email's button).
struct FollowUpAnchorKey: PreferenceKey {
    static let defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, new in new }
    }
}

/// Nudge and Done waiting on their own line at the foot of a row under No reply yet.
struct NoReplyActions: View {
    @Bindable var model: AppModel
    var key: String

    var body: some View {
        HStack(spacing: Space.xs) {
            TextButton(title: "Nudge", tone: .accent, help: "Write to them again") { model.nudge(key) }
            TextButton(title: "Done waiting", tone: .quiet, help: "Stop waiting on a reply") { Task { await model.doneWaiting(key) } }
        }
    }
}

/// The open email's Remind me, in the toolbar's glass group: opens the reminder menu under it. Filled once a reminder is set.
struct FollowUpToolButton: View {
    @Bindable var model: AppModel
    var key: String
    var compact: Bool

    var body: some View {
        let set = model.followUp(key) != nil
        ToolButton(title: set ? "Reminder set" : "Remind me", icon: set ? "bell.fill" : "bell", key: "W", compact: compact,
                   help: set ? "Reminder set, W. Change it or stop waiting" : "Remind me if no reply, W") {
            if model.followUpMenu.key == key { model.closeFollowUpMenu() } else { model.openFollowUpMenu(key) }
        }
        .anchorPreference(key: FollowUpAnchorKey.self, value: .bounds) { ["toolbar": $0] }
    }
}
