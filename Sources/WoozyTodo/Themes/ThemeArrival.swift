// Step 6 theme switches: how a theme can arrive (a wipe, an iris opening from the pill's corner, a pixelate, a flip) by covering the stage with the old theme's surface and uncovering the new one, instead of the plain crossfade.
import AppKit
import SwiftUI

/// How a theme arrives when he switches to it. Reduce Motion and "Theme animations" off always give the crossfade.
enum ThemeArrivalStyle: Equatable {
    /// Today's 0.22 s crossfade (the default).
    case crossfade
    /// The new theme is uncovered by a straight edge travelling across: `degrees` 0 runs leading to trailing, 90 top to bottom,
    /// 45 diagonally.
    case wipe(degrees: Double)
    /// A circle opening from the pill's corner (the corner the stage is anchored to) until the new theme fills the surface.
    case iris
    /// The old theme drops away in squares of `cell` points (10 to 20), in a seeded order.
    case pixelate(cell: CGFloat)
    /// The old theme's surface turns away edge-on, like a card flipping, uncovering the new one behind it.
    case flip

    /// Seconds from the switch until the new theme is fully uncovered.
    var duration: Double {
        switch self {
        case .crossfade: 0.22
        case .wipe: 0.5
        case .iris: 0.55
        case .pixelate: 0.5
        case .flip: 0.45
        }
    }
}

/// A switch in progress: what was there, how the new one arrives, and when it started.
struct ThemeArrivalState: Equatable {
    let from: Theme
    let style: ThemeArrivalStyle
    let started: Date
    let token: UUID
    /// Whether the system was dark at the switch, for an old theme that follows it.
    let dark: Bool

    /// 0 at the switch, 1 once the new theme is fully uncovered, eased in and out.
    func progress(at date: Date) -> Double {
        let raw = max(0, min(1, date.timeIntervalSince(started) / max(0.05, style.duration)))
        return raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2
    }
}

extension EnvironmentValues {
    /// The switch playing now, from `ThemeStore.arrival`. Nil almost always.
    @Entry var themeArrival: ThemeArrivalState?
}

extension ThemeStore {
    /// The system's own appearance right now (an old theme that matches the system is drawn in it).
    static var systemIsDark: Bool {
        NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}

/// Over the stage while a theme arrives: the old theme's surface, covering whatever of the new one hasn't been uncovered yet. Its words
/// are not drawn: under the cover the new theme's words are already there, so two sets never print over each other.
struct ThemeArrivalCover: View {
    let form: SurfaceForm
    let isKey: Bool
    let shape: MorphRect
    /// The pill's corner of the stage, where an iris opens from.
    var anchor: UnitPoint = .topLeading
    /// A fixed moment, 0 to 1 (tests and stills). Nil plays live from the switch's start.
    var progress: Double?
    @Environment(\.themeArrival) private var arrival
    @Environment(\.ink) private var ink

    var body: some View {
        if let arrival, arrival.style != .crossfade {
            Group {
                if let progress {
                    cover(arrival, progress: progress)
                } else {
                    TimelineView(.animation) { timeline in
                        cover(arrival, progress: arrival.progress(at: timeline.date))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func cover(_ arrival: ThemeArrivalState, progress: Double) -> some View {
        let frame = shape.frame
        let anchor = anchor
        return SurfaceBackground(form: form, isKey: isKey, shape: shape)
            .environment(\.ambient, AmbientState())
            .themed(arrival.from, dark: arrival.dark, increaseContrast: ink.increaseContrast)
            .mask {
                Canvas { context, size in
                    ArrivalMask.draw(arrival.style, progress: progress, frame: frame ?? CGRect(origin: .zero, size: size), anchor: anchor, context: context)
                }
            }
    }
}

/// Where the old theme still covers the new one, at a moment of the switch.
enum ArrivalMask {
    static func draw(_ style: ThemeArrivalStyle, progress: Double, frame: CGRect, anchor: UnitPoint, context: GraphicsContext) {
        guard progress < 1 else { return }
        let p = CGFloat(max(0, progress))
        var ctx = context
        // A little past the shape's edge, so its rim and soft edge are covered too, but not its shadow.
        let area = frame.insetBy(dx: -2, dy: -2)
        ctx.clip(to: Path(area))
        switch style {
        case .crossfade:
            ctx.fill(Path(area), with: .color(.black.opacity(1 - Double(p))))
        case .wipe(let degrees):
            let reach = hypot(area.width, area.height) / 2
            ctx.translateBy(x: area.midX, y: area.midY)
            ctx.rotate(by: .degrees(degrees))
            // Everything ahead of the moving edge is still the old theme.
            let edge = -reach + 2 * reach * p
            ctx.fill(Path(CGRect(x: edge, y: -reach, width: reach - edge + 1, height: reach * 2)), with: .color(.black))
        case .iris:
            let center = CGPoint(x: area.minX + anchor.x * area.width, y: area.minY + anchor.y * area.height)
            let farthest = [CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.maxX, y: area.minY), CGPoint(x: area.minX, y: area.maxY),
                            CGPoint(x: area.maxX, y: area.maxY)].map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 1
            let radius = farthest * p
            var shape = Path(area)
            shape.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            ctx.fill(shape, with: .color(.black), style: FillStyle(eoFill: true))
        case .pixelate(let cell):
            let side = max(6, cell)
            var squares = Path()
            var row = 0
            var y = area.minY
            while y < area.maxY {
                var column = 0
                var x = area.minX
                while x < area.maxX {
                    // Each square leaves at its own seeded moment.
                    if AmbientPainter.hash01(0xA11, row, column) >= Double(p) { squares.addRect(CGRect(x: x, y: y, width: side + 0.5, height: side + 0.5)) }
                    x += side
                    column += 1
                }
                y += side
                row += 1
            }
            ctx.fill(squares, with: .color(.black))
        case .flip:
            // The card narrows to its edge about the surface's centre.
            let width = area.width * CGFloat(cos(Double(p) * .pi / 2))
            ctx.fill(Path(CGRect(x: area.midX - width / 2, y: area.minY, width: width, height: area.height)), with: .color(.black))
        }
    }
}
