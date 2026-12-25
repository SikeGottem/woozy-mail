// "Anything left?" as Unfold draws it: one line saying how much is left and what was checked, then who is waiting and who hasn't answered as ordinary lines, then each unsent draft on a line of its own.
import SwiftUI
import WoozyMailCore

/// How much is left in the headline's face, with what was checked, and what wasn't, under it.
struct LeftHeadLine: View {
    @Bindable var model: AppModel
    @Environment(\.ink) private var ink
    @Environment(\.unfold) private var columns

    var body: some View {
        let head = model.leftHead
        PlainLine(tall: true) {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    HStack(spacing: Space.m) {
                        Text(head.title)
                            .font(ink.headline(columns.line, .medium)).roleCase(.display).foregroundStyle(ink.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        if head.busy || model.leftLooking { ProgressDot() }
                    }
                    if let detail = head.detail {
                        Text(detail).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if head.tryAgain { TextButton(title: Verb.tryAgain, tone: .accent) { Task { await model.lookForLeft(force: true) } } }
            }
            .padding(.vertical, Space.s)
        }
        .overlay(alignment: .bottom) { BandRule() }
    }
}

/// Unsent drafts, here first and then the mailboxes': who to, what about, and the way back into it.
struct LeftDraftLines: View {
    @Bindable var model: AppModel

    var body: some View { ForEach(model.leftDrafts) { LeftDraftLine(model: model, draft: $0) } }
}

private struct LeftDraftLine: View {
    @Bindable var model: AppModel
    var draft: LeftDraft
    @Environment(\.ink) private var ink

    var body: some View {
        UnfoldLineFrame(height: Unfold.read) {
            Text(draft.name).font(ink.words(15)).foregroundStyle(ink.primary).lineLimit(1)
        } middle: {
            HStack(alignment: .firstTextBaseline, spacing: Space.l) {
                Text(draft.subject).font(ink.words(15)).foregroundStyle(ink.primary).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if case .mailbox(let saved, _) = draft {
                    Text("Saved \(timeLabel(saved.savedAt, now: model.now))").type(.note).foregroundStyle(ink.secondary).monospacedDigit().fixedSize()
                    TextButton(title: "Not needed", help: "Take it off this list. The draft stays in your mailbox") { Task { await model.draftNotNeeded(saved) } }
                } else {
                    Text("Not sent").type(.note).foregroundStyle(ink.secondary).fixedSize()
                }
            }
        } trailing: {
            if case .mailbox(let saved, let account) = draft {
                if saved.webURL != nil {
                    TextButton(title: account?.kind == .outlook ? "Open in Outlook" : "Open in Gmail", tone: .accent, leaves: true) { model.openLeftDraft(draft) }
                }
            } else {
                TextButton(title: "Go on writing", tone: .accent) { model.openLeftDraft(draft) }
            }
        }
        .overlay(alignment: .bottom) { BandRule() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Unsent draft, \(draft.name), \(draft.subject)")
    }
}

extension AppModel {
    /// Someone is waiting on him on it, and "Anything left?" is on show and lists it so.
    func isLeftOwed(_ key: String) -> Bool { filter == .left && leftEnds.owed.contains { $0.id == key } }
}
