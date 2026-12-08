// The AppKit editors behind the two stickies: a scrolling multi-line text view for the note, and a one-line field for a working card's sticky. Both can take the panel's keyboard on a click.
import AppKit
import SwiftUI
import WoozyTodoCore

/// The note's text view. It takes key on a click like the capture field, reports the line under the pointer, and the key router knows
/// it by its class, so typing here never runs a panel shortcut.
final class StickyTextView: NSTextView {
    var onFocus: ((Bool) -> Void)?
    var onHoverLine: ((Int?) -> Void)?
    /// Room kept clear at the trailing edge for the Make task button, so it never covers his words. The view itself spans it, so the
    /// pointer stays "on the line" while it moves onto the button.
    var trailingReserve: CGFloat = 0 {
        didSet { if oldValue != trailingReserve { fitContainer() } }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitContainer()
    }

    private func fitContainer() {
        guard let container = textContainer else { return }
        let width = max(40, bounds.width - trailingReserve)
        if abs(container.size.width - width) > 0.5 { container.size = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude) }
    }

    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { onFocus?(true) }
        return took
    }

    override func resignFirstResponder() -> Bool {
        let gave = super.resignFirstResponder()
        if gave { onFocus?(false) }
        return gave
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["sticky"] != nil { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["sticky": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onHoverLine?(line(at: convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverLine?(nil)
    }

    /// The paragraph (line of the file) at a point, or nil past the last one's words.
    func line(at point: NSPoint) -> Int? {
        guard let layout = layoutManager, let container = textContainer else { return nil }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let used = layout.usedRect(for: container)
        guard inContainer.y >= 0, inContainer.y <= used.maxY + 2 else { return nil }
        let glyph = layout.glyphIndex(for: inContainer, in: container)
        let character = layout.characterIndexForGlyph(at: glyph)
        return Self.lineIndex(of: min(character, (string as NSString).length), in: string)
    }

    /// Which line (split on "\n") a UTF-16 offset falls in.
    static func lineIndex(of offset: Int, in text: String) -> Int {
        let ns = text as NSString
        var count = 0
        var index = 0
        while index < min(offset, ns.length) {
            if ns.character(at: index) == 10 { count += 1 }
            index += 1
        }
        return count
    }

    /// Each line's band in this view's coordinates (flipped), one per "\n"-separated line, from the layout manager. A wrapped line's band
    /// covers all its rows; an empty line still has its own.
    func lineRects() -> [CGRect] {
        guard let layout = layoutManager, let container = textContainer else { return [] }
        layout.ensureLayout(for: container)
        let ns = string as NSString
        let width = container.size.width
        let fallbackHeight = layout.defaultLineHeight(for: font ?? .systemFont(ofSize: 13))
        var rects: [CGRect] = []
        var location = 0
        while location < ns.length {
            let range = ns.lineRange(for: NSRange(location: location, length: 0))
            guard range.length > 0 else { break }
            let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let box = layout.boundingRect(forGlyphRange: glyphs, in: container)
            rects.append(CGRect(x: 0, y: box.minY, width: width, height: max(box.height, fallbackHeight)))
            location = NSMaxRange(range)
        }
        if ns.length == 0 || ns.character(at: ns.length - 1) == 10 {
            let extra = layout.extraLineFragmentRect
            rects.append(extra.isEmpty ? CGRect(x: 0, y: rects.last?.maxY ?? 0, width: width, height: fallbackHeight)
                                       : CGRect(x: 0, y: extra.minY, width: width, height: extra.height))
        }
        return rects.map { $0.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y) }
    }
}

/// The note's editor: an NSScrollView holding a `StickyTextView`, sized by SwiftUI, scrolling inside itself past `StickyNote.maxHeight`.
struct StickyEditor: NSViewRepresentable {
    let sticky: StickyNote
    let ink: Ink
    let theme: Theme
    let font: NSFont
    /// The lines that look like tasks, for VoiceOver's Make task actions.
    var taskLines: [StickyTaskLine] = []
    var trailingReserve: CGFloat = 0
    let makeTask: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(sticky: sticky) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .noBorder
        scroll.verticalScrollElasticity = .none
        let text = StickyTextView()
        text.isRichText = false
        text.importsGraphics = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.textContainerInset = NSSize(width: 0, height: 0)
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.string = sticky.shownDay == nil ? sticky.text : sticky.pastText
        context.coordinator.shownKey = Self.key(sticky)
        text.delegate = context.coordinator
        text.onFocus = { [weak sticky, weak coordinator = context.coordinator] focused in
            guard let sticky else { return }
            if focused {
                sticky.focus = .note
                coordinator?.reportCaret()
            } else {
                if sticky.focus == .note { sticky.focus = nil }
                sticky.focusLeft()
            }
        }
        text.onHoverLine = { [weak sticky] line in
            guard let sticky, sticky.hoverLine != line else { return }
            sticky.hoverLine = line
        }
        scroll.documentView = text
        scroll.contentView.postsBoundsChangedNotifications = true
        context.coordinator.text = text
        context.coordinator.makeTask = makeTask
        context.coordinator.observe(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? StickyTextView else { return }
        if text.font != font {
            text.font = font
            text.typingAttributes = [.font: font, .foregroundColor: ink.primaryNS]
        }
        text.trailingReserve = trailingReserve
        let color = ink.primaryNS
        if text.textColor != color { text.textColor = color }
        text.insertionPointColor = NSColor(ink.accent)
        // An earlier day is read-only: selectable words, no editing. The same view stays, so the keyboard stays with it as he steps.
        let past = sticky.shownDay
        if text.isEditable != (past == nil) { text.isEditable = past == nil }
        text.isSelectable = true
        if let past {
            text.setAccessibilityLabel("Note for \(StickyJournal.spokenLabel(past)), read only")
            text.setAccessibilityHelp("Command-[ and Command-] step through the days.")
        } else {
            text.setAccessibilityLabel("Today\u{2019}s note")
            text.setAccessibilityHelp("Saved as you type. Command-Return makes the line a task. Command-[ for earlier days.")
        }
        // Another day's words (stepping, or the day rolling over): swapped whole, with nothing for Undo to take back across days.
        let key = Self.key(sticky)
        if key != context.coordinator.shownKey {
            context.coordinator.shownKey = key
            text.string = past == nil ? sticky.text : sticky.pastText
            text.undoManager?.removeAllActions(withTarget: text.textStorage as Any)
            text.setSelectedRange(NSRange(location: 0, length: 0))
        } else if past != nil {
            if text.string != sticky.pastText { text.string = sticky.pastText }
        } else if text.string != sticky.text, !text.hasMarkedText(), let change = StickyMerge.replacement(from: text.string, to: sticky.text) {
            // Words that changed under the editor (Shift-Return, Make task, an outside write): only the part that differs is replaced,
            // so the caret stays on his words and Undo still has his typing.
            let selection = text.selectedRange()
            let range = NSRange(location: change.location, length: change.length)
            if text.shouldChangeText(in: range, replacementString: change.text) {
                text.textStorage?.replaceCharacters(in: range, with: NSAttributedString(string: change.text, attributes: [.font: font, .foregroundColor: color]))
                text.didChangeText()
            } else {
                text.string = sticky.text
            }
            let delta = (change.text as NSString).length - change.length
            let caret = selection.location >= range.location + range.length ? selection.location + delta : min(selection.location, (text.string as NSString).length)
            text.setSelectedRange(NSRange(location: max(0, caret), length: 0))
        }
        context.coordinator.makeTask = makeTask
        context.coordinator.updateAccessibility(lines: past == nil ? taskLines : [])
        DispatchQueue.main.async { context.coordinator.measure() }
    }

    /// Which note the view holds: an earlier day, or today's editing day.
    static func key(_ sticky: StickyNote) -> String { sticky.shownDay.map { "past:" + $0 } ?? "today:" + sticky.editingDay }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let sticky: StickyNote
        weak var text: StickyTextView?
        var shownKey = ""
        private var observers: [NSObjectProtocol] = []
        private var actionsFor: [StickyTaskLine] = []

        init(sticky: StickyNote) { self.sticky = sticky }

        func observe(_ scroll: NSScrollView) {
            observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.measure() }
            })
        }

        func textDidChange(_ notification: Notification) {
            guard let text, sticky.shownDay == nil else { return }
            sticky.edited(text.string)
            measure()
            reportCaret()
        }

        func textViewDidChangeSelection(_ notification: Notification) { reportCaret() }

        func reportCaret() {
            guard let text else { return }
            let line = StickyTextView.lineIndex(of: text.selectedRange().location, in: text.string)
            if sticky.caretLine != line { sticky.caretLine = line }
        }

        /// Line frames in the visible area, and the text's height, for the SwiftUI side. Set only when they change.
        func measure() {
            guard let text, let clip = text.enclosingScrollView?.contentView else { return }
            let top = clip.bounds.minY
            let frames = text.lineRects().map { $0.offsetBy(dx: 0, dy: -top) }
            if frames != sticky.lineFrames { sticky.lineFrames = frames }
            let used = text.layoutManager.flatMap { layout in text.textContainer.map { layout.usedRect(for: $0).height } } ?? 0
            let height = ceil(max(used, StickyNote.lineHeight))
            if abs(height - sticky.contentHeight) > 0.5 { sticky.contentHeight = height }
        }

        /// VoiceOver: one "Make task" action per line that looks like a task.
        func updateAccessibility(lines: [StickyTaskLine]) {
            guard let text, lines != actionsFor else { return }
            actionsFor = lines
            text.setAccessibilityCustomActions(lines.map { line in
                NSAccessibilityCustomAction(name: "Make task: \(line.words)") { [weak self] in
                    guard let self else { return false }
                    self.makeTask?(line.index)
                    return true
                }
            })
        }

        var makeTask: ((Int) -> Void)?
    }
}

