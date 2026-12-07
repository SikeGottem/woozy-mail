// Decides whether an Undo may run once the write it follows has settled, so one failed write can't swallow a later, real Undo.
public struct UndoLedger<ID: Hashable> {
    private var requested: Set<ID> = []
    private var failedUnderUndo: Set<ID> = []

    public init() {}

    /// A new write on this row starts clean, whatever an older one left behind.
    public mutating func writeStarted(_ id: ID) {
        requested.remove(id)
        failedUnderUndo.remove(id)
    }

    public mutating func undoRequested(_ id: ID) {
        requested.insert(id)
    }

    /// Only remembered while an Undo is waiting on this write. With none waiting there's nothing for it to cancel.
    public mutating func writeFailed(_ id: ID) {
        if requested.contains(id) { failedUnderUndo.insert(id) }
    }

    /// Called once, after the prior write has settled. False means that write never happened, so there's nothing to reverse.
    public mutating func takeUndo(_ id: ID) -> Bool {
        requested.remove(id)
        return failedUnderUndo.remove(id) == nil
    }
}
