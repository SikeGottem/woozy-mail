// The sticky journal at the foot of the list (today's note on a soft paper surface, one quiet line when empty, Make task on a task-like line, earlier days read-only) and the working card's own small sticky.
import AppKit
import SwiftUI
import WoozyTodoCore

/// The note's one quiet idea: a soft warm tint of the theme's own amber over whatever the panel is, with a hairline of the same. No
/// texture, tape, skew or handwriting. Under Increase Contrast it's the plain surface with a primary hairline.
enum StickyPaper {
    static func fill(_ ink: Ink) -> Color { ink.increaseContrast ? ink.surface : ink.amber.opacity(ink.isDark ? 0.10 : 0.09) }
    static func edge(_ ink: Ink) -> Color { ink.increaseContrast ? ink.primary.opacity(0.75) : ink.amber.opacity(ink.isDark ? 0.26 : 0.30) }
}

struct StickyBlock: View {
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let sticky = model.sticky
        let focused = sticky.focus == .note
        let past = sticky.shownDay
        let open = past != nil || !sticky.isEmpty || focused
        let font = theme.type.nsFont(.note, .regular, role: .content)
        let height = editorHeight(sticky)
        let offer = sticky.offerLine(now: model.rowNow)
        let radius = theme.shape.cardRadius
        let order = RevealOrder(bottom: model.anchor.isBottom, skip: model.skipStagger)

        VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                if isSnapshot {
                    StandIn(lines: past == nil ? sticky.lines : sticky.pastText.components(separatedBy: "\n"), offer: offer, model: model,
                            reserve: past == nil ? MakeTaskButton.reserve : 0)
                } else {
                    // One editor for today's note and earlier days alike, so the keyboard stays with it as he steps through the days.
                    StickyEditor(sticky: sticky, ink: ink, theme: theme, font: font, taskLines: sticky.taskLines(now: model.rowNow),
                                 trailingReserve: past == nil ? MakeTaskButton.reserve : 0) { model.makeTask(fromStickyLine: $0) }
                        .frame(height: height)
                        .overlay(alignment: .topTrailing) { liveOffer(sticky, offer: offer, height: height) }
                }
                if past == nil, sticky.isEmpty, !focused {
                    // One quiet line: where today's note is, and, once there are earlier ones, the way to them. Clicks on the words go
                    // through to the text view under them.
                    HStack(spacing: 6) {
                        Image(systemName: "note.text").symbol(12, .regular)
                        Text(verbatim: theme.type.labelCase.apply("Today\u{2019}s note")).type(.note, role: .content)
                    }
                    .foregroundStyle(ink.secondary)
                    .frame(height: StickyNote.lineHeight)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            // Past its height the words scroll inside it: a short fade at the foot says there's more, instead of a cut line.
            .mask {
                VStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, overflows(sticky) ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 12)
                }
            }
            .overlay(alignment: .trailing) {
                // Collapsed, the step back sits on the quiet line itself, so an empty note with earlier ones is still one line.
                if !open, sticky.canStepBack { StepBack(sticky: sticky) }
            }
            .padding(.horizontal, open ? 12 : 8)
            .padding(.vertical, open ? 10 : 6)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(StickyPaper.fill(ink))
                    .overlay {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(focused ? ink.accent.opacity(0.6) : StickyPaper.edge(ink), lineWidth: max(ink.hairlineWidth, 1))
                    }
                    .opacity(open ? 1 : 0)
            }
            .animation(Motion.swap, value: open)
            .animation(Motion.swap, value: focused)

            if let past {
                DayStepper(sticky: sticky, day: past)
                    .transition(.opacity)
            } else if open, sticky.canStepBack {
                StepBack(sticky: sticky)
                    .padding(.leading, 4)
                    .transition(.opacity)
            }

            if let message = sticky.message {
                Text(verbatim: message.text)
                    .type(.note)
                    .foregroundStyle(message.isProblem ? ink.amber : ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .transition(.opacity)
            }
        }
        .animation(Motion.swap, value: sticky.message)
        .animation(Motion.swap, value: past)
        .padding(.leading, StageGeometry.gutter - 8)
        .padding(.trailing, StageGeometry.gutter - 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(Reveal(shown: model.form == .panel, delay: order.secondary, towardAnchor: model.anchor.towardAnchorY))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(past.map { "Sticky note, \(StickyJournal.spokenLabel($0)), read only" } ?? "Sticky note, today")
    }

    private func shownLines(_ sticky: StickyNote) -> Int {
        (sticky.shownDay == nil ? sticky.text : sticky.pastText).components(separatedBy: "\n").count
    }

    private func overflows(_ sticky: StickyNote) -> Bool {
        (isSnapshot ? CGFloat(shownLines(sticky)) * StickyNote.lineHeight : sticky.contentHeight) > StickyNote.maxHeight + 1
    }

    /// Grows with its words up to `StickyNote.maxHeight`, then the words scroll inside it.
    private func editorHeight(_ sticky: StickyNote) -> CGFloat {
        let measured = isSnapshot ? CGFloat(max(1, shownLines(sticky))) * StickyNote.lineHeight : sticky.contentHeight
        return min(StickyNote.maxHeight, max(StickyNote.lineHeight, measured))
    }

    /// The offer on its line, at the trailing edge, in the column the words never reach. Never on an earlier day.
    @ViewBuilder private func liveOffer(_ sticky: StickyNote, offer: Int?, height: CGFloat) -> some View {
        if let offer, sticky.lineFrames.indices.contains(offer) {
            let frame = sticky.lineFrames[offer]
            if frame.midY >= 0, frame.midY <= height {
                MakeTaskButton(model: model, index: offer)
                    .offset(y: frame.midY - StageGeometry.rowHeight / 2)
                    .transition(Motion.reduce ? .opacity : .opacity.combined(with: .offset(x: 6)))
                    .id(offer)
            }
        }
    }
}

