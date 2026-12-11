// Shared cross-platform geometry types (PortablePoint/Size/Vector/Rect and CG* aliases when CoreGraphics is unavailable) so WoozyMailCore and WoozyTodoCore share one type identity on Windows.
import Foundation

/// A two-dimensional point matching `CoreGraphics.CGPoint` semantics on platforms without CoreGraphics.
public struct PortablePoint: Hashable, Equatable, Codable, Sendable {
    public var x: Double
    public var y: Double

    public static let zero = PortablePoint(x: 0, y: 0)

    public init(x: Double = 0, y: Double = 0) {
        self.x = x
        self.y = y
    }

    public init(x: Int, y: Int) {
        self.x = Double(x)
        self.y = Double(y)
    }
}

/// A two-dimensional size matching `CoreGraphics.CGSize` semantics on platforms without CoreGraphics.
public struct PortableSize: Hashable, Equatable, Codable, Sendable {
    public var width: Double
    public var height: Double

    public static let zero = PortableSize(width: 0, height: 0)

    public init(width: Double = 0, height: Double = 0) {
        self.width = width
        self.height = height
    }

    public init(width: Int, height: Int) {
        self.width = Double(width)
        self.height = Double(height)
    }
}

/// A two-dimensional vector matching `CoreGraphics.CGVector` semantics on platforms without CoreGraphics.
public struct PortableVector: Hashable, Equatable, Codable, Sendable {
    public var dx: Double
    public var dy: Double

    public static let zero = PortableVector(dx: 0, dy: 0)

    public init(dx: Double = 0, dy: Double = 0) {
        self.dx = dx
        self.dy = dy
    }

    public init(dx: Int, dy: Int) {
        self.dx = Double(dx)
        self.dy = Double(dy)
    }
}

/// A rectangle matching `CoreGraphics.CGRect` semantics on platforms without CoreGraphics.
public struct PortableRect: Hashable, Equatable, Codable, Sendable {
    public var origin: PortablePoint
    public var size: PortableSize

    public static let zero = PortableRect(origin: .zero, size: .zero)
    public static let null = PortableRect(x: .infinity, y: .infinity, width: 0, height: 0)

