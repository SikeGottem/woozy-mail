// One row's share of the pointer, keyboard and drag state, observed on its own so a hover or cursor move re-renders only the rows it touches.
import Observation

/// Kept in step with `PanelModel.hoveredRow`, `cursor` and `rowDrag` by the model, which stays the one place they are decided.
@MainActor
@Observable
final class RowAttention {
    var hovered: Bool
    var inCursor: Bool
    /// A drag in hand would nest onto this row if let go now.
    var dropTarget: Bool
    /// This row is the one being dragged.
    var inHand: Bool

    init(hovered: Bool = false, inCursor: Bool = false, dropTarget: Bool = false, inHand: Bool = false) {
        self.hovered = hovered
        self.inCursor = inCursor
        self.dropTarget = dropTarget
        self.inHand = inHand
    }
}
