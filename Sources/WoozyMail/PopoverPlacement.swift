// Shared geometry and motion helpers for floating menus and cards: smart edge-flipping, viewport clamping, max-height capping, and click-outside dismissal.
import SwiftUI

/// Pure viewport-safe placement for floating menus (Snooze, Follow-up, Send later) and event cards.
enum PopoverPlacement {
    /// Which side of the anchor the floating view sits on, used to orient its entrance motion from the trigger.
    enum Edge: Equatable, Sendable {
        case below, above, trailing, leading
    }

    struct Result: Equatable, Sendable {
        var origin: CGPoint
        var edge: Edge
        var maxHeight: CGFloat
    }

    /// Places a menu vertically relative to `anchor`: below it when it fits, else flips above it when more room exists above,
    /// always clamped safely inside `container` with `margin` and capped at `maxHeight`.
    static func vertical(
        anchor: CGRect,
        container: CGRect,
        size: CGSize,
        gap: CGFloat = Space.s,
        margin: CGFloat = Space.m,
        alignLeadingInset: CGFloat = Space.m
    ) -> Result {
        let minX = container.minX + margin
        let maxX = max(minX, container.maxX - margin - size.width)
        let x = max(minX, min(anchor.minX - alignLeadingInset, maxX))

        let roomBelow = (container.maxY - margin) - (anchor.maxY + gap)
        let roomAbove = (anchor.minY - gap) - (container.minY + margin)
        let maxHeight = max(140, container.height - margin * 2)

        let placedHeight = min(size.height, maxHeight)
        let edge: Edge
        let rawY: CGFloat
        if roomBelow >= placedHeight || roomBelow >= roomAbove {
            edge = .below
            rawY = anchor.maxY + gap
        } else {
            edge = .above
            rawY = anchor.minY - gap - placedHeight
        }
        let minY = container.minY + margin
        let maxY = max(minY, container.maxY - margin - placedHeight)
        let y = max(minY, min(rawY, maxY))
        return Result(origin: CGPoint(x: x, y: y), edge: edge, maxHeight: maxHeight)
    }

    /// Places a card beside `target` (trailing -> leading -> below -> above), never overlapping the container edges
    /// and returning both the chosen side and safe `maxHeight` so tall forms never clip their footer.
    static func beside(
        target: CGRect,
        container: CGRect,
        size: CGSize,
        gap: CGFloat = 8,
        margin: CGFloat = 12
    ) -> Result {
        let minX = container.minX + margin
        let maxX = max(minX, container.maxX - margin - size.width)
        let minY = container.minY + margin
        let maxHeight = max(200, container.height - margin * 2)
        let clampedHeight = min(size.height, maxHeight)
        let maxY = max(minY, container.maxY - margin - clampedHeight)

        let right = target.maxX + gap
        let left = target.minX - gap - size.width

        if right <= container.maxX - margin - size.width {
            let y = max(minY, min(target.minY, maxY))
            return Result(origin: CGPoint(x: max(minX, right), y: y), edge: .trailing, maxHeight: maxHeight)
        }
        if left >= minX {
            let y = max(minY, min(target.minY, maxY))
            return Result(origin: CGPoint(x: min(maxX, left), y: y), edge: .leading, maxHeight: maxHeight)
        }

        // Neither side fits cleanly (Day view, middle of 3 days, or narrow sheet): prefer below, then above, centred on target.
        let centredX = max(minX, min(target.midX - size.width / 2, maxX))
        let belowY = target.maxY + gap
        if belowY <= maxY {
            return Result(origin: CGPoint(x: centredX, y: max(minY, belowY)), edge: .below, maxHeight: maxHeight)
        }
        let aboveY = target.minY - gap - clampedHeight
        if aboveY >= minY {
            return Result(origin: CGPoint(x: centredX, y: min(maxY, aboveY)), edge: .above, maxHeight: maxHeight)
        }
        // Fallback: hold against the trailing edge so the event's leading title stays readable.
        let fallbackY = max(minY, min(target.minY, maxY))
        return Result(origin: CGPoint(x: maxX, y: fallbackY), edge: .trailing, maxHeight: maxHeight)
    }
}

/// Click-outside dismissal scrim + smart auto-flipping placement + directional spring entrance for floating menus.
struct FloatingMenuHost<MenuContent: View>: View {
    var anchor: CGRect
    var container: CGSize
    var width: CGFloat
    var initialHeight: CGFloat = 240
    var gap: CGFloat = Space.s
    var margin: CGFloat = Space.m
    var alignLeadingInset: CGFloat = Space.m
    var dismiss: () -> Void
    @ViewBuilder var content: () -> MenuContent

    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var measuredHeight: CGFloat = 0

    var body: some View {
        let height = measuredHeight > 0 ? measuredHeight : initialHeight
        let placed = PopoverPlacement.vertical(
            anchor: anchor,
            container: CGRect(origin: .zero, size: container),
            size: CGSize(width: width, height: height),
            gap: gap,
            margin: margin,
            alignLeadingInset: alignLeadingInset
        )
        ZStack(alignment: .topLeading) {
            if !isSnapshot {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: dismiss)
                    .accessibilityHidden(true)
            }
            content()
                .frame(maxHeight: placed.maxHeight, alignment: .top)
                // As tall as its words, not as the window: its height decides whether it opens under or over its button.
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { newHeight in
                    if abs(newHeight - measuredHeight) > 0.5 { measuredHeight = newHeight }
                }
                .offset(x: placed.origin.x, y: placed.origin.y)
                .animation(Moves.snappy(reduce: reduceMotion), value: placed.origin)
                .transition(Moves.popover(reduce: reduceMotion, from: placed.edge))
        }
    }
}

/// Keeps a floating card or popover tightly hugged to its natural height, and only engages vertical scrolling when content
/// actually exceeds `maxHeight - inset`. Avoids `ScrollView` inflating short cards/popovers to fill the window.
struct AdaptiveCardBody<Content: View>: View {
    var maxHeight: CGFloat?
    var inset: CGFloat = Space.l * 2
    var showsIndicators: Bool = true
    @ViewBuilder var content: () -> Content

    @Environment(\.isSnapshot) private var isSnapshot
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let limit = maxHeight.map { max(140, $0 - inset) }
        if let limit, !isSnapshot, contentHeight > limit + 1 {
            ScrollView(.vertical) {
                measuredContent
            }
            .scrollIndicators(showsIndicators ? .automatic : .hidden)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: limit, alignment: .top)
        } else {
            measuredContent
        }
    }

    private var measuredContent: some View {
        content()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(height - contentHeight) > 0.5 { contentHeight = height }
            }
    }
}
