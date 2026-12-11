// Pure geometry of the fixed transparent stage: anchored corners, stage frame, panel height limit, quadrants, snap targets.
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ucrt)
import ucrt
#endif
import Foundation

public enum StageAnchor: String, Sendable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    public var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
    public var isRight: Bool { self == .topRight || self == .bottomRight }
}

/// All rects here are in AppKit screen coordinates, with y growing upward.
public enum StageGeometry {
    public static let panelWidth: CGFloat = 400
    public static let sideMargin: CGFloat = 48
    public static let topMargin: CGFloat = 48
    public static let bottomMargin: CGFloat = 72
    public static let stageWidth: CGFloat = panelWidth + 2 * sideMargin
    public static let pillHeight: CGFloat = 44
    public static let pillMinWidth: CGFloat = 160
    public static let pillMaxWidth: CGFloat = 360
    public static let edgeInset: CGFloat = 12
    public static let snapDistance: CGFloat = 32
    public static let absoluteMaxPanelHeight: CGFloat = 880
    public static let projectionSeconds: CGFloat = 0.12
    public static let pillPadding: CGFloat = 18
    /// The vertical rhythm and side margins a theme may set: row height, the working card, the tick, group headers, the gutter and the
    /// gaps between groups and blocks. The defaults are the panel's own, so a theme that sets none of them lays out exactly as before.
    /// The app keeps `rhythm` equal to the current theme's (it is set with `Theme.active`), and everything below reads it, so the
    /// measuring code, the fit rule, frames and the views all see one set of numbers. Main-thread state, like `Theme.active`.
    public struct Rhythm: Equatable, Hashable, Sendable {
        /// One task, one line. At least 28, so a row's tick and buttons stay comfortably clickable.
        public var rowHeight: CGFloat = 34
        /// The card for the task being worked on. At least the row height.
        public var cardHeight: CGFloat = 48
        /// The tick mark, in its 44 pt column.
        public var tickSize: CGFloat = 18
        /// A group's label, rule and count.
        public var groupHeaderHeight: CGFloat = 30
        /// The panel's side margin.
        public var gutter: CGFloat = 20
        /// Between one group and the next (Today, Suggested and each group of Everything else).
        public var groupGap: CGFloat = 10
        /// Between the panel's big blocks: the heading, approvals, Today.
        public var blockGap: CGFloat = 16

        public init(rowHeight: CGFloat = 34, cardHeight: CGFloat = 48, tickSize: CGFloat = 18, groupHeaderHeight: CGFloat = 30,
                    gutter: CGFloat = 20, groupGap: CGFloat = 10, blockGap: CGFloat = 16) {
            self.rowHeight = rowHeight
            self.cardHeight = cardHeight
            self.tickSize = tickSize
            self.groupHeaderHeight = groupHeaderHeight
            self.gutter = gutter
            self.groupGap = groupGap
            self.blockGap = blockGap
        }

        public static let standard = Rhythm()

        /// Inside sane bounds, whatever a theme asks for: rows 28 to 56, the card at least a row and at most 80, ticks 12 to 26, headers
        /// 22 to 48, gutter 12 to 32, gaps 0 to 32.
        public var clamped: Rhythm {
            var r = self
            r.rowHeight = min(56, max(28, rowHeight))
            r.cardHeight = min(80, max(r.rowHeight, cardHeight))
            r.tickSize = min(26, max(12, tickSize))
            r.groupHeaderHeight = min(48, max(22, groupHeaderHeight))
            r.gutter = min(32, max(12, gutter))
            r.groupGap = min(32, max(0, groupGap))
            r.blockGap = min(32, max(0, blockGap))
            return r
        }
    }

    nonisolated(unsafe) public static var rhythm = Rhythm.standard

    /// The panel's skeleton, as far as measuring needs it (step 5): which side the tick column is on, a leading column for group labels,
    /// and the numbers the fit rule adds for a theme's heading, row and group structure. The defaults are the panel's own skeleton, so
    /// a theme that sets no structure measures exactly as before. The app keeps it equal to the current theme's (set with `Theme.active`).
    public struct Structure: Equatable, Sendable {
        /// The tick's 44 pt column is at the row's trailing end: words start at the gutter and stop before the column.
        public var tickTrailing = false
        /// The width of the leading column group labels sit in, beside their rows. 0 is labels above their rows.
        public var sidebarWidth: CGFloat = 0
        /// For the fit rule: the list's top before the heading's lines (its top padding and the heading's own line), each line under it,
        /// and whether the gap after the heading is in the list at all (no when the heading sits with the capture field).
        public var headingBase: CGFloat = 44
        public var headingLine: CGFloat = 19
        public var headingInList = true
        /// For the fit rule: room between rows (cards, notes), under each row whose date has a line of its own, and around each group.
        public var rowGap: CGFloat = 0
        public var datedRowExtra: CGFloat = 0
        public var groupExtra: CGFloat = 0