/// "‹ Earlier": the one quiet way back to the journal's earlier days, shown only when there is one.
private struct StepBack: View {
    let sticky: StickyNote
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        Button { sticky.step(back: true) } label: {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left").symbol(10, .semibold)
                Text(verbatim: theme.type.buttonTitle("Earlier")).type(.note, .medium)
            }
            .foregroundStyle(ink.secondary)
            .frame(minHeight: 24)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .help("Earlier notes (\u{2318}[)")
        .accessibilityLabel("Earlier notes")
        .accessibilityHint("Shows the day before that has a note, read only")
    }
}

/// Reading an earlier day: "‹ Mon 9 Nov ›" and a quiet "Today" to come back. Back skips days with no note; forward from the newest
/// earlier day is today's note.
private struct DayStepper: View {
    let sticky: StickyNote
    let day: String
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            chevron("chevron.left", label: "Earlier note", enabled: sticky.canStepBack) { sticky.step(back: true) }
            Text(verbatim: StickyJournal.label(day))
                .type(.note, .medium)
                .foregroundStyle(ink.primary)
                .monospacedDigit()
                .padding(.horizontal, 2)
                .accessibilityLabel("\(StickyJournal.spokenLabel(day)), read only")
            chevron("chevron.right", label: "Later note", enabled: true) { sticky.step(back: false) }
            Spacer(minLength: 8)
            Button { sticky.showToday() } label: {
                Text(verbatim: theme.type.buttonTitle("Today"))
                    .type(.note, .medium)
                    .foregroundStyle(ink.secondary)
                    .frame(minWidth: 40, minHeight: 24, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .allowsWindowActivationEvents()
            .help("Back to today\u{2019}s note")
            .accessibilityLabel("Back to today\u{2019}s note")
        }
        .padding(.horizontal, 2)
    }

    private func chevron(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbol(10, .semibold)
                .foregroundStyle(ink.secondary.opacity(enabled ? 1 : 0.35))
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .allowsWindowActivationEvents()
        .disabled(!enabled)
        .help(label + (symbol == "chevron.left" ? " (\u{2318}[)" : " (\u{2318}])"))
        .accessibilityLabel(label)
    }
}

/// "Make task", quiet, on the line it would take, in a trailing column the words never reach. Disabled while one is being written.
struct MakeTaskButton: View {
    /// The column kept clear for it: the button and a gap before it.
    @MainActor static var reserve: CGFloat { RowButton(title: "Make task", label: "Make task") {}.width + 10 }

    let model: PanelModel
    let index: Int
    @Environment(\.ink) private var ink

    var body: some View {
        let line = model.sticky.lines.indices.contains(index) ? model.sticky.lines[index] : ""
        let words = StickyLines.strippingMarker(line)
        QuietButton(RowButton(title: "Make task", label: "Make task: \(words)", help: model.makeTaskHelp(line), disabled: model.sticky.making) {
            model.makeTask(fromStickyLine: index)
        })
        .onHover { model.sticky.offerHovered = $0 }
    }
}

/// The still renderer can't draw AppKit text: the same lines in the same type, with the offer on its line.
private struct StandIn: View {
    let lines: [String]
    let offer: Int?
    let model: PanelModel
    /// The Make task column, kept clear on today's note; none on an earlier day.
    var reserve: CGFloat = 0
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(verbatim: line.isEmpty ? " " : line)
                    .type(.note, role: .content)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .padding(.trailing, reserve)
                    .frame(maxWidth: .infinity, minHeight: StickyNote.lineHeight, maxHeight: StickyNote.lineHeight, alignment: .leading)
                    .overlay(alignment: .trailing) {
                        if index == offer { MakeTaskButton(model: model, index: index) }
                    }
            }
        }
        .frame(height: min(StickyNote.maxHeight, CGFloat(max(1, lines.count)) * StickyNote.lineHeight), alignment: .top)
        .clipped()
    }
}

// MARK: - The working card's sticky

/// Under the working card's title: its sticky in small quiet words, editable in place with a click. Nothing at all when it has none,
/// unless he has just asked for one with the card's Note button. Written only on Return or when focus leaves (CONTRACT: one task_logs
/// row, action 'sticky'). Never changes the task.
struct TaskStickyLine: View {
    /// The card's task, or nil when this row isn't the working card (or it has just been ticked).
    let taskID: Int64?
    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        if let taskID {
            let words = model.taskSticky(taskID)
            let editing = model.sticky.editingTask == taskID
            if words != nil || editing {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "note.text")
                        .symbol(11, .regular)
                        .foregroundStyle(ink.secondary)
                        .accessibilityHidden(true)
                    if editing, !isSnapshot {
                        TaskStickyField(taskID: taskID, initial: words ?? "", model: model, ink: ink, font: theme.type.nsFont(.note, .regular, role: .content))
                    } else {
                        Button { model.beginTaskSticky(taskID) } label: {
                            Text(verbatim: words ?? "Where you left off")
                                .type(.note, role: .content)
                                .foregroundStyle(words == nil ? ink.secondary.opacity(0.7) : ink.secondary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressStyle())
                        .allowsWindowActivationEvents()
                        .help("Click to change it. Clear it to remove it.")
                    }
                }
                .padding(.trailing, 4)
                .padding(.top, -6)
                .padding(.bottom, 9)
                .transition(.opacity)
            }
        }
    }
}
