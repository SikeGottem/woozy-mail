// Pure keyboard routing while the panel holds key: what each key does given the field and cursor, and the hint line that says so.
import Foundation

public enum KeyCode {
    public static let returnKey: UInt16 = 36
    public static let keypadEnter: UInt16 = 76
    public static let escape: UInt16 = 53
    public static let delete: UInt16 = 51
    public static let forwardDelete: UInt16 = 117
    public static let up: UInt16 = 126
    public static let down: UInt16 = 125
    public static let space: UInt16 = 49
    public static let w: UInt16 = 13
    public static let z: UInt16 = 6
    public static let x: UInt16 = 7
    public static let c: UInt16 = 8
    public static let v: UInt16 = 9
    public static let a: UInt16 = 0
    public static let tab: UInt16 = 48
    public static let leftBracket: UInt16 = 33
    public static let rightBracket: UInt16 = 30
}

public struct KeyInput: Equatable, Sendable {
    public var code: UInt16
    public var command: Bool
    public var option: Bool
    public var isRepeat: Bool
    public var shift: Bool

    public init(code: UInt16, command: Bool = false, option: Bool = false, isRepeat: Bool = false, shift: Bool = false) {
        self.code = code
        self.command = command
        self.option = option
        self.isRepeat = isRepeat
        self.shift = shift
    }
}

public struct KeyContext: Equatable, Sendable {
    public var hasMarkedText: Bool
    public var fieldHasText: Bool
    public var hasCursor: Bool
    /// A task strip on show still has its Undo.
    public var hasLiveUndo: Bool

    public init(hasMarkedText: Bool = false, fieldHasText: Bool = false, hasCursor: Bool = false, hasLiveUndo: Bool = false) {
        self.hasMarkedText = hasMarkedText
        self.fieldHasText = fieldHasText
        self.hasCursor = hasCursor
        self.hasLiveUndo = hasLiveUndo
    }
}

public enum EditCommand: Equatable, Sendable { case cut, copy, paste, selectAll }

public enum KeyAction: Equatable, Sendable {
    /// Hand the event to the field editor untouched.
    case passThrough
    /// Swallow it, doing nothing.
    case swallow
    case leave
    case addFromReturn
    case addToToday
    case cursorUp
    case cursorDown
    case rowPrimary
    /// Command-Return on a row: the same as clicking its Start in Claude.
    case rowStart
    /// Command-Z with a strip on show: the same as clicking its Undo.
    case undoStrip
    case textUndo
    case edit(EditCommand)
    /// A typed character: drop the cursor and let the field have it.
    case typing
    /// Tab on a row: it becomes a subtask of the task row above it.
    case nestRow
    /// Shift-Tab on a row: it stops being a subtask.
    case unnestRow
    /// Shift-Return with words in the field: the line goes on the sticky note, as typed, instead of becoming a task.
    case addToSticky
    /// Command-Return in the sticky note: the caret's line becomes a task, if it looks like one.
    case stickyMakeTask
    /// Esc in the sticky note: back to the capture field. The note is already saved.
    case stickyDone
    /// Command-Shift-Z in a sticky.
    case textRedo
    /// Command-[ in the note: the day before that has a note, read-only.
    case stickyEarlier
    /// Command-] in the note: the next day with a note, or today's.
    case stickyLater
}

public func routeKey(_ key: KeyInput, _ context: KeyContext) -> KeyAction {
    // Input-method composition owns every key, including Return and Esc.
    if context.hasMarkedText { return .passThrough }
    if key.option && key.code == KeyCode.space { return .leave }
    if key.code == KeyCode.escape || (key.command && key.code == KeyCode.w) {
        return .leave
    }
    if key.code == KeyCode.returnKey || key.code == KeyCode.keypadEnter {
        if key.isRepeat { return .swallow }
        if context.fieldHasText { return key.command ? .addToToday : (key.shift ? .addToSticky : .addFromReturn) }
        if key.command { return context.hasCursor ? .rowStart : .swallow }
        return context.hasCursor ? .rowPrimary : .leave
    }
    // Tab belongs to the field while he's typing, and with no row chosen. Only on a chosen row does it nest (docs/TODO-PANEL.md, Subtasks).
    if key.code == KeyCode.tab, !key.command, !key.option, context.hasCursor, !context.fieldHasText {
        return key.shift ? .unnestRow : .nestRow
    }
    if key.command {
        switch key.code {
        // Text comes first, because that's what he's typing. Otherwise it presses the Undo on show, once per press, and with none there it does nothing.
        case KeyCode.z:
            if context.fieldHasText { return .textUndo }
            return context.hasLiveUndo && !key.isRepeat ? .undoStrip : .swallow
        case KeyCode.x: return .edit(.cut)
        case KeyCode.c: return .edit(.copy)
        case KeyCode.v: return .edit(.paste)
        case KeyCode.a: return .edit(.selectAll)
        default: return .passThrough
        }
    }
    if !context.fieldHasText {
        if key.code == KeyCode.up { return .cursorUp }
        if key.code == KeyCode.down { return .cursorDown }
    }
    if [KeyCode.up, KeyCode.down, KeyCode.delete, KeyCode.forwardDelete].contains(key.code) { return .passThrough }
    return .typing
}