        public init(tickTrailing: Bool = false, sidebarWidth: CGFloat = 0, headingBase: CGFloat = 44, headingLine: CGFloat = 19, headingInList: Bool = true,
                    rowGap: CGFloat = 0, datedRowExtra: CGFloat = 0, groupExtra: CGFloat = 0) {
            self.tickTrailing = tickTrailing
            self.sidebarWidth = sidebarWidth
            self.headingBase = headingBase
            self.headingLine = headingLine
            self.headingInList = headingInList
            self.rowGap = rowGap
            self.datedRowExtra = datedRowExtra
            self.groupExtra = groupExtra
        }

        public static let standard = Structure()
    }

    nonisolated(unsafe) public static var structure = Structure.standard

    /// The panel's side margin, and so where a line of plain words starts and stops.
    public static var gutter: CGFloat { rhythm.gutter }
    /// Where a row's words start in Everything else, which has no ring beside them.
    public static var childLeading: CGFloat { gutter }
    /// Where a Today or Suggested row's words start, beside a ring or a plus: the row's 10 pt inset and the tick's 44 pt column. With the
    /// tick column at the trailing end (step 5), at the gutter.
    public static var rowTextLeading: CGFloat { structure.tickTrailing ? gutter : 54 }
    /// Where a row's words stop: the gutter, or the tick's column and its 10 pt inset when the tick is at the trailing end.
    public static var rowTextTrailing: CGFloat { structure.tickTrailing ? 54 : gutter }
    /// One task, one line.
    public static var rowHeight: CGFloat { rhythm.rowHeight }
    /// From a row's top edge to the top of its title's words: 6 in a 34 pt row, and centred the same way in any other.
    public static var rowTitleInset: CGFloat { 6 + (rowHeight - 34) / 2 }
    /// The tick mark, in its 44 pt column.
    public static var tickSize: CGFloat { rhythm.tickSize }
    /// The card for the task being worked on.
    public static var cardHeight: CGFloat { rhythm.cardHeight }
    /// A group's label, rule and count.
    public static var groupHeaderHeight: CGFloat { rhythm.groupHeaderHeight }
    public static var groupGap: CGFloat { rhythm.groupGap }
    public static var blockGap: CGFloat { rhythm.blockGap }

    public static func clampPillWidth(_ width: CGFloat) -> CGFloat { min(pillMaxWidth, max(pillMinWidth, ceil(width))) }

    /// min(880, room from the anchored edge to the far edge of the visible frame, minus 12).
    public static func maxPanelHeight(corner: CGPoint, anchor: StageAnchor, visible: CGRect) -> CGFloat {
        let room = anchor.isBottom ? visible.maxY - corner.y : corner.y - visible.minY
        return max(pillHeight, min(absoluteMaxPanelHeight, room - edgeInset))
    }

    public static func stageSize(maxPanelHeight: CGFloat) -> CGSize {
        CGSize(width: stageWidth, height: maxPanelHeight + topMargin + bottomMargin)
    }

    public static func stageOrigin(corner: CGPoint, anchor: StageAnchor, stage: CGSize) -> CGPoint {
        let x = anchor.isRight ? corner.x + sideMargin - stage.width : corner.x - sideMargin
        let y = anchor.isBottom ? corner.y - bottomMargin : corner.y + topMargin - stage.height
        return CGPoint(x: x, y: y)
    }

    public static func corner(stageOrigin origin: CGPoint, anchor: StageAnchor, stage: CGSize) -> CGPoint {
        let x = anchor.isRight ? origin.x - sideMargin + stage.width : origin.x + sideMargin
        let y = anchor.isBottom ? origin.y + bottomMargin : origin.y - topMargin + stage.height
        return CGPoint(x: x, y: y)
    }

    public static func shapeRect(corner: CGPoint, anchor: StageAnchor, size: CGSize) -> CGRect {
        CGRect(x: anchor.isRight ? corner.x - size.width : corner.x,
               y: anchor.isBottom ? corner.y : corner.y - size.height,
               width: size.width, height: size.height)
    }

