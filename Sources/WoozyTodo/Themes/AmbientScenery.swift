// Step 6 scenery: the ambient layer kinds that are clearly alive (particles, shooting stars, a sweeping sheen, caustics, a breathing pulse, fog, scrolling patterns, a turning sunburst, CRT flicker and glitch, a lava lamp, an equaliser, an edge chase light), their parameters, their drawing, and the pointer that drives parallax.
import SwiftUI
import WoozyTodoCore

// MARK: - Parameters

extension SceneryLayer {
    /// Particles drifting across the region, wrapping at its edges, so the field never runs dry. Animated when `speed` or `drift` isn't 0.
    struct Particles: Equatable {
        enum Style: Equatable, CaseIterable {
            /// Thin streaks along the direction of travel.
            case rain
            /// Soft round flakes that sway.
            case snow
            /// Glowing specks that flicker as they rise.
            case embers
            /// Oval petals turning and fluttering.
            case petals
            /// Leaf shapes turning as they fall.
            case leaves
            /// Ringed bubbles with a highlight, rising.
            case bubbles
            /// Square pixel sparks blinking on and off.
            case sparks
            /// Columns of seeded pixel characters raining down, brightest at the head (the last colour), changing as they fall.
            case glyphs
            /// Very faint soft specks drifting slowly, like chalk dust in light.
            case dust
        }

        var style: Style
        /// How many. 20 to 80 reads as weather; glyph columns 10 to 24.
        var count = 40
        var seed: UInt64 = 21
        var colors: [SceneryColor]
        /// Points per second along `direction`. Rain 220 to 420, snow 18 to 40, embers and bubbles 20 to 45, dust 4 to 10, glyph rain 50 to 120.
        var speed: Double = 60
        /// Degrees of travel: 90 falls straight down, -90 rises, 100 leans down and to the leading side, 0 runs leading to trailing.
        var direction: Double = 90
        /// Side-to-side sway across the direction of travel, in points (0 is none). Snow and petals 6 to 16.
        var drift: CGFloat = 8
        /// Size range in points (glyphs: the glyphs' point size, 9 to 14).
        var minSize: CGFloat = 1.5
        var maxSize: CGFloat = 3.5
        /// How much speeds vary between particles, 0 (all alike) to 1.
        var speedSpread: Double = 0.5
        /// 0 to 2: multiplies every particle's brightness. 1 is designed to be clearly visible; 0.5 is quiet.
        var intensity: Double = 1
    }

    /// Streaks crossing the region at seeded moments, about `every` seconds apart. Animated when `every` > 0.
    struct ShootingStars: Equatable {
        /// Average seconds between streaks. 2 to 6: often enough to be noticed, rare enough to stay special.
        var every: Double = 3
        var seed: UInt64 = 5
        var color: SceneryColor = .same(.white)
        /// The tail's length in points, 40 to 110.
        var length: CGFloat = 70
        /// Points per second, 250 to 600.
        var speed: Double = 380
        /// Degrees of travel (90 is straight down): 150 runs down toward the leading side, 30 toward the trailing side.
        var angle: Double = 150
        /// Each streak's angle varies by up to this many degrees either side.
        var spread: Double = 15
        var width: CGFloat = 1.6
        /// 0 to 2: the streak's brightness. 1 is a bright streak.
        var intensity: Double = 1
    }

    /// A band of gloss sweeping across the region once every `period` seconds. Animated when `period` and `sweep` are above 0.
    struct Sheen: Equatable {
        var color: SceneryColor = .same(.white)
        /// Seconds from one sweep to the next, 3 to 10.
        var period: Double = 5
        /// Seconds the band takes to cross, 0.8 to 2.
        var sweep: Double = 1.4
        /// The band's width as a fraction of the region's width, 0.15 to 0.5.
        var width: CGFloat = 0.3
        /// Degrees the band leans from upright, -40 to 40.
        var angle: Double = 20
        /// 0 to 2: the band's peak brightness (1 is 28% of `color` at its centre).
        var intensity: Double = 1
        /// Seconds the cycle is shifted by, so two sheens (the pill's and the panel's) needn't sweep together.
        var delay: Double = 0
    }

    /// Water light. `.web` is a moving net of bright lines; `.rings` are ripples spreading from seeded points. Animated when `speed` isn't 0.
    struct Caustics: Equatable {
        enum Style: Equatable { case web, rings }
        var style: Style = .web
        var color: SceneryColor
        /// The net's cell, or how far apart ripple sources are, in points: 30 to 70.
        var scale: CGFloat = 46
        /// Cycles per second, 0.1 to 0.4.
        var speed: Double = 0.25
        var lineWidth: CGFloat = 1.2
        var seed: UInt64 = 19
        /// 0 to 2: brightness of the lines (1 is 32% of `color`).
        var intensity: Double = 1
    }

    /// A vignette that breathes in and out, or a glow that swells and settles, once every `period` seconds. Animated when `period` > 0
    /// and `low` and `high` differ.
    struct Pulse: Equatable {
        enum Style: Equatable { case vignette, glow }
        var style: Style = .glow
        var color: SceneryColor
        /// The glow's centre in the region (the vignette is always centred).
        var center = UnitPoint(x: 0.5, y: 0.5)
        /// The glow's radius as a multiple of the region's longer side, 0.3 to 0.8. Ignored by the vignette.
        var radius: CGFloat = 0.6
        /// Seconds per breath, 2.5 to 6.
        var period: Double = 4
        /// The colour's strength at the bottom and the top of the breath, 0 to 1. Visible: 0.15 and 0.55.
        var low: Double = 0.15
        var high: Double = 0.55
        /// 0 to 2: multiplies both.
        var intensity: Double = 1
    }

    /// Soft cloud puffs in bands, drifting sideways and wrapping round. Animated when `speed` isn't 0.
    struct Fog: Equatable {
        var colors: [SceneryColor]
        /// Bands of cloud, 1 to 5, and puffs per band, 3 to 8.
        var bands = 3
        var puffs = 6
        var seed: UInt64 = 13
        /// Points per second, -30 to 30 (negative drifts toward the leading side). 6 to 18 reads as a slow wind.
        var speed: Double = 10
        /// Where the bands sit: centred at `centerY`, spread over `spread` of the region's height.
        var centerY: CGFloat = 0.5
        var spread: CGFloat = 0.6
        /// A puff's height as a fraction of the region's height, 0.08 to 0.3.
        var thickness: CGFloat = 0.16
        /// 0 to 2: the puffs' strength (1 is 50% of the colour at a puff's centre).
        var intensity: Double = 1
    }

