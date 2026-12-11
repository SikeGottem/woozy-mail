// Theme scenery: the decorative layers a theme draws behind the panel's and the pill's content (gradients, grids, ruled paper, scanlines, stars, aurora, a synthwave horizon, grain, an LCD pixel matrix, drifting blobs, and step 6's ambient kinds in AmbientScenery.swift), parallax, and the one pair of Canvases per surface that draws them.
import SwiftUI
import WoozyTodoCore

// MARK: - Colour and placement

/// A colour a theme gives per appearance, or one of the theme's own ink roles.
enum SceneryColor: Equatable {
    case fixed(light: Color, dark: Color)
    /// A role from the theme's resolved ink, such as `\.accent` or `\.surface`.
    case ink(KeyPath<Ink, Color>)

    /// The same colour in light and dark.
    static func same(_ color: Color) -> SceneryColor { .fixed(light: color, dark: color) }

    func resolve(_ ink: Ink) -> Color {
        switch self {
        case .fixed(let light, let dark): ink.isDark ? dark : light
        case .ink(let role): ink[keyPath: role]
        }
    }
}

/// A gradient stop: a colour at a location from 0 to 1.
struct SceneryStop: Equatable {
    var color: SceneryColor
    var location: Double

    init(_ color: SceneryColor, _ location: Double) {
        self.color = color
        self.location = location
    }
}

/// Where a layer draws, as fractions of the surface: x, y, width, height from 0 to 1. `.full` is the whole surface.
/// The panel's height changes with its list, so anything that must sit at a fixed place (a moon by the heading, a horizon along the
/// foot) belongs in a band of fixed points: `.topBand(140)` is the top 140 pt however tall the panel is, `.bottomBand(160)` the foot.
struct SceneryRegion: Equatable {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var width: CGFloat = 1
    var height: CGFloat = 1
    /// A height in points instead of a fraction, measured down from the top or up from the bottom.
    var points: CGFloat?
    var fromBottom = false

    static let full = SceneryRegion()
    /// The bottom part of the surface, `fraction` of its height.
    static func bottom(_ fraction: CGFloat) -> SceneryRegion { SceneryRegion(x: 0, y: 1 - fraction, width: 1, height: fraction) }
    static func top(_ fraction: CGFloat) -> SceneryRegion { SceneryRegion(x: 0, y: 0, width: 1, height: fraction) }
    /// The top `points` of the surface, full width.
    static func topBand(_ points: CGFloat) -> SceneryRegion { SceneryRegion(points: points) }
    /// The bottom `points` of the surface, full width.
    static func bottomBand(_ points: CGFloat) -> SceneryRegion { SceneryRegion(points: points, fromBottom: true) }

    func rect(in bounds: CGRect) -> CGRect {
        let left = bounds.minX + x * bounds.width
        if let points {
            let tall = min(points, bounds.height)
            return CGRect(x: left, y: fromBottom ? bounds.maxY - tall : bounds.minY, width: width * bounds.width, height: tall)
        }
        return CGRect(x: left, y: bounds.minY + y * bounds.height, width: width * bounds.width, height: height * bounds.height)
    }
}

/// How a layer mixes with what's under it.
enum SceneryBlend: Equatable {
    case normal, plusLighter, screen, multiply, overlay, softLight

    var mode: GraphicsContext.BlendMode {
        switch self {
        case .normal: .normal
        case .plusLighter: .plusLighter
        case .screen: .screen
        case .multiply: .multiply
        case .overlay: .overlay
        case .softLight: .softLight
        }
    }
}

// MARK: - Layers

/// One decorative layer. `opacity` scales the whole layer; `region` places and sizes it; `blend` mixes it with what's below.
struct SceneryLayer: Equatable {
    var kind: Kind
    var opacity: Double = 1
    var region: SceneryRegion = .full
    var blend: SceneryBlend = .normal
    /// The theme's promise that this layer only ever draws where no words sit (a moon beside the heading, a sun below the last row).
    /// The contrast test leaves such layers out when it checks the drawn scenery against `ThemeScenery.extremes`, so keep this for
    /// small, deliberately placed decoration and check it by eye at every list length.
    var clearOfWords = false
    /// Step 6: points this layer shifts against the pointer while it is over the surface (0, the default, never moves). 4 to 14 reads as
    /// depth; give far layers less than near ones. Only while ambient motion runs; stills never shift.
    var parallax: CGFloat = 0

    init(_ kind: Kind, opacity: Double = 1, region: SceneryRegion = .full, blend: SceneryBlend = .normal, clearOfWords: Bool = false,
         parallax: CGFloat = 0) {
        self.kind = kind
        self.opacity = opacity
        self.region = region
        self.blend = blend
        self.clearOfWords = clearOfWords
        self.parallax = parallax
    }