    public static func cornerPoint(of rect: CGRect, anchor: StageAnchor) -> CGPoint {
        CGPoint(x: anchor.isRight ? rect.maxX : rect.minX, y: anchor.isBottom ? rect.minY : rect.maxY)
    }

    /// Four quadrants, read from the shape's centre: left of the midline anchors left, above it anchors the top.
    public static func anchor(forShape shape: CGRect, visible: CGRect) -> StageAnchor {
        let left = shape.midX < visible.midX
        let top = shape.midY >= visible.midY
        switch (top, left) {
        case (true, true): return .topLeft
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (false, false): return .bottomRight
        }
    }

    /// Where a released shape settles. The velocity projects the throw; within 32 pt of an edge it snaps to a 12 pt inset
    /// on that axis. Otherwise it stays where it was dropped, clamped inside the visible frame.
    public static func settle(shape: CGRect, velocity: CGVector, visible: CGRect) -> CGRect {
        var target = shape
        let projectedX = shape.minX + velocity.dx * projectionSeconds
        let projectedY = shape.minY + velocity.dy * projectionSeconds

        if projectedX - visible.minX < snapDistance {
            target.origin.x = visible.minX + edgeInset
        } else if visible.maxX - (projectedX + shape.width) < snapDistance {
            target.origin.x = visible.maxX - edgeInset - shape.width
        } else {
            target.origin.x = min(visible.maxX - shape.width, max(visible.minX, shape.minX))
        }
        if projectedY - visible.minY < snapDistance {
            target.origin.y = visible.minY + edgeInset
        } else if visible.maxY - (projectedY + shape.height) < snapDistance {
            target.origin.y = visible.maxY - edgeInset - shape.height
        } else {
            target.origin.y = min(visible.maxY - shape.height, max(visible.minY, shape.minY))
        }
        return target
    }

    /// Keeps a corner on the visible frame after a display change, with no animation.
    public static func reclamp(corner: CGPoint, anchor: StageAnchor, pill: CGSize, visible: CGRect) -> CGPoint {
        let rect = shapeRect(corner: corner, anchor: anchor, size: pill)
        var clamped = rect
        clamped.origin.x = min(visible.maxX - edgeInset - rect.width, max(visible.minX + edgeInset, rect.minX))
        clamped.origin.y = min(visible.maxY - edgeInset - rect.height, max(visible.minY + edgeInset, rect.minY))
        return cornerPoint(of: clamped, anchor: anchor)
    }

    /// True when the pill's centre sits on one of these screens. False after a display has gone away.
    public static func isOnScreen(corner: CGPoint, anchor: StageAnchor, pill: CGSize, screens: [CGRect]) -> Bool {
        let rect = shapeRect(corner: corner, anchor: anchor, size: pill)
        return screens.contains { $0.contains(CGPoint(x: rect.midX, y: rect.midY)) }
    }

    /// Whether a window really fills a display, both in top-left coordinates. A fullscreen window starts at the top of the display
    /// or, on a notched one, no lower than the notch. A zoomed window sits under the menu bar, which is taller than the notch's inset.
    public static func windowFillsDisplay(window: CGRect, display: CGRect, safeTop: CGFloat) -> Bool {
        abs(window.minX - display.minX) < 1 && abs(window.width - display.width) < 1
            && abs(window.maxY - display.maxY) < 1 && window.minY - display.minY <= safeTop
    }

    /// Apps that show the task list in a window of their own. While one of them is the app in front the pill steps out: it would
    /// say the same thing twice, on top of that app's window (the owner, 2026-11-27: "the pill should also hide when the mail client is
    /// selected beacuse then theres redundancy and it blocks the view").
    public static let appsWithTheList: Set<String> = ["com.woozy.mail"]

    /// Whether the pill steps out for the app in front. The shortcut and the menu bar still open the panel there.
    public static func pillStepsOut(forFrontmost bundleID: String?) -> Bool {
        bundleID.map { appsWithTheList.contains($0) } ?? false
    }

    /// Velocity in points per second from the last 3 drag samples.
    public static func releaseVelocity(samples: [(time: TimeInterval, point: CGPoint)]) -> CGVector {
        let recent = samples.suffix(3)
        guard let first = recent.first, let last = recent.last, last.time > first.time else { return .zero }
        let span = CGFloat(last.time - first.time)
        return CGVector(dx: (last.point.x - first.point.x) / span, dy: (last.point.y - first.point.y) / span)
    }
}
