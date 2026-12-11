// The capture block riding the shape's bottom edge: an AppKit text field held by reference so focus is synchronous, its two add buttons, and a hint line.
import AppKit
import SwiftUI
import WoozyTodoCore

/// Takes key only because it's a text field; the rest of the panel never does.
final class CaptureTextField: NSTextField {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class CaptureFieldBox {
    static let shared = CaptureFieldBox()
    let field: CaptureTextField = {
        let field = CaptureTextField(string: "")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.isBezeled = false
        field.font = Theme.active.type.nsFont(.body, .regular, role: .content)
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 3
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.allowsEditingTextAttributes = false
        field.importsGraphics = false
        field.setAccessibilityLabel("Add a task")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }()
}

struct CaptureFieldView: NSViewRepresentable {
    let model: PanelModel
    let ink: Ink
    let theme: Theme

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> CaptureTextField {
        let field = CaptureFieldBox.shared.field
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: CaptureTextField, context: Context) {
        field.textColor = ink.primaryNS
        // The words he types are measured and drawn in the theme's body type, like a title.
        let font = theme.type.nsFont(.body, .regular, role: .content)
        if field.font != font {
            field.font = font
            field.invalidateIntrinsicContentSize()
        }
        let placeholder = NSAttributedString(string: model.captureFlying ? "" : "Add a task", attributes: [
            .foregroundColor: ink.secondaryNS, .font: font,
        ])
        if field.placeholderAttributedString != placeholder { field.placeholderAttributedString = placeholder }
        if field.stringValue != model.draft, field.currentEditor() == nil { field.stringValue = model.draft }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: CaptureTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        let measured = nsView.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 1000)).height ?? 22
        return CGSize(width: width, height: min(max(22, ceil(measured)), 66))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let model: PanelModel
        init(model: PanelModel) { self.model = model }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let editor = field.currentEditor() as? NSTextView
            // Pasted newlines become spaces. Composition is left alone.
            if editor?.hasMarkedText() != true, field.stringValue.contains(where: \.isNewline) {
                let selection = editor?.selectedRange()
                field.stringValue = field.stringValue.replacingOccurrences(of: "\r\n", with: " ")
                    .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
                if let selection { editor?.setSelectedRange(selection) }
            }
            model.draft = field.stringValue
            model.cursor = nil
            model.captureEdited()
            field.invalidateIntrinsicContentSize()
        }
    }
}

/// Plain stand-in for the snapshot renderer, which can't draw AppKit views.
private struct SnapshotField: View {
    let text: String
    /// A prompt line's caret, standing in for the field's own insertion point while it has focus (the real field draws its own).
    var caret = false
    @Environment(\.ink) private var ink