    enum Kind: Equatable {
        /// Multi-stop linear gradient. `angle` in degrees: 90 runs top to bottom, 0 leading to trailing, 135 top-leading to bottom-trailing.
        case linearGradient(stops: [SceneryStop], angle: Double)
        /// Multi-stop radial gradient around `center` (in the region), out to `radius` x the region's longer side.
        case radialGradient(stops: [SceneryStop], center: UnitPoint, radius: CGFloat)
        case grid(Grid)
        /// A dot at every `spacing` points, `size` across.
        case dotGrid(spacing: CGFloat, size: CGFloat, color: SceneryColor)
        case ruledLines(Ruled)
        case scanlines(Scanlines)
        case starfield(Starfield)
        case aurora(Aurora)
        case horizon(Horizon)
        case grain(Grain)
        /// A fine LCD pixel grid: lines every `pitch` points, `lineWidth` wide, in `color` (usually a darker tone of the surface).
        case pixelMatrix(pitch: CGFloat, lineWidth: CGFloat, color: SceneryColor)
        case blobs(Blobs)
        // Step 6: ambient kinds that are clearly alive (their parameter types are in `AmbientScenery.swift`).
        /// Rain, snow, embers, petals, leaves, bubbles, pixel sparks, glyph rain or chalk dust, drifting across the region.
        case particles(Particles)
        /// Streaks of light crossing the region at seeded moments.
        case shootingStars(ShootingStars)
        /// A band of gloss sweeping across the surface every few seconds.
        case sheen(Sheen)
        /// Water light: a moving web of bright lines, or rings spreading from seeded points.
        case caustics(Caustics)
        /// A breathing vignette, or a glow swelling and settling.
        case pulse(Pulse)
        /// Soft clouds or fog bands drifting sideways.
        case fog(Fog)
        /// Stripes, chevrons, a grid or dots scrolling slowly.
        case pattern(Pattern)
        /// Rays turning slowly around a centre.
        case sunburst(Sunburst)
        /// A tube's brightness flicker and an occasional glitch bar.
        case crt(CRT)
        /// Lava-lamp blobs that merge and part as they rise and fall.
        case lavaLamp(LavaLamp)
        /// An equaliser strip: bars or a waveform moving.
        case equalizer(Equalizer)
        /// Lights running around the surface's edge.
        case edgeChase(EdgeChase)
    }

    /// Square grid paper. `majorEvery` > 0 draws every nth line heavier (`majorWidth`, `majorColor` or the same colour).
    struct Grid: Equatable {
        var spacing: CGFloat = 16
        var lineWidth: CGFloat = 0.5
        var color: SceneryColor
        var majorEvery = 0
        var majorWidth: CGFloat = 1
        var majorColor: SceneryColor?
    }

    /// Notebook paper: horizontal rules every row (or `spacing`), and an optional vertical margin line.
    struct Ruled: Equatable {
        var color: SceneryColor
        var lineWidth: CGFloat = 0.75
        /// Nil: one rule per row, `StageGeometry.rowHeight` apart.
        var spacing: CGFloat?
        /// Where the first rule falls from the surface's top. Nil: under the first Today row's words, worked out from the theme's rhythm.
        /// Rows sit where the list puts them and the list scrolls, so this lines up with Today's first rows on a typical open, not always.
        var offset: CGFloat?
        /// A vertical margin line `marginX` points in from the leading edge.
        var margin: SceneryColor?
        var marginX: CGFloat = 46
        var marginWidth: CGFloat = 1
    }

    /// CRT scanlines: a dark line every `spacing` points. `vignette` 0 to 1 darkens the corners like a tube. `roll` > 0 sends a faint
    /// bright band down the screen at that many points per second (animated).
    struct Scanlines: Equatable {
        var spacing: CGFloat = 3
        var lineWidth: CGFloat = 1
        var color: SceneryColor = .same(.black)
        var vignette: Double = 0
        var roll: Double = 0
    }

    /// Seeded stars. `twinkle` is the fraction that slowly breathe (animated when > 0 and `twinkleSpeed` > 0). An optional crescent moon.
    struct Starfield: Equatable {
        var count = 60
        var seed: UInt64 = 1
        var colors: [SceneryColor]
        var minSize: CGFloat = 0.6
        var maxSize: CGFloat = 1.8
        var twinkle: Double = 0.3
        /// Breaths per second. Keep it slow: 0.1 to 0.5.
        var twinkleSpeed: Double = 0.25
        var moon: Moon?
        /// Scales every star's brightness, 0 to 1. A bright dot beside small words can read as punctuation ("1.1"): keep stars that
        /// fall where the list's words are at 0.35 or less, and put bright ones in a band (`.topBand`) or the margins.
        var brightness: Double = 1
        /// Step 6: how far a twinkling star dims at the bottom of its breath, 0 to 1. 0.45 (the default) is step 4's gentle breath;
        /// 0.85 to 1 makes it go nearly out and come back, which is what reads at normal viewing size.
        var twinkleDepth: Double = 0.45
        /// Step 6: how much a twinkling star swells at the top of its breath, as a fraction of its size (0, the default, none). 0.4 to 0.8.
        var twinkleFlare: CGFloat = 0
    }

    /// A crescent: a disc with a second, offset disc cut out of it. `phase` 0 is a thin crescent, 1 a full moon.
    struct Moon: Equatable {
        var center = UnitPoint(x: 0.82, y: 0.14)
        var radius: CGFloat = 14
        var color: SceneryColor
        var phase: Double = 0.35
        /// A soft halo, 0 to 1.
        var glow: Double = 0.4
    }

