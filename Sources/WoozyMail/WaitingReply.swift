// The reply waiting on an open email, shown under its brief while the reply pane is closed: one written ahead, or one he left earlier. Send, edit or discard it from there.
import SwiftUI
import WoozyMailCore

struct WaitingReplyCard: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink

    var body: some View {
        if let waiting = model.waitingReply(for: row) {
            // On the sheet under a hairline, like the reply pane: no card, the words on the sheet's text edge.
            VStack(alignment: .leading, spacing: Space.m) {
                Rectangle().fill(ink.rule).frame(height: ink.hairline)
                VStack(alignment: .leading, spacing: Space.s) {
                    heading(waiting).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text(waiting.text).type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                    // A clash in the calendar when it was written is said again here, so it is seen before the reply is sent.
                    // "You're free then" is already in the brief above.
                    if let calendar = waiting.calendar, calendar.hasPrefix("Clashes") {
                        Text("Your calendar: \(calendar.prefix(1).lowercased() + calendar.dropFirst())")
                            .type(.note, .semibold).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
                    }
                    // Two things are looked at before a reply goes, so the card says them and offers no Send: open it first.
                    if waiting.maySent {
                        Text(AppModel.maySentWords).type(.note, .semibold).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
                    } else if waiting.newerSince {
                        Text("A newer message arrived after you wrote this. Open it to check it still fits.")
                            .type(.note, .semibold).foregroundStyle(ink.amber).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: Space.s) {
                        if waiting.canSendFromCard {
                            MailButton(title: Verb.send, role: .primary, size: .compact, busy: model.sendingKey == row.id,
                                       help: "Send this reply to \(model.replyWords(row).sendTo)") { Task { await model.sendWaitingReply() } }
                        }
                        TextButton(title: Verb.edit, tone: .accent, help: Verb.help(Verb.edit, key: "R")) { model.startDraft() }
                            .padding(.leading, waiting.canSendFromCard ? Space.l - Space.s : 0)
                        Spacer(minLength: Space.s)
                        TextButton(title: Verb.discardDraft, tone: .destructive) { model.discardWaitingReply(row) }
                    }
                    .padding(.top, Space.xs)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(waiting.kept ? "Your draft" : "Draft reply\(waiting.saying.map { ", saying \($0)" } ?? "")")
        } else if model.predraftingKey == row.id {
            HStack(spacing: Space.s) {
                ProgressDot()
                Text("Drafting a reply…").type(.note).foregroundStyle(ink.secondary)
            }
            .frame(height: Height.compact)
            .accessibilityElement(children: .combine)
        }
    }
}

extension WaitingReplyCard {
    /// "Your draft" for his own words. A reply written for him also says what it was written to say, in the stronger ink,
    /// because that is a choice the app made for him: "Draft reply, saying yes, Friday works".
    func heading(_ waiting: AppModel.WaitingReply) -> Text {
        guard !waiting.kept else { return Text("Your draft").font(TypeStyle.note.font(.semibold)).foregroundStyle(ink.secondary) }
        guard let saying = waiting.saying, !saying.isEmpty else { return Text("Draft reply").font(TypeStyle.note.font(.semibold)).foregroundStyle(ink.secondary) }
        return Text("\(Text("Draft reply, saying ").foregroundStyle(ink.secondary))\(Text(saying).foregroundStyle(ink.primary))")
            .font(TypeStyle.note.font(.semibold))
    }
}

/// Under a reply in the pane: change it by asking. Three accent doing words, then a blank for anything else, on one line
/// while there is room. The reply stays on
/// show while the change is made.
struct AdjustLine<F: Hashable>: View {
    @Bindable var model: AppModel
    var focus: FocusState<F?>.Binding
    var field: F
    @Environment(\.ink) private var ink

    private var adjusting: String? { model.draft.adjusting }
    private var typed: String { model.draft.adjustLine.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !typed.isEmpty && model.canAdjust }
    /// The change on its way came from the blank, not from a chip.
    private var typedChange: Bool { adjusting.map { !AppModel.quickChanges.contains($0) } ?? false }
    private static var verbWidth: CGFloat { 84 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.l) {
                chips
                blank.frame(minWidth: 150, idealWidth: 150, maxWidth: .infinity)
            }
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.l) { chips }
                blank.frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private var chips: some View {
        ForEach(AppModel.quickChanges, id: \.self) { change in
            TextButton(title: change, tone: .accent, busy: adjusting == change, help: "Make the reply \(change.lowercased())") {
                Task { await model.adjustDraft(change) }
            }
            // The one on its way keeps full strength; busy already takes no clicks.
            .disabled(!model.canAdjust && adjusting != change)
            .accessibilityHint("Changes the reply in the box")
        }
    }

    private var blank: some View {
        LineField(label: "Say what to change in the reply", text: $model.draft.adjustLine, placeholder: "or say what to change", focus: focus,
                  field: field, width: nil, style: .body, trailingInset: ready || typedChange ? Self.verbWidth : 0)
            .onSubmit { Task { await model.adjustFromLine() } }
            .allowsHitTesting(adjusting == nil)
            .overlay(alignment: .trailing) {
                if typedChange {
                    HStack(spacing: 6) {
                        ProgressDot()
                        Text(Verb.changing).type(.note).foregroundStyle(ink.secondary)
                    }
                } else {
                    TextButton(title: Verb.changeIt, tone: .accent, help: Verb.help(Verb.changeIt, key: "Return")) { Task { await model.adjustFromLine() } }
                        .opacity(ready ? 1 : 0)
                        .allowsHitTesting(ready)
                        .accessibilityHidden(!ready)
                }
            }
    }
}
