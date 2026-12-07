// Theme effects: the soft glow a theme can put on accent marks, the heading and the surface edge, and the short decoration played when a task is ticked (confetti, sparkle, ripple, glow pulse, pixel dissolve, a hand-drawn strike, and step 6's fireworks, ink, stamp, shockwave, shatter, score pop, neon, tear, flash and wave), sized, aimed, staged and clipped.
import SwiftUI
import WoozyTodoCore

/// Glow and the completion effect, and (step 6) the theme's motion character, how it arrives on a switch and the pill's own life.
/// `.none` is every theme before step 4.
struct ThemeEffects: Equatable {
    var glow: GlowStyle?
    var completion: CompletionEffect?
    /// Step 6: how rows enter and leave, how the tick answers a press, how hover reads and how counts change. Nil: today's motion.
    var motion: ThemeMotionStyle?
    /// Step 6: how this theme arrives when he switches to it. `.crossfade` is today's 0.22 s fade.
    var arrival: ThemeArrivalStyle = .crossfade
    /// Step 6: the collapsed pill's own life (the working dot's beat). Sheen and chase lights are scenery layers in `scenery.pill`.
    var pill: PillLife = .none

    static let none = ThemeEffects()
}

/// The pill's own ambient life beyond its scenery.
struct PillLife: Equatable {
    /// 0 (off, the default) to 1: the working dot's glow beating once per second of the live timer, in time with its seconds.
    /// 0.5 to 1 is visible; it never runs under Reduce Motion, with theme animations off, or while the window is hidden.
    var beat: Double = 0
    /// The beat's colour (the live dot's own green by default).
    var beatColor: SceneryColor = .ink(\.green)

    static let none = PillLife()
}

/// A soft coloured shadow in the element's own colour, like neon. Dropped under Increase Contrast.
struct GlowStyle: Equatable {
    /// The blur radius, in points. 3 to 10 reads as a glow; past 12 it smears.
    var radius: CGFloat = 6
    /// 0 to 1. 0.5 to 0.9 for neon.
    var opacity: Double = 0.7
    /// Accent-coloured marks: ticks, the numbered header's digits and filled tabs, filled and accent word buttons, the working dot and
    /// timer, the pill's ring or bar.
    var accents = true
    /// The "Today" heading.
    var heading = false
    /// The panel's edge, in `edgeColor`.
    var panelEdge = false
    /// The pill's edge, in `edgeColor`.
    var pillEdge = false
    var edgeColor: SceneryColor = .ink(\.accent)
}

/// Which elements a glow call is for.
enum GlowTarget {
    case accent, heading
}

private struct ThemeGlow: ViewModifier {
    let color: Color
    let target: GlowTarget
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink

    func body(content: Content) -> some View {
        if let glow = theme.effects.glow, !ink.increaseContrast, target == .accent ? glow.accents : glow.heading {
            content
                .shadow(color: color.opacity(glow.opacity), radius: glow.radius)
                .shadow(color: color.opacity(glow.opacity * 0.5), radius: glow.radius * 0.35)
        } else {
            content
        }
    }
}

extension View {
    /// The theme's glow in this colour, when the theme glows this kind of element. Otherwise the view, untouched.
    func themeGlow(_ color: Color, _ target: GlowTarget = .accent) -> some View {
        modifier(ThemeGlow(color: color, target: target))
    }
}

// MARK: - Completion effect