    /// Soft bands of colour drifting slowly across, like the northern lights. Animated when `speed` > 0.
    struct Aurora: Equatable {
        var colors: [SceneryColor]
        /// Where the bands sit, as a fraction of the region's height.
        var centerY: CGFloat = 0.3
        /// How far a band waves up and down, as a fraction of the region's height.
        var amplitude: CGFloat = 0.08
        /// How thick a band is, as a fraction of the region's height.
        var thickness: CGFloat = 0.22
        var blur: CGFloat = 18
        /// Drift cycles per second. 0.02 to 0.08 reads as slow and calm.
        var speed: Double = 0.04
    }

    /// A synthwave horizon: a banded sun sinking behind a perspective grid that recedes to the horizon. Animated when `scroll` > 0
    /// (grid rows per second moving toward the viewer).
    struct Horizon: Equatable {
        var sunTop: SceneryColor
        var sunBottom: SceneryColor
        /// The horizon line, as a fraction of the region's height.
        var horizonY: CGFloat = 0.45
        /// The sun's radius as a fraction of the region's width.
        var sunRadius: CGFloat = 0.2
        var sunX: CGFloat = 0.5
        /// Gaps cut across the sun's lower half.
        var sunBands = 5
        var gridColor: SceneryColor
        var lineWidth: CGFloat = 1
        /// Rays fanning out from the vanishing point.
        var rays = 14
        /// Cross lines between the horizon and the bottom.
        var rows = 7
        var scroll: Double = 0
        /// A soft glow along the horizon, 0 to 1.
        var glow: Double = 0.5
    }

    /// Seeded, static texture: paper speckle, chalk dust, or a newsprint halftone.
    struct Grain: Equatable {
        enum Style: Equatable {
            /// Tiny round specks scattered at random.
            case speckle
            /// Larger, very faint smudges with soft edges.
            case dust
            /// A regular screen of dots on a 45 degree grid that grow toward the bottom, like newsprint shading.
            case halftone
        }
        var style: Style = .speckle
        /// Specks per 1000 square points (speckle, dust), or the screen's pitch in points (halftone).
        var density: Double = 6
        var minSize: CGFloat = 0.5
        var maxSize: CGFloat = 1.4
        var colors: [SceneryColor]
        var seed: UInt64 = 7
    }

    /// Soft round lights. `bokeh` draws crisp discs with a faint ring instead of soft glows. Animated when `speed` > 0 (drift cycles per second).
    struct Blobs: Equatable {
        var count = 5
        var seed: UInt64 = 3
        var colors: [SceneryColor]
        /// Radii as fractions of the region's width.
        var minRadius: CGFloat = 0.12
        var maxRadius: CGFloat = 0.3
        var speed: Double = 0.03
        var bokeh = false
        /// Step 6: how far each blob wanders, as a fraction of the region (0.06, the default, is step 4's). 0.15 to 0.3 is clearly moving.
        var drift: CGFloat = 0.06
    }

    /// Whether this layer moves, and so needs the ambient clock.
    var isAnimated: Bool {
        switch kind {
        case .scanlines(let s): s.roll > 0
        case .starfield(let s): s.twinkle > 0 && s.twinkleSpeed > 0
        case .aurora(let a): a.speed > 0
        case .horizon(let h): h.scroll > 0
        case .blobs(let b): b.speed > 0
        default: ambientIsAnimated ?? false
        }
    }

    /// The frame rate this layer needs while it moves. Slow drifts need few frames; a scrolling grid needs more to look smooth.
    var framesPerSecond: Double {
        switch kind {
        case .starfield: 12
        case .aurora, .blobs: 15
        case .scanlines, .horizon: 24
        default: ambientFramesPerSecond ?? 0
        }
    }
}

/// A flat tint laid over all the scenery and under the words, so they keep their contrast over the busiest part.
struct SceneryScrim: Equatable {
    var color: SceneryColor = .ink(\.surface)
    var opacity: Double

    init(_ color: SceneryColor = .ink(\.surface), opacity: Double) {
        self.color = color
        self.opacity = opacity
    }
}

/// A theme's scenery. Empty lists draw nothing, exactly as before step 4.
struct ThemeScenery: Equatable {
    /// Bottom first, drawn over the surface's fill and under the content, clipped to the surface's shape. Put animated layers last:
    /// everything from the first animated layer up is redrawn on each frame, everything under it is drawn once.
    var panel: [SceneryLayer] = []
    /// The pill's own, simpler list. Keep it to two or three layers: the pill is 44 pt tall.
    var pill: [SceneryLayer] = []
    var scrim: SceneryScrim?
    /// The lightest and darkest colours the scenery reaches under the words (before the scrim), per appearance. Text contrast is
    /// checked against the scrim laid over each of these, so name the extremes honestly: the test also renders the scenery (without
    /// `clearOfWords` layers), averages it over 8 pt squares (a star or a grid line is smaller than a letter, and averages out; a glow or
    /// a band does not), and checks every square falls between them.
    var extremes: [SceneryColor] = []

    static let none = ThemeScenery()

    var isEmpty: Bool { panel.isEmpty && pill.isEmpty }

    /// Some layer shifts with the pointer, so the stage reports where it is (`View.sceneryPointerSource()`).
    var wantsPointer: Bool { (panel + pill).contains { $0.parallax != 0 } }

    func layers(_ form: SurfaceForm) -> [SceneryLayer] { form == .panel ? panel : pill }
}

// MARK: - Ambient clock