    /// A pattern scrolling slowly. Animated when `speed` isn't 0.
    struct Pattern: Equatable {
        enum Style: Equatable, CaseIterable { case stripes, chevrons, grid, dots }
        var style: Style
        var color: SceneryColor
        /// Points between lines, rows or dots, 10 to 30.
        var spacing: CGFloat = 18
        /// Line width (stripes, chevrons, grid) or dot size (dots), in points.
        var lineWidth: CGFloat = 2
        /// Degrees the pattern is turned. Stripes at 45 are barber-pole; chevrons at 0 point down the panel.
        var angle: Double = 45
        /// Points per second the pattern moves across its own lines, 4 to 30.
        var speed: Double = 10
        /// 0 to 2: multiplies the colour's strength.
        var intensity: Double = 1
    }

    /// Rays turning around a centre, fading out with distance. Animated when `speed` isn't 0.
    struct Sunburst: Equatable {
        var color: SceneryColor
        /// Rays, 8 to 24.
        var rays = 14
        /// The centre in the region: (0.5, 1) rises from the foot, (0.5, 0) hangs from the top.
        var center = UnitPoint(x: 0.5, y: 1)
        /// Each ray's share of its slice, 0.2 to 0.7.
        var spread: Double = 0.5
        /// Degrees per second, -12 to 12. 3 to 6 is slow and stately.
        var speed: Double = 4
        /// How far the rays reach, as a multiple of the region's longer side, 0.6 to 1.4.
        var reach: CGFloat = 1.1
        /// 0 to 2: the rays' strength at the centre (1 is 45% of the colour).
        var intensity: Double = 1
    }

    /// A picture tube's life: its brightness flickering frame to frame, and every few seconds a glitch, bars of split colour jumping
    /// across the screen for a moment. Animated when `flicker` > 0 or `glitchEvery` > 0.
    struct CRT: Equatable {
        /// 0 to 1: how much brightness wavers. 0.4 to 0.8 is a live tube.
        var flicker: Double = 0.5
        /// Average seconds between glitches, 3 to 10. 0: never.
        var glitchEvery: Double = 5
        /// Seconds a glitch lasts, 0.1 to 0.3.
        var glitchLength: Double = 0.2
        /// The two halves of the colour split.
        var colors: [SceneryColor] = [.same(Color(red: 0, green: 0.95, blue: 1)), .same(Color(red: 1, green: 0.2, blue: 0.75))]
        /// The flicker's light.
        var veil: SceneryColor = .same(.white)
        var seed: UInt64 = 17
        /// 0 to 2: multiplies the flicker's and the bars' strength.
        var intensity: Double = 1
    }

    /// Lava-lamp blobs, rising and sinking; where two meet they merge into one shape. Each colour is its own lamp. Animated when `speed` isn't 0.
    struct LavaLamp: Equatable {
        var count = 6
        var seed: UInt64 = 31
        var colors: [SceneryColor]
        /// Radii as fractions of the region's width, 0.06 to 0.25.
        var minRadius: CGFloat = 0.1
        var maxRadius: CGFloat = 0.18
        /// Cycles per second, 0.03 to 0.12.
        var speed: Double = 0.06
        /// How far a blob rises and sinks, as a fraction of the region's height, 0.15 to 0.45.
        var travel: CGFloat = 0.35
        /// How soft the merging is, in points, 6 to 18. Higher costs more.
        var softness: CGFloat = 10
        /// 0 to 1: the blobs' strength.
        var intensity: Double = 1
    }

    /// An equaliser strip along the region's foot: bars that jump, or a waveform. Animated when `speed` isn't 0.
    struct Equalizer: Equatable {
        enum Style: Equatable { case bars, wave }
        var style: Style = .bars
        /// Bottom to top (bars) or leading to trailing (wave). One colour is fine.
        var colors: [SceneryColor]
        /// Bars across the region, 12 to 40.
        var bars = 24
        var gap: CGFloat = 2
        /// The tallest a bar gets, as a fraction of the region's height, 0.4 to 1.
        var height: CGFloat = 0.85
        /// 0.5 to 2: how fast the levels move.
        var speed: Double = 1
        /// LED blocks per bar at full height (0: solid bars), 6 to 14.
        var segments = 0
        var seed: UInt64 = 9
        /// 0 to 2: multiplies the colours' strength.
        var intensity: Double = 1
    }

    /// Lights running around the region's edge (its rounded rect, `cornerRadius` nil being a capsule). Animated when `speed` isn't 0.
    struct EdgeChase: Equatable {
        var colors: [SceneryColor]
        /// Lights going round, 1 to 4, evenly spaced.
        var lights = 2
        /// Each light's length as a fraction of the edge, 0.05 to 0.3.
        var length: CGFloat = 0.12
        /// Laps per second, -0.5 to 0.5 (negative runs anticlockwise). 0.1 to 0.3 is a chase you notice without watching.
        var speed: Double = 0.2
        var width: CGFloat = 2
        /// Nil: a capsule (the pill without a `pillRadius`). Give the theme's `panelRadius` for the panel, its `pillRadius` for a
        /// rounded-rect pill.
        var cornerRadius: CGFloat?
        /// Points in from the edge.
        var inset: CGFloat = 1
        /// 0 to 2: the lights' strength.
        var intensity: Double = 1
    }

    /// Step 6 kinds: whether they move. Nil for step 4's kinds, which say for themselves.
    var ambientIsAnimated: Bool? {
        switch kind {
        case .particles(let p): p.count > 0 && (p.speed != 0 || p.drift != 0)
        case .shootingStars(let s): s.every > 0 && s.speed > 0
        case .sheen(let s): s.period > 0 && s.sweep > 0
        case .caustics(let c): c.speed != 0
        case .pulse(let p): p.period > 0 && p.low != p.high
        case .fog(let f): f.speed != 0
        case .pattern(let p): p.speed != 0
        case .sunburst(let s): s.speed != 0
        case .crt(let c): c.flicker > 0 || c.glitchEvery > 0
        case .lavaLamp(let l): l.speed != 0
        case .equalizer(let e): e.speed != 0
        case .edgeChase(let e): e.speed != 0
        default: nil
        }
    }