/// The short, non-looping decoration played from the tick mark when he ticks a task. Decoration only: it only ever plays from the
/// explicit completion path (`PanelModel.complete`), never by itself, and never under Reduce Motion or with theme animations off.
struct CompletionEffect: Equatable {
    enum Kind: Equatable {
        /// Pieces thrown up and out from the tick, falling with gravity, in the effect's colours.
        case confetti(ConfettiPiece)
        /// Short rays and four-point stars bursting from the tick.
        case sparkle
        /// One or two rings expanding from the tick and fading.
        case ripple
        /// A soft disc of light swelling at the tick and fading.
        case glowPulse
        /// Square pixels breaking away from the tick and fading out, like an 8-bit pop.
        case pixelDissolve
        /// A pen stroke drawn across the title, left to right, slightly wavy (seeded by the title, so it's the same stroke every time).
        case handStrike
        // Step 6 kinds (drawn in `EffectsPainter.swift`). Each may run up to 1.4 s.
        /// Sparks bursting all ways from the origin with short trails, then drooping and crackling out.
        case fireworks
        /// An ink line struck across the title, with splatter where the pen lifts, then fading.
        case inkStrike
        /// A word (`text`, default "DONE") thumped onto the row like a rubber stamp, held, then faded.
        case stamp
        /// One ring racing out from the origin across the panel (clip `.panel` keeps it inside).
        case shockwave
        /// The row breaking into square shards that fly apart and fall (clip `.row` keeps them in the row).
        case shatter
        /// Words (`text`, default "+1") popping up from the origin and floating away.
        case scorePop
        /// A neon tube round the title lighting, flickering and going out.
        case neonFlicker
        /// A jagged tear running across the row, a corner curling and paper flecks falling.
        case paperTear
        /// The panel flashing once at low strength (never above 30%; always clipped to the panel).
        case flash
        /// A band of light travelling from the row down the list (or up it, with `direction` -90).
        case wave

        /// The step 4 kinds keep their 0.9 s cap; everything after them may run to 1.4 s.
        var isStepSix: Bool {
            switch self {
            case .confetti, .sparkle, .ripple, .glowPulse, .pixelDissolve, .handStrike: false
            default: true
            }
        }
    }

    enum ConfettiPiece: Equatable, CaseIterable {
        case square, circle, star, leaf, pixel
    }

    /// Where an effect starts from.
    enum Origin: Equatable {
        /// The tick mark's centre (step 4's only origin).
        case tick
        /// The title's centre.
        case title
        /// The row's centre.
        case row
    }

    /// What an effect is kept inside. Pixels outside the clip are never touched.
    enum Clip: Equatable {
        /// Nothing (step 4): it may cross neighbouring rows and, in stills, the panel's edge.
        case none
        /// The ticked row only.
        case row
        /// The ticked row's group (its rows and header). Until the list reports group bounds (`completionGroupAnchor`), the panel.
        case group
        /// The panel's body.
        case panel
    }

    /// A second effect that starts `delay` seconds after the first, such as a burst then a fall.
    struct Stage: Equatable {
        var kind: Kind
        /// Seconds after the tick, 0.1 to 0.6.
        var delay: Double = 0.3
        /// Seconds it lasts. The whole effect, first stage and second, never runs past 1.4 s.
        var duration: Double = 0.7
        /// Empty uses the first stage's colours.
        var colors: [SceneryColor] = []
        /// Nil uses the first stage's count.
        var count: Int?
        /// Nil uses the first stage's origin.
        var origin: Origin?
    }

    var kind: Kind
    /// Empty uses the theme's accent, green and amber.
    var colors: [SceneryColor] = []
    /// Seconds, at most 0.9 (1.4 for step 6 kinds and staged effects).
    var duration: Double = 0.75
    /// Pieces, rays or pixels.
    var count = 22
    /// How far it reaches, as a multiple of its natural size (about 60 pt for confetti).
    var scale: CGFloat = 1
    // Step 6: every one of these defaults to step 4's behaviour.
    var origin: Origin = .tick
    /// Points it reaches from its origin, overriding `scale` (nil: `scale` x the kind's natural reach, `CompletionEffect.naturalReach`).
    var reach: CGFloat?
    var clip: Clip = .none
    /// Degrees it's aimed (-90 up, 90 down, 0 toward the trailing side). Nil: the kind's own (confetti and score pops go up, the
    /// wave goes down, the stamp's tilt is -9). For the stamp it's the tilt.
    var direction: Double?
    /// Points a piece falls by the end from gravity alone (confetti's own is 70 x scale; fireworks 30; shatter 40). Negative floats up.
    var gravity: Double?
    /// A second stage, after the first.
    var then: Stage?
    /// The stamp's word and the score pop's text. Decoration only: keep it to a few characters ("DONE", "+1", "OK").
    var text: String?
    /// 0 to 1.5: the strength of the step 6 kinds (flash, wave, shockwave, neon, stamp...). Step 4 kinds ignore it.
    var intensity: Double = 1

    static let maxDuration = 0.9
    /// Step 6 kinds and staged effects.
    static let stagedMaxDuration = 1.4

