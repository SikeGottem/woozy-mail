// Applies routeKey's decisions to the model and field. Only runs while the panel holds key, so a click-opened panel hears nothing.
import AppKit
import WoozyTodoCore

@MainActor
final class KeyRouter {
    private let model: PanelModel
    private let leave: () -> Void
    private unowned let panel: NSPanel

    init(model: PanelModel, panel: NSPanel, leave: @escaping () -> Void) {
        self.model = model
        self.panel = panel
        self.leave = leave
    }

    private var editor: NSTextView? { panel.firstResponder as? NSTextView }

    func handle(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags
        // Command-comma opens Settings from the open panel, as it does in any Mac app.
        if flags.contains(.command), !flags.contains(.option), event.keyCode == 43 {
            if !event.isARepeat { model.requestSettings?() }
            return true
        }
        let key = KeyInput(code: event.keyCode, command: flags.contains(.command), option: flags.contains(.option), isRepeat: event.isARepeat,
                           shift: flags.contains(.shift))
        // Typing on a sticky is his: no panel shortcut runs, and Return, arrows and Tab go to the text.
        if let editor, editor is StickyTextView || (editor.delegate as AnyObject) is TaskStickyTextField {
            return apply(routeStickyKey(key, hasMarkedText: editor.hasMarkedText(), singleLine: !(editor is StickyTextView)), event)
        }
        let context = KeyContext(hasMarkedText: editor?.hasMarkedText() ?? false,
                                 fieldHasText: !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                 hasCursor: model.cursor != nil,
                                 hasLiveUndo: model.hasLiveUndo)
        return apply(routeKey(key, context), event)
    }

    private func apply(_ action: KeyAction, _ event: NSEvent) -> Bool {
        switch action {
        case .passThrough:
            return false
        case .swallow:
            return true
        case .leave:
            leave()
            return true
        case .addFromReturn:
            model.submitFromReturn()
            return true
        case .addToToday:
            model.submitCapture(toToday: true)
            return true
        case .cursorUp:
            model.cursor = moveCursor(model.cursor, in: model.actionableRows, down: false)
            return true
        case .cursorDown:
            model.cursor = moveCursor(model.cursor, in: model.actionableRows, down: true)
            return true
        case .rowPrimary:
            primary()
            return true
        case .rowStart:
            model.startFromCursor()
            return true
        case .undoStrip:
            model.undoLatestStrip()
            return true
        case .textUndo:
            return NSApp.sendAction(Selector(("undo:")), to: nil, from: panel)
        case .edit(let command):
            let selector: Selector
            switch command {
            case .cut: selector = #selector(NSText.cut(_:))
            case .copy: selector = #selector(NSText.copy(_:))
            case .paste: selector = #selector(NSText.paste(_:))
            case .selectAll: selector = #selector(NSText.selectAll(_:))
            }
            return NSApp.sendAction(selector, to: nil, from: panel)
        case .typing:
            if model.cursor != nil { model.cursor = nil }
            return false
        case .nestRow:
            if !event.isARepeat { model.nestCursorUnderAbove() }
            return true
        case .unnestRow:
            if !event.isARepeat { model.unnestCursor() }
            return true
        case .addToSticky:
            model.submitToSticky()
            return true
        case .stickyMakeTask:
            if let line = model.sticky.caretLine { model.makeTask(fromStickyLine: line) }
            return true
        case .stickyDone:
            model.sticky.save()
            panel.makeFirstResponder(CaptureFieldBox.shared.field)
            return true
        case .textRedo:
            return NSApp.sendAction(Selector(("redo:")), to: nil, from: panel)
        case .stickyEarlier:
            model.sticky.step(back: true)
            return true
        case .stickyLater:
            model.sticky.step(back: false)
            return true
        }
    }

    private func primary() {
        switch model.cursor {
        case .today(let id)?:
            if let row = model.content.today.first(where: { $0.id == id }) { model.complete(row) }
        case .later(let id)?:
            if let task = model.content.later.first(where: { $0.id == id }) { model.moveLaterToToday(task) }
        case .suggestion(let id)?:
            if let suggestion = model.content.suggestions.first(where: { $0.id == id }) { model.accept(suggestion, toToday: false) }
        case .pick(let key)?:
            if let pick = model.content.picks.first(where: { $0.id == key }) { model.addPick(pick) }
        case .missed?:
            let cards = model.displayAttention
            if cards.indices.contains(model.attentionIndex) { model.findNewTime(cards[model.attentionIndex]) }
        default:
            break
        }
    }
}