/// Whether ambient motion may run, and the time a still frame is drawn at. Animated layers and completion effects read it.
struct AmbientState: Equatable {
    /// Motion is allowed: the surface is on screen and not covered, the screen isn't locked or asleep, Reduce Motion is off and the
    /// "Theme animations" preference is on. False draws still frames.
    var running = false
    /// Seconds: the moment a still frame shows. The snapshot renderer's `--time` sets it.
    var stillTime: Double = 0
    /// Effects allowed at all (the preference and Reduce Motion); `running` additionally needs the surface on screen.
    var effects = false
}

extension EnvironmentValues {
    @Entry var ambient = AmbientState()
}

enum AmbientClock {
    /// Ambient layers never ask for more than this. One frame rate for a surface: the highest any of its moving layers needs.
    static let maxFPS: Double = 24

    static func fps(_ layers: some Collection<SceneryLayer>) -> Double {
        min(maxFPS, layers.map(\.framesPerSecond).max() ?? 0)
    }

    /// Seconds for a frame's date, wrapped every hour so the numbers stay small.
    static func seconds(_ date: Date) -> Double {
        date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600)
    }
}

// MARK: - The view

/// One surface's scenery: the static layers in one Canvas, drawn once, and the moving ones (from the first animated layer up) in a
/// Canvas under a low-rate `TimelineView` that only runs while ambient motion is allowed. Scenery is dropped entirely under Increase
/// Contrast and Reduce Transparency.
struct SceneryView: View {
    let layers: [SceneryLayer]
    var scrim: SceneryScrim?
    /// The surface's own rect inside this view (the live stage is bigger than the pill or panel it draws). Nil: the whole view, as in
    /// stills, so regions are fractions of the surface itself in both.
    var frame: CGRect?
    @Environment(\.ink) private var ink
    @Environment(\.ambient) private var ambient

    var body: some View {
        let content = SceneryLayersView(layers: layers, scrim: scrim, frameOrigin: frame?.origin ?? .zero, ink: ink, ambient: ambient)
        Group {
            if let frame {
                content
                    .frame(width: max(0, frame.width), height: max(0, frame.height))
                    .offset(x: frame.minX, y: frame.minY)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                content
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Partitions scenery into static non-parallax, static parallax, and animated canvases so hover pointer moves only redraw layers with
/// `parallax != 0`, and never invalidate static layers with `parallax == 0`.
private struct SceneryLayersView: View {
    let layers: [SceneryLayer]
    let scrim: SceneryScrim?
    let frameOrigin: CGPoint
    let ink: Ink
    let ambient: AmbientState

    private struct StillRun {
        let wantsParallax: Bool
        let layers: [SceneryLayer]
    }

    private static func partitionStill(_ still: [SceneryLayer]) -> [StillRun] {
        var runs: [StillRun] = []
        for layer in still {
            let parallax = layer.parallax != 0
            if let last = runs.last, last.wantsParallax == parallax {
                runs[runs.count - 1] = StillRun(wantsParallax: parallax, layers: last.layers + [layer])
            } else {
                runs.append(StillRun(wantsParallax: parallax, layers: [layer]))
            }
        }
        return runs
    }

    var body: some View {
        let split = layers.firstIndex(where: \.isAnimated) ?? layers.count
        let stillRuns = Self.partitionStill(Array(layers[..<split]))
        let moving = Array(layers[split...])
        ZStack {
            ForEach(Array(stillRuns.enumerated()), id: \.offset) { _, run in
                if run.wantsParallax {
                    ParallaxSceneryCanvas(layers: run.layers, frameOrigin: frameOrigin, ink: ink, running: ambient.running)
                } else {
                    StaticSceneryCanvas(layers: run.layers, ink: ink)
                }
            }
            if !moving.isEmpty {
                if ambient.running {
                    if moving.contains(where: { $0.parallax != 0 }) {
                        ParallaxAnimatedSceneryCanvas(layers: moving, frameOrigin: frameOrigin, ink: ink)
                    } else {
                        AnimatedSceneryCanvas(layers: moving, ink: ink)
                    }
                } else {
                    StillTimeSceneryCanvas(layers: moving, ink: ink, time: ambient.stillTime)
                }
            }
            if let scrim { scrim.color.resolve(ink).opacity(scrim.opacity) }
        }
    }
}

private struct StaticSceneryCanvas: View {
    let layers: [SceneryLayer]
    let ink: Ink

    var body: some View {
        Canvas { context, size in
            SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: 0)
        }
    }
}

private struct ParallaxSceneryCanvas: View {
    let layers: [SceneryLayer]
    let frameOrigin: CGPoint
    let ink: Ink
    let running: Bool
    @Environment(\.sceneryPointer) private var pointer

    var body: some View {
        let localPointer = running ? pointer.map { CGPoint(x: $0.x - frameOrigin.x, y: $0.y - frameOrigin.y) } : nil
        Canvas { context, size in
            SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: 0, pointer: localPointer)
        }
    }
}

private struct AnimatedSceneryCanvas: View {
    let layers: [SceneryLayer]
    let ink: Ink

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / max(1, AmbientClock.fps(layers)))) { timeline in
            Canvas { context, size in
                SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink,
                                    time: AmbientClock.seconds(timeline.date))
            }
        }
    }
}

private struct ParallaxAnimatedSceneryCanvas: View {
    let layers: [SceneryLayer]
    let frameOrigin: CGPoint
    let ink: Ink
    @Environment(\.sceneryPointer) private var pointer