    /// Step 6 kinds: the frame rate each needs while it moves, never above `AmbientClock.maxFPS`.
    var ambientFramesPerSecond: Double? {
        switch kind {
        case .particles, .shootingStars, .crt, .edgeChase: 24
        case .sheen, .pattern, .equalizer: 20
        case .caustics, .fog, .sunburst, .lavaLamp: 15
        case .pulse: 12
        default: nil
        }
    }
}

// MARK: - Pointer, for parallax

extension EnvironmentValues {
    /// Where the pointer is over the stage, in the stage's own coordinates (the same ones the surface's `MorphRect` frame is in). Nil
    /// when it's elsewhere, or when nothing reports it.
    @Entry var sceneryPointer: CGPoint?
}

/// Reports the pointer to the scenery under it, for themes with a parallax layer. Hover only: it never takes a click.
private struct SceneryPointerSource: ViewModifier {
    @Environment(\.theme) private var theme
    @Environment(\.ambient) private var ambient
    @State private var pointer: CGPoint?

    func body(content: Content) -> some View {
        let wanted = theme.scenery.wantsPointer && ambient.running
        content
            .onContinuousHover(coordinateSpace: .local) { phase in
                guard wanted else {
                    if pointer != nil { pointer = nil }
                    return
                }
                switch phase {
                case .active(let point): pointer = point
                case .ended: pointer = nil
                }
            }
            .environment(\.sceneryPointer, wanted ? pointer : nil)
    }
}

extension View {
    /// Attach directly around `SceneryView` inside `SurfaceBackground` so hover pointer moves only reach parallax scenery layers and
    /// never push environment updates through `PanelLayer`, `CaptureLayer`, or `PillContent`. Does nothing for themes without parallax.
    func sceneryPointerSource() -> some View { modifier(SceneryPointerSource()) }
}

// MARK: - Drawing

enum AmbientPainter {
    /// `value` folded into `low ..< low + span`.
    static func wrap(_ value: CGFloat, _ low: CGFloat, _ span: CGFloat) -> CGFloat {
        guard span > 0 else { return value }
        let folded = (value - low).truncatingRemainder(dividingBy: span)
        return low + (folded < 0 ? folded + span : folded)
    }

    /// A stable 0..<1 from three numbers, for frame-by-frame noise that's the same every time.
    static func hash01(_ a: UInt64, _ b: Int, _ c: Int = 0) -> Double {
        var random = SeededRandom(a &+ UInt64(bitPattern: Int64(b)) &* 0x9E37_79B9 &+ UInt64(bitPattern: Int64(c)) &* 0x85EB_CA6B)
        return random.unit()
    }

    static func clampIntensity(_ value: Double) -> Double { max(0, min(2, value)) }

    // swiftlint:disable:next cyclomatic_complexity
    static func draw(_ kind: SceneryLayer.Kind, in rect: CGRect, surface: CGRect, context ctx: inout GraphicsContext, ink: Ink, time: Double) {
        guard rect.width > 0, rect.height > 0 else { return }
        switch kind {
        case .particles(let p): particles(p, rect, &ctx, ink, time)
        case .shootingStars(let s): shootingStars(s, rect, &ctx, ink, time)
        case .sheen(let s): sheen(s, rect, &ctx, ink, time)
        case .caustics(let c): caustics(c, rect, &ctx, ink, time)
        case .pulse(let p): pulse(p, rect, &ctx, ink, time)
        case .fog(let f): fog(f, rect, &ctx, ink, time)
        case .pattern(let p): pattern(p, rect, &ctx, ink, time)
        case .sunburst(let s): sunburst(s, rect, &ctx, ink, time)
        case .crt(let c): crt(c, rect, &ctx, ink, time)
        case .lavaLamp(let l): lavaLamp(l, rect, &ctx, ink, time)
        case .equalizer(let e): equalizer(e, rect, &ctx, ink, time)
        case .edgeChase(let e): edgeChase(e, rect, &ctx, ink, time)
        default: break
        }
    }

    // MARK: Particles

