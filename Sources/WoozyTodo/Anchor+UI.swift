// SwiftUI alignment and scale-origin for each anchored corner.
import SwiftUI
import WoozyTodoCore

extension StageAnchor {
    var alignment: Alignment {
        switch self {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    var unitPoint: UnitPoint {
        switch self {
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        }
    }

    /// Direction, in SwiftUI y, that points from growing content back toward the anchored edge.
    var towardAnchorY: CGFloat { isBottom ? 1 : -1 }
}