/// Keys while one of the stickies has the keyboard. Typing is his: Return, arrows, Tab and Delete go to the text, and no panel shortcut
/// runs. The note (`singleLine` false) takes Esc as "back to Add a task" and Command-Return as Make task on the caret's line; a working
/// card's one-line sticky gets Return and Esc itself (commit and cancel). Option-Space still closes, and the edit commands still work.
public func routeStickyKey(_ key: KeyInput, hasMarkedText: Bool, singleLine: Bool) -> KeyAction {
    if hasMarkedText { return .passThrough }
    if key.option && key.code == KeyCode.space { return .leave }
    if key.command && key.code == KeyCode.w { return .leave }
    if key.code == KeyCode.escape { return singleLine ? .passThrough : .stickyDone }
    if key.code == KeyCode.returnKey || key.code == KeyCode.keypadEnter {
        if key.command { return singleLine || key.isRepeat ? .swallow : .stickyMakeTask }
        return .passThrough
    }
    if key.command, !key.option, !singleLine, !key.isRepeat {
        if key.code == KeyCode.leftBracket { return .stickyEarlier }
        if key.code == KeyCode.rightBracket { return .stickyLater }
    }
    if key.command {
        switch key.code {
        case KeyCode.z: return key.shift ? .textRedo : .textUndo
        case KeyCode.x: return .edit(.cut)
        case KeyCode.c: return .edit(.copy)
        case KeyCode.v: return .edit(.paste)
        case KeyCode.a: return .edit(.selectAll)
        default: return .passThrough
        }
    }
    return .passThrough
}

public enum CursorKind: Equatable, Sendable { case today, later, suggestion, missed, pick }

public enum HintContext: Equatable, Sendable {
    case empty
    case text
    /// Due on a later date, so it isn't for today.
    case textDueLater
    case rejected
    case cursor(CursorKind)
    /// Typing in the sticky note.
    case sticky
    /// Reading an earlier day's note.
    case stickyPast
    /// Typing a working card's own sticky.
    case taskSticky
}

/// Without the engine there is no Start in Claude, so the cursor hints leave out its shortcut.
public func hintText(_ context: HintContext, startsInClaude: Bool = true) -> String {
    let full = fullHintText(context)
    guard !startsInClaude else { return full }
    return full.replacingOccurrences(of: " \u{2318}\u{23CE} Start in Claude.", with: "")
}

private func fullHintText(_ context: HintContext) -> String {
    switch context {
    case .empty: return "Type to add a task. Esc to close."
    case .text: return "Return adds to Today. Shift-Return puts it on the sticky, as typed."
    case .textDueLater: return "Return adds to Later, as it isn\u{2019}t due today. Shift-Return puts it on the sticky, as typed."
    case .sticky: return "Saved as you type. \u{2318}\u{23CE} makes the line a task. \u{2318}[ for earlier days. Esc goes back."
    case .stickyPast: return "Read only. \u{2318}[ and \u{2318}] step through the days. Esc goes back."
    case .taskSticky: return "Return saves the note. Esc leaves it as it was."
    case .rejected: return "Option-Space to edit"
    case .cursor(.today): return "Return marks done. \u{2318}\u{23CE} Start in Claude."
    case .cursor(.later): return "Return moves it to Today. \u{2318}\u{23CE} Start in Claude."
    case .cursor(.suggestion): return "Return adds it to Later. \u{2318}\u{23CE} Start in Claude."
    case .cursor(.missed): return "Return finds a new time."
    case .cursor(.pick): return "Return adds it to Today. \u{2318}\u{23CE} Start in Claude."
    }
}

/// Moves the logical cursor through actionable rows. Up from the first row returns to the field (nil).
public func moveCursor<ID: Equatable>(_ current: ID?, in rows: [ID], down: Bool) -> ID? {
    guard !rows.isEmpty else { return nil }
    guard let current, let index = rows.firstIndex(of: current) else { return down ? rows.first : rows.last }
    if down { return rows[min(index + 1, rows.count - 1)] }
    return index == 0 ? nil : rows[index - 1]
}