    public init(origin: PortablePoint = .zero, size: PortableSize = .zero) {
        self.origin = origin
        self.size = size
    }

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.origin = PortablePoint(x: x, y: y)
        self.size = PortableSize(width: width, height: height)
    }

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.origin = PortablePoint(x: Double(x), y: Double(y))
        self.size = PortableSize(width: Double(width), height: Double(height))
    }

    public var isNull: Bool {
        origin.x.isInfinite || origin.y.isInfinite || origin.x.isNaN || origin.y.isNaN
    }

    public var isEmpty: Bool {
        isNull || size.width == 0 || size.height == 0
    }

    public var standardized: PortableRect {
        guard !isNull else { return .null }
        let x = size.width < 0 ? origin.x + size.width : origin.x
        let y = size.height < 0 ? origin.y + size.height : origin.y
        return PortableRect(x: x, y: y, width: abs(size.width), height: abs(size.height))
    }

    public var width: Double { isNull ? 0 : abs(size.width) }
    public var height: Double { isNull ? 0 : abs(size.height) }

    public var minX: Double { isNull ? .infinity : standardized.origin.x }
    public var maxX: Double {
        guard !isNull else { return .infinity }
        let s = standardized
        return s.origin.x + s.size.width
    }
    public var midX: Double {
        guard !isNull else { return .infinity }
        let s = standardized
        return s.origin.x + s.size.width / 2
    }

    public var minY: Double { isNull ? .infinity : standardized.origin.y }
    public var maxY: Double {
        guard !isNull else { return .infinity }
        let s = standardized
        return s.origin.y + s.size.height
    }
    public var midY: Double {
        guard !isNull else { return .infinity }
        let s = standardized
        return s.origin.y + s.size.height / 2
    }

    public func offsetBy(dx: Double, dy: Double) -> PortableRect {
        guard !isNull else { return .null }
        return PortableRect(origin: PortablePoint(x: origin.x + dx, y: origin.y + dy), size: size)
    }

    public func insetBy(dx: Double, dy: Double) -> PortableRect {
        guard !isNull else { return .null }
        let s = standardized
        let w = s.size.width - 2 * dx
        let h = s.size.height - 2 * dy
        guard w >= 0, h >= 0 else { return .null }
        return PortableRect(x: s.origin.x + dx, y: s.origin.y + dy, width: w, height: h)
    }

    /// Half-open `[minX, maxX) x [minY, maxY)`, matching `CGRectContainsPoint`.
    public func contains(_ point: PortablePoint) -> Bool {
        guard !isNull, !isEmpty else { return false }
        let s = standardized
        return point.x >= s.origin.x
            && point.x < s.origin.x + s.size.width
            && point.y >= s.origin.y
            && point.y < s.origin.y + s.size.height
    }

    /// True when `rect` lies completely inside `self`, matching `CGRectContainsRect`.
    public func contains(_ rect: PortableRect) -> Bool {
        if rect.isNull { return true }
        if isNull { return false }
        let a = standardized
        let b = rect.standardized
        return b.origin.x >= a.origin.x
            && b.origin.y >= a.origin.y
            && (b.origin.x + b.size.width) <= (a.origin.x + a.size.width)
            && (b.origin.y + b.size.height) <= (a.origin.y + a.size.height)
    }

    /// The overlapping region of two rectangles, or `.null` when they do not overlap, matching `CGRectIntersection`.
    public func intersection(_ other: PortableRect) -> PortableRect {
        guard !isNull, !other.isNull else { return .null }
        let a = standardized
        let b = other.standardized
        let x1 = max(a.origin.x, b.origin.x)
        let y1 = max(a.origin.y, b.origin.y)
        let x2 = min(a.origin.x + a.size.width, b.origin.x + b.size.width)
        let y2 = min(a.origin.y + a.size.height, b.origin.y + b.size.height)
        guard x2 >= x1, y2 >= y1 else { return .null }
        return PortableRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    /// True when two rectangles intersect, matching `CGRectIntersectsRect` half-open interval semantics.
    public func intersects(_ other: PortableRect) -> Bool {
        guard !isNull, !other.isNull else { return false }
        let a = standardized
        let b = other.standardized
        return Self.intervalsIntersect(a.origin.x, a.origin.x + a.size.width, b.origin.x, b.origin.x + b.size.width)
            && Self.intervalsIntersect(a.origin.y, a.origin.y + a.size.height, b.origin.y, b.origin.y + b.size.height)
    }

    private static func intervalsIntersect(_ aMin: Double, _ aMax: Double, _ bMin: Double, _ bMax: Double) -> Bool {
        if aMin == aMax && bMin == bMax { return aMin == bMin }
        if aMin == aMax { return aMin >= bMin && aMin < bMax }
        if bMin == bMax { return bMin >= aMin && bMin < aMax }
        return aMin < bMax && bMin < aMax
    }

    /// The smallest rectangle containing both `self` and `other`, matching `CGRectUnion`.
    public func union(_ other: PortableRect) -> PortableRect {
        if isNull { return other.standardized }
        if other.isNull { return standardized }
        let a = standardized
        let b = other.standardized
        let x1 = min(a.origin.x, b.origin.x)
        let y1 = min(a.origin.y, b.origin.y)
        let x2 = max(a.origin.x + a.size.width, b.origin.x + b.size.width)
        let y2 = max(a.origin.y + a.size.height, b.origin.y + b.size.height)
        return PortableRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
    }

    public static func == (lhs: PortableRect, rhs: PortableRect) -> Bool {
        if lhs.isNull && rhs.isNull { return true }
        if lhs.isNull || rhs.isNull { return false }
        let a = lhs.standardized
        let b = rhs.standardized
        return a.origin == b.origin && a.size == b.size
    }

    public func hash(into hasher: inout Hasher) {
        if isNull {
            hasher.combine(true)
        } else {
            let s = standardized
            hasher.combine(false)
            hasher.combine(s.origin)
            hasher.combine(s.size)
        }
    }
}

#if !canImport(CoreGraphics)
/// Two-dimensional vector matching `CoreGraphics.CGVector`.
/// On non-Apple platforms `swift-corelibs-foundation` already provides `CGFloat`, `CGPoint`, `CGSize`, and `CGRect`,
/// so only `CGVector` is defined here to avoid ambiguous type lookup with `Foundation`.
public struct CGVector: Hashable, Equatable, Codable, Sendable {
    public var dx: CGFloat
    public var dy: CGFloat

    public static let zero = CGVector(dx: 0, dy: 0)

    public init(dx: CGFloat = 0, dy: CGFloat = 0) {
        self.dx = dx
        self.dy = dy
    }

    public init(dx: Double, dy: Double) {
        self.dx = CGFloat(dx)
        self.dy = CGFloat(dy)
    }

    public init(dx: Int, dy: Int) {
        self.dx = CGFloat(dx)
        self.dy = CGFloat(dy)
    }
}
#endif
