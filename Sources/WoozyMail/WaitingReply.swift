// The reply waiting on an open email, shown in its own washed box under the brief while the reply pane is closed: one written ahead, or one he left earlier. Send, edit or discard it from there.
import AppKit
import SwiftUI
import WoozyMailCore

struct WaitingReplyCard: View {
    @Bindable var model: AppModel
    var row: InboxRow
    @Environment(\.ink) private var ink

    var body: some View {
        if let waiting = model.waitingReply(for: row) {
            // In its own washed box, so it is never taken for a message in the chain: the pencil line the list marks a drafted
            // reply with, its heading, "Not sent" at the end, then the words and what can be done with them.
            let shape = RoundedRectangle(cornerRadius: ink.radius.box, style: .continuous)
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    Image(systemName: "pencil.line").icon(IconSize.inline, .semibold).foregroundStyle(ink.secondary).accessibilityHidden(true)
                    heading(waiting).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Space.s)
                    Text("Not sent").type(.small, .semibold).foregroundStyle(ink.secondary).fixedSize()
                }
                if waiting.canSendFromCard {
                    Text("To \(model.replyWords(row).sendTo)")
                        .type(.small)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                Text(waiting.text).type(.body).foregroundStyle(ink.primary).fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, Space.xs)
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
                .padding(.top, Space.s)
            }
            .padding(Space.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(ink.style.cards == .filled ? ink.card : .clear))
            // A ruled style draws the draft as a box: a 1 pt outline, no fill.
            .overlay {
                if ink.style.cards == .ruled {
                    shape.strokeBorder(ink.rule, lineWidth: max(ink.hairline, Stroke.outline))
                } else if ink.increaseContrast {
                    shape.strokeBorder(ink.rule, lineWidth: ink.hairline)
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
        guard !waiting.kept else { return Text("Your draft").font(ink.font(.note, .semibold)).foregroundStyle(ink.secondary) }
        guard let saying = waiting.saying, !saying.isEmpty else { return Text("Draft reply").font(ink.font(.note, .semibold)).foregroundStyle(ink.secondary) }
        return Text("\(Text("Draft reply, saying ").foregroundStyle(ink.secondary))\(Text(saying).foregroundStyle(ink.primary))")
            .font(ink.font(.note, .semibold))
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
    /// The narrowest the blank gets when it shares the line with the chips: room for its placeholder.
    private static var shortest: CGFloat { 150 }

    /// The room the blank needs on the chips' line: what is typed in it, whole, plus Change it. Once that is more than the line
    /// has left, the blank drops under the chips, where it has the pane's width.
    private var blankWidth: CGFloat {
        let words = model.draft.adjustLine
        guard !words.isEmpty else { return Self.shortest }
        let measured = (words as NSString).size(withAttributes: [.font: ink.face.nsFont(size: TypeStyle.body.size, weight: .regular)]).width
        return max(Self.shortest, ceil(measured) + Self.verbWidth + Space.s)
    }

    var body: some View {
        // One layout for both shapes, so the blank stays the same field, with the caret in it, when it drops under the chips.
        ChipsThenBlank(blankWidth: blankWidth, spacing: Space.l, lineSpacing: Space.s) {
            chips
            blank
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

/// The adjust line's shape: the chips at their own widths, then the blank in the rest of the line when `blankWidth` fits
/// there, or under the chips across the whole width when it does not. The last subview is the blank.
private struct ChipsThenBlank: Layout {
    var blankWidth: CGFloat
    var spacing: CGFloat
    var lineSpacing: CGFloat

    private struct Shape {
        var chips: [CGSize]
        var chipsWidth: CGFloat
        var oneLine: Bool
        var blank: CGSize
    }

    private func shape(_ width: CGFloat, _ subviews: Subviews) -> Shape {
        let chips = subviews.dropLast().map { $0.sizeThatFits(.unspecified) }
        let chipsWidth = chips.map(\.width).reduce(0, +) + spacing * CGFloat(max(chips.count - 1, 0))
        let lead = chips.isEmpty ? 0 : chipsWidth + spacing
        let oneLine = lead + blankWidth <= width
        let blankRoom = oneLine ? width - lead : width
        let blank = subviews.last?.sizeThatFits(ProposedViewSize(width: blankRoom, height: nil)) ?? .zero
        return Shape(chips: chips, chipsWidth: chipsWidth, oneLine: oneLine, blank: CGSize(width: blankRoom, height: blank.height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (subviews.dropLast().map { $0.sizeThatFits(.unspecified).width }.reduce(0, +) + blankWidth + spacing * CGFloat(subviews.count - 1))
        let shape = shape(width, subviews)
        let chipsHeight = shape.chips.map(\.height).max() ?? 0
        let height = shape.oneLine ? max(chipsHeight, shape.blank.height) : chipsHeight + lineSpacing + shape.blank.height
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let last = subviews.last else { return }
        let shape = shape(bounds.width, subviews)
        let chipsHeight = shape.chips.map(\.height).max() ?? 0
        let lineHeight = shape.oneLine ? max(chipsHeight, shape.blank.height) : chipsHeight
        var x = bounds.minX
        for (subview, size) in zip(subviews.dropLast(), shape.chips) {
            subview.place(at: CGPoint(x: x, y: bounds.minY + (lineHeight - size.height) / 2), proposal: ProposedViewSize(size))
            x += size.width + spacing
        }
        let origin = shape.oneLine
            ? CGPoint(x: x, y: bounds.minY + (lineHeight - shape.blank.height) / 2)
            : CGPoint(x: bounds.minX, y: bounds.minY + chipsHeight + lineSpacing)
        last.place(at: origin, proposal: ProposedViewSize(shape.blank))
    }
}