    var isStaged: Bool { then != nil || kind.isStepSix }
    /// The longest this effect may run.
    var durationCap: Double { isStaged ? Self.stagedMaxDuration : Self.maxDuration }
    /// The first stage's own length.
    var mainDuration: Double { min(durationCap, max(0.2, duration)) }
    /// The whole effect, both stages, capped. This is how long a burst lives.
    var clampedDuration: Double {
        guard let then else { return mainDuration }
        return min(durationCap, max(mainDuration, max(0, then.delay) + max(0.1, then.duration)))
    }

    /// Points each kind reaches at scale 1, so `reach` can size it.
    static func naturalReach(_ kind: Kind) -> CGFloat {
        switch kind {
        case .confetti: 80
        case .sparkle: 30
        case .ripple: 26
        case .glowPulse: 40
        case .pixelDissolve: 22
        case .handStrike, .inkStrike, .neonFlicker, .paperTear, .stamp, .flash: 1
        case .fireworks: 46
        case .shockwave: 300
        case .shatter: 40
        case .scorePop: 30
        case .wave: 300
        }
    }

    /// The multiple of the natural size it's drawn at: `reach` when given, else `scale`.
    var effectiveScale: CGFloat {
        guard let reach, reach > 0 else { return scale }
        let natural = Self.naturalReach(kind)
        return natural > 1 ? reach / natural : scale
    }
}

/// One completion playing, from the moment he ticked.
struct CompletionBurst: Equatable {
    let token: UUID
    let started: Date
    /// The title it decorates, for the hand-drawn strike's seed.
    let title: String
}

/// Where a ticked row's tick and title are, for the effect drawn over the list. Step 6 adds the row's and its group's bounds, when the
/// list reports them (`completionRowAnchor`, `completionGroupAnchor`).
struct CompletionAnchors {
    var tick: Anchor<CGRect>?
    var title: Anchor<CGRect>?
    var row: Anchor<CGRect>?
    var group: Anchor<CGRect>?
}

struct CompletionAnchorKey: SwiftUI.PreferenceKey {
    static let defaultValue: [RowID: CompletionAnchors] = [:]
    static func reduce(value: inout [RowID: CompletionAnchors], nextValue: () -> [RowID: CompletionAnchors]) {
        for (id, next) in nextValue() {
            var merged = value[id] ?? CompletionAnchors()
            if let tick = next.tick { merged.tick = tick }
            if let title = next.title { merged.title = title }
            if let row = next.row { merged.row = row }
            if let group = next.group { merged.group = group }
            value[id] = merged
        }
    }
}

/// Step 6: a row reports its whole bounds while an effect plays on it, so `.row` clips and `.row` origins are exact. Without it the
/// row is the tick's line, `StageGeometry.rowHeight` tall, across the panel.
private struct CompletionRowAnchor: ViewModifier {
    let id: RowID
    let model: PanelModel

    func body(content: Content) -> some View {
        // One view structure whether or not an effect plays, so a row never loses its state when one starts. It adds to the value its
        // own tick and title already put up (`anchorPreference` would replace it), and only while an effect plays.
        let playing = model.completionBursts[id] != nil
        content.transformAnchorPreference(key: CompletionAnchorKey.self, value: .bounds) { value, anchor in
            if playing { value[id, default: CompletionAnchors()].row = anchor }
        }
    }
}

/// Step 6: a group reports its bounds for any of its rows with an effect playing, so `.group` clips are the group.
private struct CompletionGroupAnchor: ViewModifier {
    let rows: [RowID]
    let model: PanelModel

    func body(content: Content) -> some View {
        let playing = rows.filter { model.completionBursts[$0] != nil }
        content.transformAnchorPreference(key: CompletionAnchorKey.self, value: .bounds) { value, anchor in
            for id in playing { value[id, default: CompletionAnchors()].group = anchor }
        }
    }
}

extension View {
    /// On a row's outermost cell (the one the row's frame is reported from).
    func completionRowAnchor(_ id: RowID, model: PanelModel) -> some View { modifier(CompletionRowAnchor(id: id, model: model)) }
    /// On a group's container (header and rows), with the ids of its rows.
    func completionGroupAnchor(rows: [RowID], model: PanelModel) -> some View { modifier(CompletionGroupAnchor(rows: rows, model: model)) }
}

/// Where an effect may draw and start from, all in the effect layer's coordinates.
struct EffectFrames: Equatable {
    var tick: CGRect
    var title: CGRect?
    var row: CGRect
    var group: CGRect?
    var panel: CGRect