// MARK: - A working card's sticky

/// The one-line field for a working card's sticky. The key router knows it by its class (through the field editor's delegate).
final class TaskStickyTextField: NSTextField {
    override var needsPanelToBecomeKey: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct TaskStickyField: NSViewRepresentable {
    let taskID: Int64
    let initial: String
    let model: PanelModel
    let ink: Ink
    let font: NSFont

    func makeCoordinator() -> Coordinator { Coordinator(taskID: taskID, model: model, initial: initial) }

    func makeNSView(context: Context) -> TaskStickyTextField {
        let field = TaskStickyTextField(string: initial)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 2
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.allowsEditingTextAttributes = false
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("Note on this task")
        field.delegate = context.coordinator
        context.coordinator.field = field
        // Opened by a click on Note or on the words: the caret goes straight in.
        DispatchQueue.main.async {
            guard let window = field.window, model.sticky.editingTask == taskID else { return }
            window.makeKey()
            window.makeFirstResponder(field)
            field.currentEditor()?.selectAll(nil)
        }
        return field
    }

    func updateNSView(_ field: TaskStickyTextField, context: Context) {
        field.font = font
        field.textColor = ink.primaryNS
        let placeholder = NSAttributedString(string: "Where you left off", attributes: [.foregroundColor: ink.secondaryNS, .font: font])
        if field.placeholderAttributedString != placeholder { field.placeholderAttributedString = placeholder }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TaskStickyTextField, context: Context) -> CGSize? {
        let width = proposal.width ?? 240
        let measured = nsView.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 200)).height ?? 18
        return CGSize(width: width, height: min(max(18, ceil(measured)), 40))
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let taskID: Int64
        let model: PanelModel
        let initial: String
        weak var field: TaskStickyTextField?
        private var cancelled = false

        init(taskID: Int64, model: PanelModel, initial: String) {
            self.taskID = taskID
            self.model = model
            self.initial = initial
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            cancelled = false
            model.sticky.focus = .task(taskID)
            model.sticky.editingTask = taskID
        }

        /// Focus leaving commits, unless Esc asked to leave it as it was.
        func controlTextDidEndEditing(_ notification: Notification) {
            if model.sticky.focus == .task(taskID) { model.sticky.focus = nil }
            if cancelled {
                cancelled = false
                if model.sticky.editingTask == taskID { model.sticky.editingTask = nil }
                return
            }
            model.commitTaskSticky(taskID, field?.stringValue ?? "")
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Return commits; the keyboard goes back to Add a task.
                control.window?.makeFirstResponder(CaptureFieldBox.shared.field)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                cancelled = true
                field?.stringValue = initial
                control.window?.makeFirstResponder(CaptureFieldBox.shared.field)
                return true
            default:
                return false
            }
        }
    }
}
