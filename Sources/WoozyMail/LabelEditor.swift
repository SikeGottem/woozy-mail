// The one-line field a node's label is typed in, in place: Return saves, Escape cancels, leaving it saves, empty saves as no label, and it never takes more than a label's length.
import SwiftUI
import WoozyMailCore

/// A label being typed where it is shown (a stage's header, a card's note line, the step card's Label row). It reports once:
/// `commit` with what was typed (empty means no label), or `cancel`.
struct LabelEditor: View {
    var initial: String
    var placeholder: String
    var style: TypeStyle = .note
    var weight: Font.Weight = .regular
    var commit: (String) -> Void
    var cancel: () -> Void
    @Environment(\.ink) private var ink
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var text: String
    @State private var finished = false
    @FocusState private var focused: Bool

    init(initial: String, placeholder: String, style: TypeStyle = .note, weight: Font.Weight = .regular,
         commit: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        self.initial = initial
        self.placeholder = placeholder
        self.style = style
        self.weight = weight
        self.commit = commit
        self.cancel = cancel
        _text = State(initialValue: initial)
    }

    var body: some View {
        Group {
            if isSnapshot {
                Text(text.isEmpty ? placeholder : text).type(style, weight).foregroundStyle(text.isEmpty ? ink.secondary : ink.primary).lineLimit(1)
            } else {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .type(style, weight)
                    .foregroundStyle(ink.primary)
                    .focused($focused)
                    .onSubmit { finish(save: true) }
                    .onKeyPress(.escape) {
                        finish(save: false)
                        return .handled
                    }
                    .onChange(of: text) { _, now in if now.count > StepLabels.limit { text = String(now.prefix(StepLabels.limit)) } }
                    .onChange(of: focused) { _, now in if !now { finish(save: true) } }
                    .onAppear { focused = true }
            }
        }
        .padding(.bottom, Space.hair)
        .overlay(alignment: .bottom) { InlineUnderline(focused: true, hovering: false, bad: false) }
        .accessibilityLabel(placeholder)
    }

    private func finish(save: Bool) {
        guard !finished else { return }
        finished = true
        if save { commit(text) } else { cancel() }
    }
}