    var body: some View {
        if caret {
            HStack(spacing: 1) {
                Text(verbatim: text.isEmpty ? "Add a task" : text)
                    .type(.body)
                    .foregroundStyle(text.isEmpty ? ink.secondary : ink.primary)
                Rectangle().fill(ink.accent).frame(width: 2, height: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(verbatim: text.isEmpty ? "Add a task" : text)
                .type(.body)
                .foregroundStyle(text.isEmpty ? ink.secondary : ink.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct CaptureBlock: View {
    /// The block makes its room by riding up, and the field holds still as it does. A note waits for that, or its words would come up behind the field.
    static var noteArrives: Animation { Motion.contentIn.delay(Motion.stagger(0.14)) }

    let model: PanelModel
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let hasText = !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 4) {
            // Only what says the list on screen may be old. The rest of the fine print is at the foot of Everything else.
            if !model.listReadNotes.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(model.listReadNotes, id: \.self) { StatusNoteLine(note: $0, model: model) }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
                .transition(.opacity.animation(CaptureBlock.noteArrives))
            }
            if let message = model.captureMessage {
                Text(verbatim: message).type(.note, .medium).foregroundStyle(ink.amber)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                    .transition(.opacity.animation(CaptureBlock.noteArrives))
            }
            if let step = model.tutorialStep {
                TutorialCoach(model: model, step: step)
                    .transition(.opacity.animation(Motion.contentOut))
            }
            if theme.structure.captureForm == .promptLine {
                promptLine
            } else {
            HStack(alignment: .center, spacing: 8) {
                captureLead
                    .foregroundStyle(ink.accent)
                    .accessibilityHidden(true)
                Group {
                    if isSnapshot {
                        SnapshotField(text: model.draft)
                    } else {
                        CaptureFieldView(model: model, ink: ink, theme: theme)
                    }
                }
                .padding(.vertical, 13)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
            .background(RoundedRectangle(cornerRadius: theme.shape.fieldRadius, style: .continuous).fill(ink.wash))
            .overlay {
                RoundedRectangle(cornerRadius: theme.shape.fieldRadius, style: .continuous)
                    .strokeBorder(ink.accent, lineWidth: theme.shape.focusRing)
                    .animation(Motion.swap) { $0.opacity(model.isKey && model.sticky.focus == nil ? 1 : 0) }
            }
            .modifier(CoachHighlight(active: model.tutorialStep == .add || model.tutorialStep == .date,
                                     shape: RoundedRectangle(cornerRadius: 17, style: .continuous)))
            .modifier(ReportsField(active: model.captureAtTop, model: model))
            .offset(x: model.captureNudged && !Motion.reduce ? 4 : 0)
            }

            // Only once there's something to add, so an empty field has one thing on it. The filled one is what Return does.
            if hasText {
                DueLine(model: model)
                HStack(spacing: 8) {
                    if model.returnGoesToToday {
                        FilledButton(title: "Add to Today") { model.submitCapture(toToday: true) }
                        PlainButton(title: "Add to Later") { model.submitCapture(toToday: false) }
                    } else {
                        PlainButton(title: "Add to Today") { model.submitCapture(toToday: true) }
                        FilledButton(title: "Add to Later") { model.submitCapture(toToday: false) }
                    }
                }
                .padding(.top, 4)
                .transition(.opacity.animation(Motion.swap))
            }

            if model.isKey || model.captureRejected {
                HintLine(text: model.hint)
                    .padding(.top, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .frame(width: StageGeometry.panelWidth, alignment: .leading)
    }

    /// `CaptureForm.promptLine` (step 5): no field chrome. The prompt glyph in the tick's column and the words where titles start, flush
    /// with the rows; focus is an accent underline under the words.
    private var promptLine: some View {
        let trailingTick = theme.structure.tickSide == .trailing
        return HStack(alignment: .center, spacing: trailingTick ? 8 : 0) {
            promptGlyph
                .foregroundStyle(ink.accent)
                .frame(width: trailingTick ? nil : 44)
                .accessibilityHidden(true)
            Group {
                if isSnapshot {
                    SnapshotField(text: model.draft, caret: model.isKey)
                } else {
                    CaptureFieldView(model: model, ink: ink, theme: theme)
                }
            }
            .padding(.vertical, 7)
            .overlay(alignment: .bottom) {
                Rectangle().fill(ink.accent).frame(height: 1.5)
                    .animation(Motion.swap) { $0.opacity(model.isKey && model.sticky.focus == nil ? 1 : 0) }
            }
        }
        .frame(minHeight: StageGeometry.rowHeight)
        // The block is padded 12 from the panel's edges: the glyph's column lines up with the rows' tick column (10 to 54), or the
        // words with the titles at the gutter when the tick is at the trailing end.
        .padding(.leading, StageGeometry.structure.sidebarWidth + (trailingTick ? StageGeometry.gutter - 12 : -2))
        .padding(.trailing, StageGeometry.rowTextTrailing - 12)
        .modifier(CoachHighlight(active: model.tutorialStep == .add || model.tutorialStep == .date,
                                 shape: RoundedRectangle(cornerRadius: theme.shape.rowRadius, style: .continuous)))
        .modifier(ReportsField(active: true, model: model))
        .offset(x: model.captureNudged && !Motion.reduce ? 4 : 0)
    }

    /// The prompt line's glyph: the theme's prompt, or a chevron.
    @ViewBuilder private var promptGlyph: some View {
        if let prompt = theme.glyphs.capturePrompt {
            Text(verbatim: prompt).type(.body, .semibold, role: .chrome)
        } else {
            Text(verbatim: "\u{203A}").type(.title, .semibold, role: .chrome)
        }
    }

    /// The plus, or the theme's own prompt in its place.
    @ViewBuilder private var captureLead: some View {
        if let prompt = theme.glyphs.capturePrompt {
            Text(verbatim: prompt).type(.body, .semibold, role: .chrome)
        } else {
            Image(systemName: "plus").symbol(15, .semibold)
        }
    }
}

/// Tells the model where the field's words are, when the theme has moved the field (step 5), so a capture's flight starts there.
private struct ReportsField: ViewModifier {
    let active: Bool
    let model: PanelModel

    func body(content: Content) -> some View {
        if active {
            content.onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("surface")) }, action: { model.captureFieldFrame = $0 })
        } else {
            content
        }
    }
}

/// What the text means before it's saved, and the way to keep it as typed. Its height is held whether it has words or not, so a date appearing moves nothing.
private struct DueLine: View {
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if let due = model.draftDueLine {
                Text(verbatim: due).type(.note, .medium).foregroundStyle(ink.primary).lineLimit(1)
                RowAction(title: "Keep as typed") { model.keepDraftAsTyped() }
                    .help("Saves the words exactly as typed, with no date.")
            } else if model.draftDateIsKeptOff {
                Text(verbatim: "No date. Saving as typed.").type(.note).foregroundStyle(ink.secondary).lineLimit(1)
                RowAction(title: "Use the date") { model.useDraftDate() }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
    }

    private static let height: CGFloat = 18
}

/// One fact and one remedy. When the remedy is a command, a click on the note copies it.
struct StatusNoteLine: View {
    let note: StatusNote
    let model: PanelModel
    @Environment(\.ink) private var ink

    var body: some View {
        if let command = note.copies {
            let copied = model.copiedNote == note.text
            Button { model.copyCommand(of: note) } label: {
                Text(verbatim: note.text).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                    .opacity(copied ? 0 : 1)
                    .overlay(alignment: .topLeading) {
                        if copied { Text(verbatim: "Copied. Paste it in Terminal.").type(.note).foregroundStyle(ink.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .allowsWindowActivationEvents()
            .help("Click to copy \(command)")
            .accessibilityHint("Copies \(command)")
        } else {
            Text(verbatim: note.text).type(.note).foregroundStyle(ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The animation is scoped to this line, so a hint change can't take over the capture row's ride along the bottom edge.
private struct HintLine: View {
    let text: String
    @Environment(\.ink) private var ink

    var body: some View {
        ZStack(alignment: .leading) {
            Text(verbatim: text)
                .type(.note)
                .foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .id(text)
                .transition(.textSwap)
        }
        .padding(.horizontal, 8)
        .animation(Motion.swap, value: text)
    }
}

/// Always mounted and outside any scroll. Its position is the shape's own animated value, so it rides the bottom edge:
/// in a top-anchored pose the caret travels down with the growing shape, and in a bottom-anchored pose it doesn't move.
struct CaptureLayer<Content: View>: View {
    let model: PanelModel
    let ride: CGFloat
    let content: Content

    init(model: PanelModel, ride: CGFloat, content: Content) {
        self.model = model
        self.ride = ride
        self.content = content
    }

    var body: some View {
        let shown = model.form == .panel
        content
            .frame(maxHeight: .infinity, alignment: .top)
            .offset(y: ride)
            .allowsHitTesting(shown)
            .accessibilityHidden(!shown)
    }
}

/// Stable capture content constructed outside the morph `Animatable` wrappers so per-frame `ride` updates don't re-diff it.
struct CaptureLayerBody: View {
    let model: PanelModel

    var body: some View {
        let shown = model.form == .panel
        CaptureStack(model: model)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { model.captureHeight = $0 })
            // Scoped to the opacity alone: a plain .animation here would also take over the offset's geometry.
            // Under Reduce Motion the shape has already jumped to a pill, so the field goes at once rather than print over its title.
            .animation(shown ? captureEntry : (Motion.reduce ? nil : Motion.contentOut)) { $0.opacity(shown ? 1 : 0) }
    }

    private var captureEntry: Animation {
        let order = RevealOrder(bottom: model.anchor.isBottom, skip: model.skipStagger)
        return model.captureImmediate ? Motion.contentOut : Motion.revealIn.delay(Motion.stagger(order.capture))
    }
}

/// The capture block, and, when the theme puts the field directly under the heading (step 5), the heading above it: the two ride the
/// shape's top edge together, out of the list's scroll, and are measured together as `captureHeight`.
struct CaptureStack: View {
    let model: PanelModel
    @Environment(\.theme) private var theme

    var body: some View {
        if model.captureAtTop {
            let order = RevealOrder(bottom: model.anchor.isBottom, skip: model.skipStagger)
            VStack(alignment: .leading, spacing: 0) {
                NextUpBlock(model: model)
                    .modifier(Reveal(shown: model.form == .panel, delay: order.nextUp, towardAnchor: model.anchor.towardAnchorY, onPillLine: true))
                    .padding(.top, theme.structure.headingTop)
                    .padding(.bottom, 6)
                CaptureBlock(model: model)
            }
            .frame(width: StageGeometry.panelWidth, alignment: .leading)
        } else {
            CaptureBlock(model: model)
        }
    }
}