    /// The row when the list hasn't reported it: the tick's line, a row tall, across the panel.
    static func derivedRow(tick: CGRect, panel: CGRect) -> CGRect {
        let height = max(StageGeometry.rowHeight, tick.height)
        return CGRect(x: panel.minX, y: tick.midY - height / 2, width: panel.width, height: height)
    }

    func clipRect(_ clip: CompletionEffect.Clip) -> CGRect? {
        switch clip {
        case .none: nil
        case .row: row
        case .group: group ?? panel
        case .panel: panel
        }
    }

    func origin(_ origin: CompletionEffect.Origin) -> CGPoint {
        switch origin {
        case .tick: CGPoint(x: tick.midX, y: tick.midY)
        case .title: title.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: tick.midX, y: tick.midY)
        case .row: CGPoint(x: row.midX, y: row.midY)
        }
    }
}

/// Over the list: every completion playing, at its row's tick. One Canvas per burst, each gone within 0.9 s (1.4 s when staged).
struct CompletionEffectLayer: View {
    let model: PanelModel
    let anchors: [RowID: CompletionAnchors]
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        GeometryReader { proxy in
            if let effect = theme.effects.completion {
                ForEach(Array(model.completionBursts.keys), id: \.self) { id in
                    if let burst = model.completionBursts[id], let tick = anchors[id]?.tick {
                        let tickRect = proxy[tick]
                        let titleRect = anchors[id]?.title.map { proxy[$0] }
                        let panel = CGRect(origin: .zero, size: proxy.size)
                        let frames = EffectFrames(tick: tickRect, title: titleRect,
                                                  row: anchors[id]?.row.map { proxy[$0] } ?? EffectFrames.derivedRow(tick: tickRect, panel: panel),
                                                  group: anchors[id]?.group.map { proxy[$0] }, panel: panel)
                        CompletionEffectView(effect: effect, burst: burst, frames: frames, ink: ink,
                                             still: isSnapshot ? ambient.stillTime : nil)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct CompletionEffectView: View {
    let effect: CompletionEffect
    let burst: CompletionBurst
    let frames: EffectFrames
    let ink: Ink
    /// A still's moment, in seconds since the tick. Nil plays live.
    let still: Double?

    var body: some View {
        if let still {
            canvas(elapsed: still)
        } else {
            TimelineView(.animation(minimumInterval: 1 / 60)) { timeline in
                canvas(elapsed: timeline.date.timeIntervalSince(burst.started))
            }
        }
    }

    private func canvas(elapsed: Double) -> some View {
        let effect = effect
        let frames = frames
        let ink = ink
        let seed = SeededRandom.seed(burst.title)
        return Canvas { context, _ in
            let t = elapsed / effect.clampedDuration
            guard t >= 0, t < 1 else { return }
            CompletionPainter.draw(effect, t: t, frames: frames, seed: seed, ink: ink, context: context)
        }
    }
}

enum CompletionPainter {
    static func colors(_ effect: CompletionEffect, _ ink: Ink) -> [Color] {
        effect.colors.isEmpty ? [ink.accent, ink.green, ink.amber] : effect.colors.map { $0.resolve(ink) }
    }

    /// One frame at `t`, 0 to 1 through the effect, from the tick and title alone (the row is worked out from the tick, the panel is
    /// unbounded).
    static func draw(_ effect: CompletionEffect, t: Double, tick: CGRect, title: CGRect?, seed: UInt64, ink: Ink, context: GraphicsContext) {
        let wide = CGRect(x: -10_000, y: -10_000, width: 20_000, height: 20_000)
        let row = EffectFrames.derivedRow(tick: tick, panel: CGRect(x: tick.minX - 13, y: 0, width: max(240, (title?.maxX ?? tick.maxX) - tick.minX + 40), height: 0))
        draw(effect, t: t, frames: EffectFrames(tick: tick, title: title, row: row, group: nil, panel: wide), seed: seed, ink: ink, context: context)
    }

    /// One frame at `t`, 0 to 1 through the whole effect (both stages), clipped as the effect asks.
    static func draw(_ effect: CompletionEffect, t: Double, frames: EffectFrames, seed: UInt64, ink: Ink, context: GraphicsContext) {
        var context = context
        if effect.kind == .flash {
            context.clip(to: Path(frames.panel))
        } else if let clip = frames.clipRect(effect.clip) {
            context.clip(to: Path(clip))
        }
        guard let stage = effect.then else {
            drawKind(effect, t: t, frames: frames, seed: seed, ink: ink, context: context)
            return
        }
        let elapsed = t * effect.clampedDuration
        let main = elapsed / effect.mainDuration
        if main < 1 { drawKind(effect, t: main, frames: frames, seed: seed, ink: ink, context: context) }
        let length = min(max(0.1, stage.duration), effect.durationCap - max(0, stage.delay))
        let local = (elapsed - max(0, stage.delay)) / max(0.05, length)
        guard local >= 0, local < 1 else { return }
        var second = effect
        second.kind = stage.kind
        second.then = nil
        if !stage.colors.isEmpty { second.colors = stage.colors }
        if let count = stage.count { second.count = count }
        if let origin = stage.origin { second.origin = origin }
        drawKind(second, t: local, frames: frames, seed: seed ^ 0x2_0D, ink: ink, context: context)
    }

    /// One kind at `t`, 0 to 1 through its own stage.
    private static func drawKind(_ effect: CompletionEffect, t: Double, frames: EffectFrames, seed: UInt64, ink: Ink, context: GraphicsContext) {
        if effect.kind.isStepSix {
            EffectsPainter.draw(effect, t: t, frames: frames, seed: seed, colors: colors(effect, ink), ink: ink, context: context)
            return
        }
        let colors = colors(effect, ink)
        let tick = frames.tick
        let title = frames.title
        let origin = frames.origin(effect.origin)
        let ease = 1 - pow(1 - t, 3)
        let fade = t < 0.6 ? 1 : max(0, 1 - (t - 0.6) / 0.4)
        var random = SeededRandom(seed ^ 0x5EED)
        let scale = effect.effectiveScale
        switch effect.kind {
        case .confetti(let piece):
            // Step 4's throw exactly unless the theme aims it or sets its gravity.
            let aim = effect.direction.map { $0 * .pi / 180 } ?? -Double.pi / 2
            let fall = effect.gravity ?? 70 * Double(scale)
            for index in 0..<max(1, effect.count) {
                let angle = aim + (random.unit() - 0.5) * Double.pi * 1.5
                let speed = (40 + random.unit() * 40) * Double(scale)
                let dx = cos(angle) * speed * ease
                let dy = sin(angle) * speed * ease + fall * t * t
                let spin = (random.unit() - 0.5) * 8 * t
                let size = CGFloat(3 + random.unit() * 3) * min(1.4, scale)
                let color = colors[index % colors.count].opacity(fade)
                var piece_ = context
                piece_.translateBy(x: origin.x + dx, y: origin.y + dy)
                piece_.rotate(by: .radians(spin))
                piece_.fill(confettiPath(piece, size: size), with: .color(color))
            }
        case .sparkle:
            let rays = max(4, effect.count / 2)
            for index in 0..<rays {
                let angle = Double(index) / Double(rays) * 2 * .pi + random.unit() * 0.3
                let inner = 8 + 14 * ease * Double(scale)
                let outer = inner + 8 * (1 - t) * Double(scale)
                var ray = Path()
                ray.move(to: CGPoint(x: origin.x + cos(angle) * inner, y: origin.y + sin(angle) * inner))
                ray.addLine(to: CGPoint(x: origin.x + cos(angle) * outer, y: origin.y + sin(angle) * outer))
                context.stroke(ray, with: .color(colors[index % colors.count].opacity(fade)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            }
            for index in 0..<4 {
                let angle = Double(index) * .pi / 2 + .pi / 4 + random.unit()
                let distance = (16 + 10 * random.unit()) * ease * Double(scale)
                let point = CGPoint(x: origin.x + cos(angle) * distance, y: origin.y + sin(angle) * distance)
                let size = CGFloat(5 * (1 - t) + 2)
                context.fill(starPath(center: point, outer: size, inner: size * 0.3, points: 4), with: .color(colors[index % colors.count].opacity(fade)))
            }
        case .ripple:
            for ring in 0..<2 {
                let local = max(0, min(1, (t - Double(ring) * 0.18) / 0.82))
                guard local > 0 else { continue }
                let radius = tick.width / 2 + CGFloat(1 - pow(1 - local, 2)) * 26 * scale
                let alpha = (1 - local) * 0.9
                context.stroke(Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(colors[ring % colors.count].opacity(alpha)), lineWidth: 2 * (1 - local) + 0.5)
            }
        case .glowPulse:
            let swell = t < 0.35 ? t / 0.35 : 1 - (t - 0.35) / 0.65
            let radius = tick.width * (0.8 + 1.6 * ease) * scale
            let color = colors[0]
            context.fill(Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.75 * swell), color.opacity(0)]), center: origin,
                                               startRadius: 0, endRadius: radius))
        case .pixelDissolve:
            let pixel = max(2, tick.width / 6)
            let cells = Int(tick.width / pixel)
            for row in 0..<cells {
                for column in 0..<cells {
                    let delay = random.unit() * 0.4
                    let local = max(0, min(1, (t - delay) / 0.6))
                    let start = CGPoint(x: tick.minX + CGFloat(column) * pixel, y: tick.minY + CGFloat(row) * pixel)
                    let away = CGPoint(x: start.x - origin.x, y: start.y - origin.y)
                    let push = CGFloat(local) * 22 * scale
                    let length = max(1, hypot(away.x, away.y))
                    var point = CGPoint(x: start.x + away.x / length * push, y: start.y + away.y / length * push - CGFloat(local) * 6)
                    if let direction = effect.direction {
                        // Aimed: the pixels stream that way as well as outward.
                        let radians = direction * .pi / 180
                        point.x += CGFloat(cos(radians)) * push * 1.2
                        point.y += CGFloat(sin(radians)) * push * 1.2
                    }
                    if let gravity = effect.gravity { point.y += CGFloat(gravity * local * local) }
                    let alpha = local > 0 ? 1 - local : (t < 0.05 ? 0 : 1)
                    guard alpha > 0.02 else { continue }
                    context.fill(Path(CGRect(x: point.x, y: point.y, width: pixel - 0.5, height: pixel - 0.5)),
                                 with: .color(colors[(row + column) % colors.count].opacity(alpha)))
                }
            }
        case .handStrike:
            guard let title else { return }
            let draw = min(1, t / 0.55)
            var stroke = Path()
            let y = title.midY + 1
            let steps = 18
            let end = title.minX + (title.width + 4) * CGFloat(draw)
            stroke.move(to: CGPoint(x: title.minX - 3, y: y + CGFloat(random.unit() - 0.5) * 2))
            for step in 1...steps {
                let x = title.minX - 3 + (title.width + 6) * CGFloat(step) / CGFloat(steps)
                guard x <= end else { break }
                stroke.addLine(to: CGPoint(x: x, y: y + CGFloat(random.unit() - 0.5) * 3 - CGFloat(step) * 0.12))
            }
            context.stroke(stroke, with: .color(colors[0].opacity(t < 0.8 ? 1 : max(0, 1 - (t - 0.8) / 0.2))),
                           style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        default:
            // Step 6 kinds are drawn by `EffectsPainter` above.
            break
        }
    }

    static func confettiPath(_ piece: CompletionEffect.ConfettiPiece, size: CGFloat) -> Path {
        switch piece {
        case .square: Path(CGRect(x: -size / 2, y: -size / 3, width: size, height: size * 0.66))
        case .circle: Path(ellipseIn: CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        case .star: starPath(center: .zero, outer: size * 0.8, inner: size * 0.35, points: 5)
        case .pixel: Path(CGRect(x: -size / 2, y: -size / 2, width: size, height: size))
        case .leaf:
            Path { path in
                path.move(to: CGPoint(x: -size * 0.7, y: 0))
                path.addQuadCurve(to: CGPoint(x: size * 0.7, y: 0), control: CGPoint(x: 0, y: -size * 0.8))
                path.addQuadCurve(to: CGPoint(x: -size * 0.7, y: 0), control: CGPoint(x: 0, y: size * 0.8))
            }
        }
    }

    static func starPath(center: CGPoint, outer: CGFloat, inner: CGFloat, points: Int) -> Path {
        Path { path in
            for index in 0..<(points * 2) {
                let radius = index % 2 == 0 ? outer : inner
                let angle = Double(index) / Double(points * 2) * 2 * .pi - .pi / 2
                let point = CGPoint(x: center.x + CGFloat(cos(angle)) * radius, y: center.y + CGFloat(sin(angle)) * radius)
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}