    var body: some View {
        let localPointer = pointer.map { CGPoint(x: $0.x - frameOrigin.x, y: $0.y - frameOrigin.y) }
        TimelineView(.animation(minimumInterval: 1 / max(1, AmbientClock.fps(layers)))) { timeline in
            Canvas { context, size in
                SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink,
                                    time: AmbientClock.seconds(timeline.date), pointer: localPointer)
            }
        }
    }
}

private struct StillTimeSceneryCanvas: View {
    let layers: [SceneryLayer]
    let ink: Ink
    let time: Double

    var body: some View {
        Canvas { context, size in
            SceneryPainter.draw(layers, in: CGRect(origin: .zero, size: size), context: context, ink: ink, time: time)
        }
    }
}

// MARK: - Drawing

/// A small, fast, seeded random source, so stars and grain land in the same place every time.
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// 0 up to 1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ low: CGFloat, _ high: CGFloat) -> CGFloat { low + CGFloat(unit()) * (high - low) }

    /// A stable seed from words: the same title gives the same number on every launch (Swift's own hash is randomised per launch).
    static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }
}

enum SceneryPainter {
    /// `pointer` is where the pointer is, in the same coordinates as `bounds` (nil: not over the surface, or a still): layers with a
    /// `parallax` shift against it.
    static func draw(_ layers: [SceneryLayer], in bounds: CGRect, context: GraphicsContext, ink: Ink, time: Double, pointer: CGPoint? = nil) {
        for layer in layers {
            var ctx = context
            ctx.opacity = layer.opacity
            ctx.blendMode = layer.blend.mode
            let rect = layer.region.rect(in: bounds)
            ctx.clip(to: Path(rect))
            if layer.parallax != 0, rect.width > 0, rect.height > 0 {
                if let pointer, bounds.width > 0, bounds.height > 0 {
                    let shift = parallaxShift(pointer: pointer, bounds: bounds, amount: layer.parallax)
                    ctx.translateBy(x: shift.width, y: shift.height)
                }
                // Always drawn a touch larger about its centre (pointer or not, so nothing jumps when the pointer arrives), so the
                // shifted layer never shows a bare edge inside its clip.
                let grow = 1 + 2 * abs(layer.parallax) / min(rect.width, rect.height)
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.scaleBy(x: grow, y: grow)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
            }
            draw(layer.kind, in: rect, surface: bounds, context: &ctx, ink: ink, time: time)
        }
    }

    /// The pointer's offset from the surface's centre, -1 to 1 on each axis, turned into a shift away from it.
    static func parallaxShift(pointer: CGPoint, bounds: CGRect, amount: CGFloat) -> CGSize {
        let dx = max(-1, min(1, (pointer.x - bounds.midX) / (bounds.width / 2)))
        let dy = max(-1, min(1, (pointer.y - bounds.midY) / (bounds.height / 2)))
        return CGSize(width: -dx * amount, height: -dy * amount)
    }