    private static func particles(_ p: SceneryLayer.Particles, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard !p.colors.isEmpty, p.count > 0 else { return }
        let colors = p.colors.map { $0.resolve(ink) }
        let intensity = clampIntensity(p.intensity)
        let radians = p.direction * .pi / 180
        let dir = CGVector(dx: cos(radians), dy: sin(radians))
        let side = CGVector(dx: -dir.dy, dy: dir.dx)
        if p.style == .glyphs {
            glyphRain(p, rect, &ctx, colors, intensity, dir, time)
            return
        }
        let margin = p.maxSize * 8 + abs(p.drift) + 4
        let spanX = rect.width + 2 * margin, spanY = rect.height + 2 * margin
        var random = SeededRandom(p.seed)
        for _ in 0..<min(p.count, 400) {
            let u = CGFloat(random.unit()), v = CGFloat(random.unit())
            let size = random.range(p.minSize, p.maxSize)
            let pace = 1 + (random.unit() - 0.5) * max(0, min(1, p.speedSpread))
            let phase = random.unit() * 2 * .pi
            let tone = random.unit()
            let color = colors[Int(random.next() % UInt64(colors.count))]
            let travel = CGFloat(time * p.speed * pace)
            let swayRate = 0.5 + tone * 0.9
            let sway = CGFloat(sin(time * swayRate + phase)) * p.drift
            let x = wrap(rect.minX - margin + u * spanX + dir.dx * travel + side.dx * sway, rect.minX - margin, spanX)
            let y = wrap(rect.minY - margin + v * spanY + dir.dy * travel + side.dy * sway, rect.minY - margin, spanY)
            let point = CGPoint(x: x, y: y)
            switch p.style {
            case .rain:
                let length = size * 7
                var streak = Path()
                streak.move(to: CGPoint(x: x - dir.dx * length, y: y - dir.dy * length))
                streak.addLine(to: point)
                ctx.stroke(streak, with: .color(color.opacity((0.35 + 0.5 * tone) * intensity)),
                           style: StrokeStyle(lineWidth: max(0.6, size * 0.32), lineCap: .round))
            case .snow:
                ctx.fill(Path(ellipseIn: CGRect(x: x - size, y: y - size, width: size * 2, height: size * 2)),
                         with: .color(color.opacity((0.45 + 0.5 * tone) * intensity)))
            case .embers:
                let flicker = 0.55 + 0.45 * sin(time * (5 + 3 * tone) + phase)
                ctx.fill(Path(ellipseIn: CGRect(x: x - size * 2.6, y: y - size * 2.6, width: size * 5.2, height: size * 5.2)),
                         with: .color(color.opacity(0.16 * flicker * intensity)))
                ctx.fill(Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)),
                         with: .color(color.opacity(min(1, 0.95 * flicker * intensity))))
            case .petals, .leaves:
                var piece = ctx
                piece.translateBy(x: x, y: y)
                piece.rotate(by: .radians(phase + time * (0.8 + tone * 1.4)))
                // A flutter: the piece turns edge-on and back, like a petal seen side-on.
                piece.scaleBy(x: max(0.25, abs(CGFloat(cos(time * (1.6 + tone) + phase)))), y: 1)
                let shape: Path = p.style == .petals
                    ? Path(ellipseIn: CGRect(x: -size * 1.1, y: -size * 0.6, width: size * 2.2, height: size * 1.2))
                    : CompletionPainter.confettiPath(.leaf, size: size * 1.7)
                piece.fill(shape, with: .color(color.opacity((0.55 + 0.4 * tone) * intensity)))
            case .bubbles:
                let ring = CGRect(x: x - size, y: y - size, width: size * 2, height: size * 2)
                ctx.fill(Path(ellipseIn: ring), with: .color(color.opacity(0.08 * intensity)))
                ctx.stroke(Path(ellipseIn: ring), with: .color(color.opacity(0.6 * intensity)), lineWidth: max(0.6, size * 0.12))
                ctx.fill(Path(ellipseIn: CGRect(x: x - size * 0.55, y: y - size * 0.6, width: size * 0.45, height: size * 0.35)),
                         with: .color(color.opacity(0.8 * intensity)))
            case .sparks:
                // Pixel art: whole points, and on or off in steps, never a smooth fade.
                let on = Int(floor(time * 8 + phase * 3)) % 4 != 0
                guard on else { continue }
                let pixel = max(1, size.rounded())
                ctx.fill(Path(CGRect(x: x.rounded(), y: y.rounded(), width: pixel, height: pixel)),
                         with: .color(color.opacity(min(1, 0.95 * intensity))))
            case .dust:
                ctx.fill(Path(ellipseIn: CGRect(x: x - size * 2.2, y: y - size * 2.2, width: size * 4.4, height: size * 4.4)),
                         with: .color(color.opacity(0.1 * intensity)))
                ctx.fill(Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)),
                         with: .color(color.opacity((0.2 + 0.25 * tone) * intensity)))
            case .glyphs:
                break
            }
        }
    }

    /// Seeded 5 x 7 pixel glyphs that read as characters (a few strokes each), as (column, row) cells. Built once.
    static let pixelGlyphs: [[(Int, Int)]] = {
        var random = SeededRandom(0x6_1F)
        return (0..<24).map { _ in
            var cells = Set<Int>()
            for _ in 0..<(3 + Int(random.next() % 2)) {
                if random.unit() < 0.5 {
                    let row = Int(random.next() % 7), from = Int(random.next() % 3), to = 2 + Int(random.next() % 3)
                    for column in from...to { cells.insert(row * 5 + column) }
                } else {
                    let column = Int(random.next() % 5), from = Int(random.next() % 4), to = 3 + Int(random.next() % 4)
                    for row in from...to { cells.insert(row * 5 + column) }
                }
            }
            return cells.sorted().map { ($0 % 5, $0 / 5) }
        }
    }()

    /// Matrix-style columns: each one's head the brightest glyph, its trail fading behind it, glyphs changing as they fall. Pixel glyphs,
    /// batched by brightness, so a frame is a handful of fills however many columns fall.
    private static func glyphRain(_ p: SceneryLayer.Particles, _ rect: CGRect, _ ctx: inout GraphicsContext, _ colors: [Color], _ intensity: Double,
                                  _ dir: CGVector, _ time: Double) {
        let point = p.maxSize >= 6 ? p.maxSize : 11
        let pixel = point / 7
        let pitch = point * 1.2
        let trail = 9
        let levels = 6
        let falling: CGFloat = dir.dy >= 0 ? 1 : -1
        let spanY = rect.height + CGFloat(trail + 2) * pitch
        var heads = Path()
        var trails = Array(repeating: Path(), count: levels)
        let columns = max(1, Int(rect.width / (point * 0.95)))
        var random = SeededRandom(p.seed)
        for stream in 0..<min(p.count, 60) {
            let column = Int(random.next() % UInt64(columns))
            let x = rect.minX + (CGFloat(column) + 0.5) * rect.width / CGFloat(columns) - pixel * 2.5
            let start = CGFloat(random.unit())
            let pace = 1 + (random.unit() - 0.5) * max(0, min(1, p.speedSpread))
            let head = wrap(rect.minY + start * spanY + falling * CGFloat(time * p.speed * pace), rect.minY - pitch, spanY)
            let change = 6 + random.unit() * 6
            for index in 0..<trail {
                let y = head - falling * CGFloat(index) * pitch - pixel * 3.5
                guard y > rect.minY - pitch, y < rect.maxY + pitch else { continue }
                // The glyph at each place changes a few times a second, the same way every run.
                let pick = Int(hash01(p.seed, stream * 31 + index, Int(floor(time * change)) + index) * Double(pixelGlyphs.count)) % pixelGlyphs.count
                let level = index == 0 ? -1 : min(levels - 1, (index - 1) * levels / (trail - 1))
                for (cx, cy) in pixelGlyphs[pick] {
                    let cell = CGRect(x: x + CGFloat(cx) * pixel, y: y + CGFloat(cy) * pixel, width: pixel * 0.86, height: pixel * 0.86)
                    if level < 0 { heads.addRect(cell) } else { trails[level].addRect(cell) }
                }
            }
        }
        let trailColor = colors[0]
        let headColor = colors.count > 1 ? colors[colors.count - 1] : colors[0]
        for (level, path) in trails.enumerated() {
            let fade = pow(1 - Double(level + 1) / Double(levels + 1), 1.4)
            ctx.fill(path, with: .color(trailColor.opacity(min(1, fade * intensity))))
        }
        ctx.fill(heads, with: .color(headColor.opacity(min(1, intensity))))
    }

    // MARK: Shooting stars

    private static func shootingStars(_ s: SceneryLayer.ShootingStars, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard s.every > 0, s.speed > 0 else { return }
        let color = s.color.resolve(ink)
        let intensity = clampIntensity(s.intensity)
        let life = min(1.4, max(0.45, Double(hypot(rect.width, rect.height)) * 0.45 / s.speed))
        let slot = Int(floor(time / s.every))
        for index in (slot - 2)...slot {
            var random = SeededRandom(s.seed &+ UInt64(bitPattern: Int64(index)) &* 0x2545_F491)
            let start = Double(index) * s.every + random.unit() * s.every * 0.7
            let elapsed = time - start
            guard elapsed >= 0, elapsed < life else { continue }
            let angle = (s.angle + (random.unit() - 0.5) * 2 * s.spread) * .pi / 180
            let dir = CGVector(dx: cos(angle), dy: sin(angle))
            // Starts in the upper part, on the side it travels away from, so most of its flight crosses the region.
            let fromX = dir.dx < 0 ? random.range(0.35, 1.05) : random.range(-0.05, 0.65)
            let origin = CGPoint(x: rect.minX + fromX * rect.width, y: rect.minY + random.range(0, 0.45) * rect.height)
            let travelled = CGFloat(elapsed * s.speed)
            let head = CGPoint(x: origin.x + dir.dx * travelled, y: origin.y + dir.dy * travelled)
            let progress = elapsed / life
            let tail = s.length * min(1, travelled / s.length) * CGFloat(progress > 0.7 ? max(0.1, (1 - progress) / 0.3) : 1)
            let back = CGPoint(x: head.x - dir.dx * tail, y: head.y - dir.dy * tail)
            let alpha = intensity * min(1, elapsed / 0.08) * (progress > 0.6 ? max(0, (1 - progress) / 0.4) : 1)
            var streak = Path()
            streak.move(to: back)
            streak.addLine(to: head)
            ctx.stroke(streak, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(min(1, alpha))]), startPoint: back, endPoint: head),
                       style: StrokeStyle(lineWidth: s.width, lineCap: .round))
            let glow = s.width * 2.4
            ctx.fill(Path(ellipseIn: CGRect(x: head.x - glow, y: head.y - glow, width: glow * 2, height: glow * 2)),
                     with: .radialGradient(Gradient(colors: [color.opacity(min(1, alpha * 0.8)), color.opacity(0)]), center: head, startRadius: 0, endRadius: glow))
        }
    }

    // MARK: Sheen

    private static func sheen(_ s: SceneryLayer.Sheen, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard s.period > 0, s.sweep > 0 else { return }
        let cycle = (time + s.delay).truncatingRemainder(dividingBy: s.period)
        let phase = cycle < 0 ? cycle + s.period : cycle
        guard phase < s.sweep else { return }
        let raw = phase / s.sweep
        let eased = raw * raw * (3 - 2 * raw)
        let color = s.color.resolve(ink)
        let peak = min(1, 0.28 * clampIntensity(s.intensity))
        let band = max(4, s.width * rect.width)
        let tall = hypot(rect.width, rect.height) + band
        let lean = CGFloat(tan(s.angle * .pi / 180)) * rect.height / 2
        let travel = rect.width + band * 2 + abs(lean) * 2
        let centerX = rect.minX - band - abs(lean) + CGFloat(eased) * travel
        var glossy = ctx
        glossy.translateBy(x: centerX, y: rect.midY)
        glossy.rotate(by: .degrees(s.angle))
        let strip = CGRect(x: -band / 2, y: -tall / 2, width: band, height: tall)
        glossy.fill(Path(strip), with: .linearGradient(Gradient(stops: [.init(color: color.opacity(0), location: 0),
                                                                          .init(color: color.opacity(peak * 0.5), location: 0.35),
                                                                          .init(color: color.opacity(peak), location: 0.5),
                                                                          .init(color: color.opacity(peak * 0.5), location: 0.65),
                                                                          .init(color: color.opacity(0), location: 1)]),
                                                         startPoint: CGPoint(x: -band / 2, y: 0), endPoint: CGPoint(x: band / 2, y: 0)))
    }

    // MARK: Caustics

    private static func caustics(_ c: SceneryLayer.Caustics, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        let color = c.color.resolve(ink)
        let intensity = clampIntensity(c.intensity)
        let scale = max(12, c.scale)
        let w = time * c.speed * 2 * .pi
        switch c.style {
        case .web:
            var net = Path()
            let step: CGFloat = 10
            // Two families of wavy lines crossing at an angle make the moving net.
            var row = 0
            var baseY = rect.minY - scale
            while baseY <= rect.maxY + scale {
                var x = rect.minX - step
                var first = true
                while x <= rect.maxX + step {
                    let wave = sin(Double(x / scale) * 1.7 + w + Double(row) * 1.3) * 0.32 + sin(Double(x / scale) * 3.1 - w * 1.4 + Double(row) * 0.7) * 0.14
                    let point = CGPoint(x: x, y: baseY + CGFloat(wave) * scale)
                    if first { net.move(to: point); first = false } else { net.addLine(to: point) }
                    x += step
                }
                baseY += scale * 0.8
                row += 1
            }
            var column = 0
            var baseX = rect.minX - scale
            while baseX <= rect.maxX + scale {
                var y = rect.minY - step
                var first = true
                while y <= rect.maxY + step {
                    let wave = sin(Double(y / scale) * 1.5 - w * 0.9 + Double(column) * 1.1) * 0.36 + sin(Double(y / scale) * 2.7 + w * 1.2 + Double(column)) * 0.12
                    let point = CGPoint(x: baseX + CGFloat(wave) * scale + (y - rect.minY) * 0.25, y: y)
                    if first { net.move(to: point); first = false } else { net.addLine(to: point) }
                    y += step
                }
                baseX += scale * 0.9
                column += 1
            }
            ctx.stroke(net, with: .color(color.opacity(min(1, 0.09 * intensity))), lineWidth: c.lineWidth * 3.5)
            ctx.stroke(net, with: .color(color.opacity(min(1, 0.32 * intensity))), style: StrokeStyle(lineWidth: c.lineWidth, lineCap: .round, lineJoin: .round))
        case .rings:
            var random = SeededRandom(c.seed)
            let sources = max(1, Int(rect.width * rect.height / (scale * scale * 9)))
            for _ in 0..<min(sources, 24) {
                let center = CGPoint(x: rect.minX + random.range(0, 1) * rect.width, y: rect.minY + random.range(0, 1) * rect.height)
                let phase = random.unit()
                for ring in 0..<2 {
                    let age = (time * c.speed + phase + Double(ring) * 0.5).truncatingRemainder(dividingBy: 1)
                    let radius = CGFloat(age) * scale * 2.2 + 2
                    let alpha = (1 - age) * (1 - age) * 0.5 * intensity
                    ctx.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius * 0.62, width: radius * 2, height: radius * 1.24)),
                               with: .color(color.opacity(min(1, alpha))), lineWidth: c.lineWidth)
                }
            }
        }
    }

    // MARK: Pulse

    private static func pulse(_ p: SceneryLayer.Pulse, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        let color = p.color.resolve(ink)
        let breath = p.period > 0 ? 0.5 - 0.5 * cos(time / p.period * 2 * .pi) : 0
        let alpha = min(1, max(0, (p.low + (p.high - p.low) * breath) * clampIntensity(p.intensity)))
        switch p.style {
        case .vignette:
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let reach = hypot(rect.width, rect.height) / 2
            let inner = 0.62 - 0.14 * breath
            ctx.fill(Path(rect), with: .radialGradient(Gradient(stops: [.init(color: color.opacity(0), location: inner),
                                                                        .init(color: color.opacity(alpha), location: 1)]),
                                                       center: center, startRadius: 0, endRadius: reach))
        case .glow:
            let center = CGPoint(x: rect.minX + p.center.x * rect.width, y: rect.minY + p.center.y * rect.height)
            let radius = p.radius * max(rect.width, rect.height) * CGFloat(0.9 + 0.12 * breath)
            ctx.fill(Path(rect), with: .radialGradient(Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.4), color.opacity(0)]),
                                                       center: center, startRadius: 0, endRadius: radius))
        }
    }

    // MARK: Fog

    private static func fog(_ f: SceneryLayer.Fog, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard !f.colors.isEmpty else { return }
        let colors = f.colors.map { $0.resolve(ink) }
        let strength = min(1, 0.5 * clampIntensity(f.intensity))
        var random = SeededRandom(f.seed)
        let bands = max(1, min(6, f.bands))
        for band in 0..<bands {
            let along = bands == 1 ? 0.5 : CGFloat(band) / CGFloat(bands - 1)
            let y0 = rect.minY + rect.height * (f.centerY + (along - 0.5) * f.spread)
            let pace = 0.6 + random.unit() * 0.8
            let color = colors[band % colors.count]
            for _ in 0..<max(1, min(10, f.puffs)) {
                let wide = rect.width * random.range(0.22, 0.42)
                let tall = rect.height * f.thickness * random.range(0.7, 1.2)
                let span = rect.width + wide * 2
                let phase = random.unit() * 2 * .pi
                let x = wrap(rect.minX - wide + random.range(0, 1) * span + CGFloat(time * f.speed * pace), rect.minX - wide, span)
                let y = y0 + random.range(-0.35, 0.35) * tall + CGFloat(sin(time * 0.35 + phase)) * tall * 0.12
                var puff = ctx
                puff.translateBy(x: x, y: y)
                puff.scaleBy(x: 1, y: tall / wide)
                puff.fill(Path(ellipseIn: CGRect(x: -wide, y: -wide, width: wide * 2, height: wide * 2)),
                          with: .radialGradient(Gradient(colors: [color.opacity(strength), color.opacity(strength * 0.45), color.opacity(0)]),
                                                center: .zero, startRadius: 0, endRadius: wide))
            }
        }
    }

    // MARK: Pattern

    private static func pattern(_ p: SceneryLayer.Pattern, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        let color = p.color.resolve(ink).opacity(min(1, clampIntensity(p.intensity)))
        let spacing = max(4, p.spacing)
        let reach = hypot(rect.width, rect.height) / 2 + spacing * 2
        let shift = CGFloat((time * p.speed).truncatingRemainder(dividingBy: Double(spacing)))
        var turned = ctx
        turned.translateBy(x: rect.midX, y: rect.midY)
        turned.rotate(by: .degrees(p.angle))
        var lines = Path()
        switch p.style {
        case .stripes:
            var x = -reach + shift
            while x <= reach {
                lines.move(to: CGPoint(x: x, y: -reach))
                lines.addLine(to: CGPoint(x: x, y: reach))
                x += spacing
            }
            turned.stroke(lines, with: .color(color), lineWidth: p.lineWidth)
        case .chevrons:
            let width = spacing * 1.4
            var y = -reach + shift
            while y <= reach {
                var x = -reach
                lines.move(to: CGPoint(x: x, y: y))
                var up = false
                while x <= reach {
                    x += width / 2
                    lines.addLine(to: CGPoint(x: x, y: y + (up ? 0 : spacing * 0.45)))
                    up.toggle()
                }
                y += spacing
            }
            turned.stroke(lines, with: .color(color), style: StrokeStyle(lineWidth: p.lineWidth, lineJoin: .miter))
        case .grid:
            var x = -reach + shift
            while x <= reach {
                lines.move(to: CGPoint(x: x, y: -reach)); lines.addLine(to: CGPoint(x: x, y: reach))
                x += spacing
            }
            var y = -reach + shift
            while y <= reach {
                lines.move(to: CGPoint(x: -reach, y: y)); lines.addLine(to: CGPoint(x: reach, y: y))
                y += spacing
            }
            turned.stroke(lines, with: .color(color), lineWidth: p.lineWidth)
        case .dots:
            var dots = Path()
            var y = -reach + shift
            var row = 0
            while y <= reach {
                var x = -reach + shift + (row % 2 == 0 ? 0 : spacing / 2)
                while x <= reach {
                    dots.addEllipse(in: CGRect(x: x - p.lineWidth / 2, y: y - p.lineWidth / 2, width: p.lineWidth, height: p.lineWidth))
                    x += spacing
                }
                y += spacing
                row += 1
            }
            turned.fill(dots, with: .color(color))
        }
    }

    // MARK: Sunburst

    private static func sunburst(_ s: SceneryLayer.Sunburst, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        let color = s.color.resolve(ink)
        let center = CGPoint(x: rect.minX + s.center.x * rect.width, y: rect.minY + s.center.y * rect.height)
        let reach = s.reach * max(rect.width, rect.height)
        let rays = max(2, min(64, s.rays))
        let slice = 2 * Double.pi / Double(rays)
        let turn = time * s.speed * .pi / 180
        var wedges = Path()
        for ray in 0..<rays {
            let a0 = turn + Double(ray) * slice
            let a1 = a0 + slice * max(0.05, min(0.95, s.spread))
            wedges.move(to: center)
            wedges.addLine(to: CGPoint(x: center.x + CGFloat(cos(a0)) * reach, y: center.y + CGFloat(sin(a0)) * reach))
            wedges.addLine(to: CGPoint(x: center.x + CGFloat(cos(a1)) * reach, y: center.y + CGFloat(sin(a1)) * reach))
            wedges.closeSubpath()
        }
        let alpha = min(1, 0.45 * clampIntensity(s.intensity))
        ctx.fill(wedges, with: .radialGradient(Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.45), color.opacity(0)]),
                                               center: center, startRadius: 0, endRadius: reach))
    }

    // MARK: CRT

    private static func crt(_ c: SceneryLayer.CRT, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        let intensity = clampIntensity(c.intensity)
        if c.flicker > 0 {
            // Brightness wavers every frame (seeded per frame, so it's the same every run), and now and then the tube dips.
            let frame = Int(floor(time * 24))
            let noise = hash01(c.seed, frame)
            let slow = 0.5 + 0.5 * sin(time * 2 * .pi * 0.7)
            let lift = min(1, c.flicker) * (0.025 + 0.06 * noise * (0.4 + 0.6 * slow)) * intensity
            ctx.fill(Path(rect), with: .color(c.veil.resolve(ink).opacity(min(0.5, lift))))
            if hash01(c.seed ^ 0xD1, frame) < 0.06 {
                ctx.fill(Path(rect), with: .color(.black.opacity(min(0.5, 0.14 * min(1, c.flicker) * intensity))))
            }
        }
        guard c.glitchEvery > 0, !c.colors.isEmpty else { return }
        let colors = c.colors.map { $0.resolve(ink) }
        let slot = Int(floor(time / c.glitchEvery))
        for index in (slot - 1)...slot {
            var random = SeededRandom(c.seed &+ UInt64(bitPattern: Int64(index)) &* 0x51_7CC1)
            let start = Double(index) * c.glitchEvery + random.unit() * c.glitchEvery * 0.6
            let elapsed = time - start
            guard elapsed >= 0, elapsed < max(0.05, c.glitchLength) else { continue }
            // The bars jump every frame of the glitch.
            let frame = Int(floor(elapsed * 30))
            var jump = SeededRandom(c.seed &+ UInt64(index &* 977 &+ frame &* 131 &+ 7))
            for _ in 0..<3 {
                let y = rect.minY + jump.range(0, 1) * rect.height
                let tall = jump.range(2, 12)
                let shift = jump.range(6, 26) * (jump.unit() < 0.5 ? -1 : 1)
                let bar = CGRect(x: rect.minX, y: y, width: rect.width, height: tall)
                ctx.fill(Path(bar.offsetBy(dx: shift, dy: 0)), with: .color(colors[0].opacity(min(1, 0.32 * intensity))))
                ctx.fill(Path(bar.offsetBy(dx: -shift, dy: 1)), with: .color(colors[colors.count > 1 ? 1 : 0].opacity(min(1, 0.32 * intensity))))
                ctx.fill(Path(CGRect(x: rect.minX, y: y + tall / 2, width: rect.width, height: 0.75)), with: .color(.white.opacity(min(1, 0.35 * intensity))))
            }
        }
    }

    // MARK: Lava lamp

    private static func lavaLamp(_ l: SceneryLayer.LavaLamp, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard !l.colors.isEmpty, l.count > 0 else { return }
        let colors = l.colors.map { $0.resolve(ink) }
        var random = SeededRandom(l.seed)
        struct Blob { var center: CGPoint; var radius: CGFloat; var lamp: Int }
        var blobs: [Blob] = []
        for index in 0..<min(l.count, 16) {
            let radius = rect.width * random.range(l.minRadius, l.maxRadius)
            let baseX = random.range(0.15, 0.85)
            let baseY = random.range(0.25, 0.75)
            let phase = random.unit() * 2 * .pi
            let pace = 0.7 + random.unit() * 0.6
            let cycle = time * l.speed * pace * 2 * .pi + phase
            let x = rect.minX + (baseX + CGFloat(sin(cycle * 0.63)) * 0.1) * rect.width
            let y = rect.minY + (baseY + CGFloat(sin(cycle)) * l.travel * 0.5) * rect.height
            let swell = 1 + 0.12 * CGFloat(sin(cycle * 1.7))
            blobs.append(Blob(center: CGPoint(x: x, y: y), radius: radius * swell, lamp: index % colors.count))
        }
        let strength = max(0, min(1, l.intensity))
        for (lamp, color) in colors.enumerated() {
            var layer = ctx
            // Blur, then keep only what's above half: overlapping blobs melt into one edge (the filters apply last-added first).
            layer.addFilter(.alphaThreshold(min: 0.5, color: color.opacity(strength)))
            layer.addFilter(.blur(radius: max(2, l.softness)))
            layer.drawLayer { inner in
                for blob in blobs where blob.lamp == lamp {
                    inner.fill(Path(ellipseIn: CGRect(x: blob.center.x - blob.radius, y: blob.center.y - blob.radius,
                                                      width: blob.radius * 2, height: blob.radius * 2)), with: .color(.black))
                }
            }
        }
    }

    // MARK: Equaliser

    private static func equalizer(_ e: SceneryLayer.Equalizer, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard !e.colors.isEmpty else { return }
        let colors = e.colors.map { $0.resolve(ink).opacity(min(1, clampIntensity(e.intensity))) }
        let gradientColors = colors.count == 1 ? [colors[0], colors[0]] : colors
        var random = SeededRandom(e.seed)
        let pace = time * e.speed
        switch e.style {
        case .bars:
            let count = max(2, min(80, e.bars))
            let barWidth = max(1, (rect.width - e.gap * CGFloat(count - 1)) / CGFloat(count))
            var shapes = Path()
            for bar in 0..<count {
                let f1 = 2.1 + random.unit() * 2.4, f2 = 3.3 + random.unit() * 3.1, f3 = 5.2 + random.unit() * 4
                let p1 = random.unit() * 6.3, p2 = random.unit() * 6.3, p3 = random.unit() * 6.3
                let level = 0.12 + 0.88 * abs(0.5 * sin(pace * f1 + p1) + 0.32 * sin(pace * f2 + p2) + 0.18 * sin(pace * f3 + p3))
                let height = CGFloat(min(1, level)) * e.height * rect.height
                let x = rect.minX + CGFloat(bar) * (barWidth + e.gap)
                if e.segments > 0 {
                    let block = e.height * rect.height / CGFloat(e.segments)
                    let lit = Int(ceil(height / block))
                    for segment in 0..<lit {
                        shapes.addRect(CGRect(x: x, y: rect.maxY - CGFloat(segment + 1) * block + 1, width: barWidth, height: max(1, block - 1.5)))
                    }
                } else {
                    shapes.addRect(CGRect(x: x, y: rect.maxY - height, width: barWidth, height: height))
                }
            }
            ctx.fill(shapes, with: .linearGradient(Gradient(colors: gradientColors), startPoint: CGPoint(x: 0, y: rect.maxY),
                                                   endPoint: CGPoint(x: 0, y: rect.maxY - e.height * rect.height)))
        case .wave:
            let p1 = random.unit() * 6.3, p2 = random.unit() * 6.3
            var line = Path()
            var fill = Path()
            let mid = rect.midY
            let amplitude = rect.height * e.height * 0.5
            let step: CGFloat = 4
            var x = rect.minX
            fill.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            while x <= rect.maxX + step {
                let u = Double((x - rect.minX) / max(1, rect.width))
                let envelope = 0.55 + 0.45 * sin(pace * 0.9 + u * 3.1)
                let value = (0.6 * sin(u * 14 + pace * 3.2 + p1) + 0.4 * sin(u * 29 - pace * 4.7 + p2)) * envelope
                let point = CGPoint(x: x, y: mid - CGFloat(value) * amplitude)
                if x == rect.minX { line.move(to: point) } else { line.addLine(to: point) }
                fill.addLine(to: point)
                x += step
            }
            fill.addLine(to: CGPoint(x: rect.maxX + step, y: rect.maxY))
            fill.closeSubpath()
            let across = Gradient(colors: gradientColors)
            ctx.fill(fill, with: .linearGradient(Gradient(colors: gradientColors.map { $0.opacity(0.22) }), startPoint: CGPoint(x: rect.minX, y: 0),
                                                 endPoint: CGPoint(x: rect.maxX, y: 0)))
            ctx.stroke(line, with: .linearGradient(across, startPoint: CGPoint(x: rect.minX, y: 0), endPoint: CGPoint(x: rect.maxX, y: 0)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
    }

    // MARK: Edge chase

    private static func edgeChase(_ e: SceneryLayer.EdgeChase, _ rect: CGRect, _ ctx: inout GraphicsContext, _ ink: Ink, _ time: Double) {
        guard !e.colors.isEmpty else { return }
        let colors = e.colors.map { $0.resolve(ink) }
        let inset = e.inset + e.width / 2
        let edgeRect = rect.insetBy(dx: inset, dy: inset)
        guard edgeRect.width > 0, edgeRect.height > 0 else { return }
        let radius = max(0, min((e.cornerRadius ?? .infinity) - inset, min(edgeRect.width, edgeRect.height) / 2))
        let edge = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: edgeRect)
        let intensity = clampIntensity(e.intensity)
        let lights = max(1, min(8, e.lights))
        let length = Double(max(0.01, min(0.5, e.length)))
        for light in 0..<lights {
            let raw = (time * e.speed + Double(light) / Double(lights)).truncatingRemainder(dividingBy: 1)
            let head = raw < 0 ? raw + 1 : raw
            let color = colors[light % colors.count]
            // The tail in five pieces, fading toward its end; a wide faint stroke under the bright one for a glow.
            for piece in 0..<5 {
                let from = head - length * Double(5 - piece) / 5
                let to = head - length * Double(4 - piece) / 5
                let alpha = min(1, intensity * (0.25 + 0.75 * Double(piece + 1) / 5))
                for (a, b) in segments(from: from, to: to) {
                    let part = edge.trimmedPath(from: a, to: b)
                    ctx.stroke(part, with: .color(color.opacity(alpha * 0.28)), style: StrokeStyle(lineWidth: e.width * 3, lineCap: .round))
                    ctx.stroke(part, with: .color(color.opacity(alpha)), style: StrokeStyle(lineWidth: e.width, lineCap: .round))
                }
            }
        }
    }

    /// A stretch of the edge from `from` to `to` (fractions, either may be under 0), split where it passes the start.
    private static func segments(from: Double, to: Double) -> [(CGFloat, CGFloat)] {
        let a = from - floor(from), b = to - floor(from)
        if b <= 1 { return [(CGFloat(a), CGFloat(b))] }
        return [(CGFloat(a), 1), (0, CGFloat(b - 1))]
    }
}