    private static func gradient(_ stops: [SceneryStop], _ ink: Ink) -> Gradient {
        Gradient(stops: stops.map { Gradient.Stop(color: $0.color.resolve(ink), location: $0.location) })
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func draw(_ kind: SceneryLayer.Kind, in rect: CGRect, surface: CGRect, context ctx: inout GraphicsContext, ink: Ink, time: Double) {
        switch kind {
        case .linearGradient(let stops, let angle):
            let radians = angle * .pi / 180
            let dx = cos(radians), dy = sin(radians)
            let half = (abs(dx) * rect.width + abs(dy) * rect.height) / 2
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let start = CGPoint(x: center.x - dx * half, y: center.y - dy * half)
            let end = CGPoint(x: center.x + dx * half, y: center.y + dy * half)
            ctx.fill(Path(rect), with: .linearGradient(gradient(stops, ink), startPoint: start, endPoint: end))

        case .radialGradient(let stops, let center, let radius):
            let point = CGPoint(x: rect.minX + center.x * rect.width, y: rect.minY + center.y * rect.height)
            ctx.fill(Path(rect), with: .radialGradient(gradient(stops, ink), center: point, startRadius: 0, endRadius: radius * max(rect.width, rect.height)))

        case .grid(let grid):
            let spacing = max(2, grid.spacing)
            var minor = Path()
            var major = Path()
            var index = 0
            var x = rect.minX
            while x <= rect.maxX + 0.5 {
                let line = Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) }
                if grid.majorEvery > 0 && index % grid.majorEvery == 0 { major.addPath(line) } else { minor.addPath(line) }
                x += spacing
                index += 1
            }
            index = 0
            var y = rect.minY
            while y <= rect.maxY + 0.5 {
                let line = Path { $0.move(to: CGPoint(x: rect.minX, y: y)); $0.addLine(to: CGPoint(x: rect.maxX, y: y)) }
                if grid.majorEvery > 0 && index % grid.majorEvery == 0 { major.addPath(line) } else { minor.addPath(line) }
                y += spacing
                index += 1
            }
            ctx.stroke(minor, with: .color(grid.color.resolve(ink)), lineWidth: grid.lineWidth)
            if grid.majorEvery > 0 {
                ctx.stroke(major, with: .color((grid.majorColor ?? grid.color).resolve(ink)), lineWidth: grid.majorWidth)
            }

        case .dotGrid(let spacing, let size, let color):
            let step = max(2, spacing)
            var dots = Path()
            var y = rect.minY + step / 2
            while y < rect.maxY {
                var x = rect.minX + step / 2
                while x < rect.maxX {
                    dots.addEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
                    x += step
                }
                y += step
            }
            ctx.fill(dots, with: .color(color.resolve(ink)))

        case .ruledLines(let ruled):
            let spacing = max(8, ruled.spacing ?? StageGeometry.rowHeight)
            // Under the first Today row: the panel's top padding, the heading and its line, the block gap, Today's header and one row.
            let offset = ruled.offset ?? (16 + 28 + 19 + StageGeometry.blockGap + StageGeometry.groupHeaderHeight + StageGeometry.rowHeight)
            var lines = Path()
            var y = surface.minY + offset.truncatingRemainder(dividingBy: spacing)
            while y <= rect.maxY {
                if y >= rect.minY {
                    lines.move(to: CGPoint(x: rect.minX, y: y))
                    lines.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                y += spacing
            }
            ctx.stroke(lines, with: .color(ruled.color.resolve(ink)), lineWidth: ruled.lineWidth)
            if let margin = ruled.margin {
                let x = rect.minX + ruled.marginX
                ctx.stroke(Path { $0.move(to: CGPoint(x: x, y: rect.minY)); $0.addLine(to: CGPoint(x: x, y: rect.maxY)) },
                           with: .color(margin.resolve(ink)), lineWidth: ruled.marginWidth)
            }

        case .scanlines(let scan):
            let spacing = max(1.5, scan.spacing)
            var lines = Path()
            var y = rect.minY
            while y < rect.maxY {
                lines.addRect(CGRect(x: rect.minX, y: y, width: rect.width, height: scan.lineWidth))
                y += spacing
            }
            ctx.fill(lines, with: .color(scan.color.resolve(ink)))
            if scan.roll > 0 {
                // A faint brighter band rolling down the tube.
                let band = rect.height * 0.18
                let travel = rect.height + band
                let top = rect.minY - band + CGFloat((time * scan.roll).truncatingRemainder(dividingBy: Double(travel)))
                let bandRect = CGRect(x: rect.minX, y: top, width: rect.width, height: band)
                ctx.fill(Path(bandRect), with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.06), .white.opacity(0)]),
                                                               startPoint: CGPoint(x: 0, y: bandRect.minY), endPoint: CGPoint(x: 0, y: bandRect.maxY)))
            }
            if scan.vignette > 0 {
                let center = CGPoint(x: rect.midX, y: rect.midY)
                let reach = hypot(rect.width, rect.height) / 2
                ctx.fill(Path(rect), with: .radialGradient(Gradient(stops: [.init(color: .black.opacity(0), location: 0.55),
                                                                            .init(color: .black.opacity(scan.vignette), location: 1)]),
                                                           center: center, startRadius: 0, endRadius: reach))
            }

        case .starfield(let stars):
            guard !stars.colors.isEmpty else { return }
            var random = SeededRandom(stars.seed)
            let colors = stars.colors.map { $0.resolve(ink) }
            for _ in 0..<max(0, stars.count) {
                let x = rect.minX + random.range(0, 1) * rect.width
                let y = rect.minY + random.range(0, 1) * rect.height
                let size = random.range(stars.minSize, stars.maxSize)
                let color = colors[Int(random.next() % UInt64(colors.count))]
                let twinkles = random.unit() < stars.twinkle
                let phase = random.unit() * 2 * .pi
                var alpha = (0.55 + 0.45 * random.unit()) * stars.brightness
                var drawn = size
                if twinkles {
                    let breath = 0.5 + 0.5 * sin(time * stars.twinkleSpeed * 2 * .pi + phase)
                    // Step 4's breath exactly when the depth is its default; deeper breaths go nearly out.
                    if stars.twinkleDepth == 0.45 {
                        alpha *= 0.55 + 0.45 * breath
                    } else {
                        let depth = max(0, min(1, stars.twinkleDepth))
                        alpha *= (1 - depth) + depth * breath
                    }
                    if stars.twinkleFlare > 0 { drawn *= 1 + stars.twinkleFlare * CGFloat(breath * breath) }
                }
                let star = CGRect(x: x - drawn / 2, y: y - drawn / 2, width: drawn, height: drawn)
                ctx.fill(Path(ellipseIn: star), with: .color(color.opacity(alpha)))
                // The brightest few get a tiny cross of light.
                if size > stars.maxSize * 0.85 {
                    var glint = Path()
                    glint.move(to: CGPoint(x: x - drawn * 1.6, y: y)); glint.addLine(to: CGPoint(x: x + drawn * 1.6, y: y))
                    glint.move(to: CGPoint(x: x, y: y - drawn * 1.6)); glint.addLine(to: CGPoint(x: x, y: y + drawn * 1.6))
                    ctx.stroke(glint, with: .color(color.opacity(alpha * 0.45)), lineWidth: 0.5)
                }
            }
            if let moon = stars.moon {
                let center = CGPoint(x: rect.minX + moon.center.x * rect.width, y: rect.minY + moon.center.y * rect.height)
                let color = moon.color.resolve(ink)
                if moon.glow > 0 {
                    ctx.fill(Path(ellipseIn: CGRect(x: center.x - moon.radius * 3, y: center.y - moon.radius * 3, width: moon.radius * 6, height: moon.radius * 6)),
                             with: .radialGradient(Gradient(colors: [color.opacity(0.35 * moon.glow), color.opacity(0)]), center: center,
                                                   startRadius: moon.radius * 0.8, endRadius: moon.radius * 3))
                }
                let disc = CGRect(x: center.x - moon.radius, y: center.y - moon.radius, width: moon.radius * 2, height: moon.radius * 2)
                let crescent = ctx
                crescent.drawLayer { layer in
                    layer.fill(Path(ellipseIn: disc), with: .color(color))
                    if moon.phase < 1 {
                        // The bite: an offset disc cut away. Phase 0 leaves a thin sliver, 1 nothing.
                        let shift = moon.radius * (0.35 + 1.25 * CGFloat(moon.phase))
                        layer.blendMode = .destinationOut
                        layer.fill(Path(ellipseIn: disc.offsetBy(dx: shift, dy: -moon.radius * 0.18)), with: .color(.black))
                    }
                }
            }

        case .aurora(let aurora):
            guard !aurora.colors.isEmpty else { return }
            var soft = ctx
            soft.addFilter(.blur(radius: aurora.blur))
            for (index, sceneryColor) in aurora.colors.enumerated() {
                let color = sceneryColor.resolve(ink)
                let phase = Double(index) * 1.7 + time * aurora.speed * 2 * .pi
                let centre = rect.minY + rect.height * (aurora.centerY + CGFloat(index) * aurora.thickness * 0.45)
                let thick = rect.height * aurora.thickness
                var band = Path()
                let steps = 24
                var top: [CGPoint] = []
                var bottom: [CGPoint] = []
                for step in 0...steps {
                    let u = CGFloat(step) / CGFloat(steps)
                    let x = rect.minX - 20 + u * (rect.width + 40)
                    let wave = sin(Double(u) * 2.4 * .pi + phase) * 0.6 + sin(Double(u) * 5.1 * .pi - phase * 1.3) * 0.4
                    let y = centre + CGFloat(wave) * aurora.amplitude * rect.height
                    let swell = 0.6 + 0.4 * CGFloat(sin(Double(u) * 3 * .pi + phase * 0.7))
                    top.append(CGPoint(x: x, y: y - thick * 0.5 * swell))
                    bottom.append(CGPoint(x: x, y: y + thick * 0.5 * swell))
                }
                band.addLines(top)
                band.addLines(bottom.reversed())
                band.closeSubpath()
                soft.fill(band, with: .linearGradient(Gradient(colors: [color.opacity(0), color, color.opacity(0.6), color.opacity(0)]),
                                                      startPoint: CGPoint(x: rect.minX, y: centre - thick), endPoint: CGPoint(x: rect.minX, y: centre + thick)))
            }

        case .horizon(let h):
            let horizon = rect.minY + rect.height * h.horizonY
            let radius = rect.width * h.sunRadius
            let sunCenter = CGPoint(x: rect.minX + rect.width * h.sunX, y: horizon - radius * 0.35)
            // The sun: a top-to-bottom gradient disc, with gaps cut across its lower half, clipped at the horizon.
            var sun = ctx
            sun.clip(to: Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: horizon - rect.minY)))
            sun.drawLayer { layer in
                let disc = CGRect(x: sunCenter.x - radius, y: sunCenter.y - radius, width: radius * 2, height: radius * 2)
                layer.fill(Path(ellipseIn: disc), with: .linearGradient(Gradient(colors: [h.sunTop.resolve(ink), h.sunBottom.resolve(ink)]),
                                                                        startPoint: CGPoint(x: 0, y: disc.minY), endPoint: CGPoint(x: 0, y: disc.maxY)))
                layer.blendMode = .destinationOut
                let bands = max(0, h.sunBands)
                for band in 0..<bands {
                    let t = CGFloat(band) / CGFloat(max(1, bands))
                    let y = sunCenter.y + radius * (0.05 + 0.9 * t)
                    let gap = 1 + 3.5 * t
                    layer.fill(Path(CGRect(x: disc.minX, y: y, width: disc.width, height: gap)), with: .color(.black))
                }
            }
            let grid = h.gridColor.resolve(ink)
            if h.glow > 0 {
                let glowRect = CGRect(x: rect.minX, y: horizon - rect.height * 0.12, width: rect.width, height: rect.height * 0.24)
                ctx.fill(Path(glowRect), with: .linearGradient(Gradient(stops: [.init(color: grid.opacity(0), location: 0),
                                                                                 .init(color: grid.opacity(0.35 * h.glow), location: 0.5),
                                                                                 .init(color: grid.opacity(0), location: 1)]),
                                                               startPoint: CGPoint(x: 0, y: glowRect.minY), endPoint: CGPoint(x: 0, y: glowRect.maxY)))
            }
            // The floor: rays from the vanishing point, and cross lines that bunch up toward the horizon.
            var floor = Path()
            let vanish = CGPoint(x: rect.midX, y: horizon)
            let rays = max(2, h.rays)
            for ray in 0...rays {
                let u = CGFloat(ray) / CGFloat(rays)
                let x = rect.minX - rect.width * 1.2 + u * rect.width * 3.4
                floor.move(to: vanish)
                floor.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            let rows = max(1, h.rows)
            let depth = rect.maxY - horizon
            let shift = (time * h.scroll).truncatingRemainder(dividingBy: 1)
            for row in 0..<(rows + 1) {
                // Perspective: evenly spaced on the ground, so squared toward the viewer.
                let u = (CGFloat(row) + CGFloat(shift)) / CGFloat(rows)
                guard u > 0 else { continue }
                let y = horizon + depth * u * u
                floor.move(to: CGPoint(x: rect.minX, y: y))
                floor.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            floor.move(to: CGPoint(x: rect.minX, y: horizon))
            floor.addLine(to: CGPoint(x: rect.maxX, y: horizon))
            var ground = ctx
            ground.clip(to: Path(CGRect(x: rect.minX, y: horizon, width: rect.width, height: depth)))
            ground.stroke(floor, with: .linearGradient(Gradient(colors: [grid.opacity(0.35), grid]), startPoint: CGPoint(x: 0, y: horizon),
                                                       endPoint: CGPoint(x: 0, y: rect.maxY)), lineWidth: h.lineWidth)

        case .grain(let grain):
            guard !grain.colors.isEmpty else { return }
            var random = SeededRandom(grain.seed)
            let colors = grain.colors.map { $0.resolve(ink) }
            switch grain.style {
            case .speckle, .dust:
                let count = Int(Double(rect.width * rect.height) / 1000 * grain.density)
                var paths = Array(repeating: Path(), count: colors.count)
                for _ in 0..<min(count, 6000) {
                    let size = random.range(grain.minSize, grain.maxSize)
                    let x = rect.minX + random.range(0, 1) * rect.width
                    let y = rect.minY + random.range(0, 1) * rect.height
                    paths[Int(random.next() % UInt64(colors.count))].addEllipse(in: CGRect(x: x, y: y, width: size, height: size * random.range(0.7, 1.3)))
                }
                var target = ctx
                if grain.style == .dust { target.addFilter(.blur(radius: grain.maxSize * 0.4)) }
                for (index, path) in paths.enumerated() { target.fill(path, with: .color(colors[index])) }
            case .halftone:
                let pitch = CGFloat(max(3, grain.density))
                var dots = Path()
                // A 45 degree screen: every other row shifted half a pitch.
                var row = 0
                var y = rect.minY
                while y < rect.maxY + pitch {
                    var x = rect.minX + (row % 2 == 0 ? 0 : pitch / 2)
                    let shade = (y - rect.minY) / max(1, rect.height)
                    let size = grain.minSize + (grain.maxSize - grain.minSize) * shade
                    while x < rect.maxX + pitch {
                        dots.addEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
                        x += pitch
                    }
                    y += pitch / 2
                    row += 1
                }
                ctx.fill(dots, with: .color(colors[0]))
            }

        case .pixelMatrix(let pitch, let lineWidth, let color):
            let step = max(1.5, pitch)
            var grid = Path()
            var x = rect.minX
            while x < rect.maxX {
                grid.addRect(CGRect(x: x, y: rect.minY, width: lineWidth, height: rect.height))
                x += step
            }
            var y = rect.minY
            while y < rect.maxY {
                grid.addRect(CGRect(x: rect.minX, y: y, width: rect.width, height: lineWidth))
                y += step
            }
            ctx.fill(grid, with: .color(color.resolve(ink)))

        case .blobs(let blobs):
            guard !blobs.colors.isEmpty else { return }
            var random = SeededRandom(blobs.seed)
            let colors = blobs.colors.map { $0.resolve(ink) }
            for index in 0..<max(0, blobs.count) {
                let radius = rect.width * random.range(blobs.minRadius, blobs.maxRadius)
                let baseX = random.range(0, 1)
                let baseY = random.range(0, 1)
                let phase = random.unit() * 2 * .pi
                let drift = time * blobs.speed * 2 * .pi + phase
                // Step 4's wander exactly at the default drift; a theme can ask for more.
                let wanderX: CGFloat = blobs.drift == 0.06 ? 0.06 : blobs.drift
                let wanderY: CGFloat = blobs.drift == 0.06 ? 0.05 : blobs.drift * 0.85
                let x = rect.minX + (baseX + CGFloat(sin(drift)) * wanderX) * rect.width
                let y = rect.minY + (baseY + CGFloat(cos(drift * 0.8)) * wanderY) * rect.height
                let color = colors[index % colors.count]
                let disc = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                if blobs.bokeh {
                    ctx.fill(Path(ellipseIn: disc), with: .color(color.opacity(0.5)))
                    ctx.stroke(Path(ellipseIn: disc.insetBy(dx: 0.5, dy: 0.5)), with: .color(color.opacity(0.8)), lineWidth: 1)
                } else {
                    ctx.fill(Path(ellipseIn: disc), with: .radialGradient(Gradient(colors: [color, color.opacity(0)]), center: CGPoint(x: x, y: y),
                                                                          startRadius: 0, endRadius: radius))
                }
            }

        case .particles, .shootingStars, .sheen, .caustics, .pulse, .fog, .pattern, .sunburst, .crt, .lavaLamp, .equalizer, .edgeChase:
            AmbientPainter.draw(kind, in: rect, surface: surface, context: &ctx, ink: ink, time: time)
        }
    }
}
