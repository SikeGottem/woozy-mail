// Step 6 completion effects, drawn one frame at a time: fireworks, an ink strike with splatter, a rubber stamp, a shockwave, a shattering row, a score pop, a neon flicker-out, a paper tear, a panel flash and a wave down the list.
import SwiftUI
import WoozyTodoCore

enum EffectsPainter {
    // swiftlint:disable:next cyclomatic_complexity
    static func draw(_ effect: CompletionEffect, t: Double, frames: EffectFrames, seed: UInt64, colors: [Color], ink: Ink, context: GraphicsContext) {
        guard t >= 0, t < 1, !colors.isEmpty else { return }
        let intensity = max(0, min(1.5, effect.intensity))
        var random = SeededRandom(seed ^ 0xF1_2E)
        switch effect.kind {
        case .fireworks: fireworks(effect, t, frames, &random, colors, intensity, context)
        case .inkStrike: inkStrike(effect, t, frames, &random, colors, intensity, context)
        case .stamp: stamp(effect, t, frames, &random, colors, intensity, ink, context)
        case .shockwave: shockwave(effect, t, frames, colors, intensity, context)
        case .shatter: shatter(effect, t, frames, &random, colors, intensity, context)
        case .scorePop: scorePop(effect, t, frames, colors, intensity, ink, context)
        case .neonFlicker: neonFlicker(effect, t, frames, seed, colors, intensity, context)
        case .paperTear: paperTear(effect, t, frames, &random, colors, intensity, ink, context)
        case .flash: flash(t, frames, colors, intensity, context)
        case .wave: wave(effect, t, frames, colors, intensity, context)
        default: break
        }
    }

    private static func easeOut(_ t: Double, _ power: Double = 3) -> Double { 1 - pow(1 - max(0, min(1, t)), power) }

    /// 1 until `from`, then down to 0 at the end.
    private static func fadeOut(_ t: Double, from: Double) -> Double { t < from ? 1 : max(0, 1 - (t - from) / (1 - from)) }

    // MARK: Fireworks

    private static func fireworks(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ random: inout SeededRandom, _ colors: [Color],
                                  _ intensity: Double, _ ctx: GraphicsContext) {
        let origin = f.origin(e.origin)
        let reach = Double(CompletionEffect.naturalReach(.fireworks) * e.effectiveScale)
        let gravity = e.gravity ?? 30 * Double(e.effectiveScale)
        let sparks = max(8, min(80, e.count))
        let fade = fadeOut(t, from: 0.5)
        // A white-hot flash at the heart of the burst.
        if t < 0.18 {
            let flash = 1 - t / 0.18
            let radius = CGFloat(6 + 10 * t / 0.18)
            ctx.fill(Path(ellipseIn: CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)),
                     with: .radialGradient(Gradient(colors: [Color.white.opacity(0.9 * flash * min(1, intensity)), colors[0].opacity(0)]),
                                           center: origin, startRadius: 0, endRadius: radius))
        }
        let aim = e.direction.map { $0 * .pi / 180 }
        for index in 0..<sparks {
            var angle = Double(index) / Double(sparks) * 2 * .pi + (random.unit() - 0.5) * 0.25
            if let aim { angle = aim + (angle - .pi) * 0.45 }
            let speed = reach * (0.65 + random.unit() * 0.45)
            let crackle = random.unit()
            let distance = speed * easeOut(t / 0.55)
            let drop = gravity * t * t
            let head = CGPoint(x: origin.x + CGFloat(cos(angle) * distance), y: origin.y + CGFloat(sin(angle) * distance + drop))
            let trail = CGFloat(12 * (1 - t))
            let back = CGPoint(x: head.x - CGFloat(cos(angle)) * trail, y: head.y - CGFloat(sin(angle)) * trail - CGFloat(drop) * 0.15)
            var alpha = fade * min(1, intensity)
            // Crackle: in the last half each spark blinks, the same way every time.
            if t > 0.5, AmbientPainter.hash01(UInt64(index), Int(t * 40), Int(crackle * 100)) < 0.35 { alpha *= 0.25 }
            let color = colors[index % colors.count]
            var line = Path()
            line.move(to: back)
            line.addLine(to: head)
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(alpha)]), startPoint: back, endPoint: head),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            let dot = CGFloat(1.4 + crackle)
            ctx.fill(Path(ellipseIn: CGRect(x: head.x - dot, y: head.y - dot, width: dot * 2, height: dot * 2)), with: .color(color.opacity(alpha)))
        }
    }

    // MARK: Ink strike

    private static func inkStrike(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ random: inout SeededRandom, _ colors: [Color],
                                  _ intensity: Double, _ ctx: GraphicsContext) {
        let target = f.title ?? f.row.insetBy(dx: 54, dy: 0)
        let draw = easeOut(t / 0.28, 2)
        let alpha = fadeOut(t, from: 0.62) * min(1, intensity)
        let color = colors[0].opacity(alpha)
        let startX = target.minX - 4
        let width = target.width + 8
        let y = target.midY + 1
        let steps = 16
        // A brush line: thicker in the middle of the stroke, tapering at both ends, its edges jittered by the title's seed.
        var top: [CGPoint] = []
        var bottom: [CGPoint] = []
        var wobble: [CGFloat] = []
        for _ in 0...steps { wobble.append(CGFloat(random.unit() - 0.5) * 1.6) }
        for step in 0...steps {
            let u = CGFloat(step) / CGFloat(steps)
            guard Double(u) <= draw else { break }
            let x = startX + width * u
            let thick = 1.8 + 3.2 * sin(.pi * u) + abs(wobble[step]) * 0.5
            let centre = y + wobble[step] - u * 1.5
            top.append(CGPoint(x: x, y: centre - thick / 2))
            bottom.append(CGPoint(x: x, y: centre + thick / 2))
        }
        if top.count > 1 {
            var stroke = Path()
            stroke.addLines(top)
            stroke.addLines(bottom.reversed())
            stroke.closeSubpath()
            ctx.fill(stroke, with: .color(color))
        }
        // Splatter where the pen lifts, flicked forward, appearing as the line reaches its end.
        guard draw >= 0.85 else { return }
        let end = CGPoint(x: startX + width, y: y - 1.5)
        let splats = max(5, min(24, e.count / 2))
        for index in 0..<splats {
            let appear = 0.22 + random.unit() * 0.12
            let pop = easeOut((t - appear) / 0.08)
            guard pop > 0 else { continue }
            let forward = index < splats / 3
            let x = forward ? end.x + random.range(2, 16) : startX + width * random.range(0.55, 1)
            let dy = random.range(-9, 9)
            let radius = random.range(0.7, 2.6) * CGFloat(pop)
            ctx.fill(Path(ellipseIn: CGRect(x: x - radius, y: end.y + dy - radius, width: radius * 2, height: radius * 1.7)), with: .color(color))
        }
        // One drip, running down from the end.
        let drip = easeOut((t - 0.3) / 0.4) * 7
        ctx.fill(Path(roundedRect: CGRect(x: end.x - 3, y: end.y, width: 1.6, height: 2 + drip), cornerRadius: 0.8), with: .color(color))
    }

    // MARK: Stamp

    private static func stamp(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ random: inout SeededRandom, _ colors: [Color],
                              _ intensity: Double, _ ink: Ink, _ ctx: GraphicsContext) {
        let word = (e.text?.isEmpty == false ? e.text! : "DONE")
        let size = 14 * min(1.6, max(0.7, e.scale))
        let color = colors[0]
        let alpha = min(1, t / 0.05) * fadeOut(t, from: 0.74) * min(1, 0.95 * intensity)
        // The thump: from twice its size down past its rest, then settling.
        let scale: Double = t < 0.14 ? 2 - 1.12 * easeOut(t / 0.14, 2) : (t < 0.26 ? 0.88 + 0.12 * easeOut((t - 0.14) / 0.12) : 1)
        let resolved = ctx.resolve(Text(word).font(.system(size: size, weight: .heavy, design: .rounded)).tracking(1.5).foregroundColor(color))
        let textSize = resolved.measure(in: CGSize(width: 400, height: 100))
        let box = CGSize(width: textSize.width + 14, height: textSize.height + 6)
        let row = f.row
        // On the title's trailing end, clear of the row's own buttons (Undo, the date) so it never looks like it covers a control.
        let titleEnd = f.title?.maxX ?? (row.maxX - 90)
        let centre = CGPoint(x: max(row.minX + box.width / 2 + 8, titleEnd - box.width / 2 - 6), y: row.midY)
        var stamp = ctx
        stamp.opacity *= alpha
        stamp.translateBy(x: centre.x, y: centre.y)
        stamp.rotate(by: .degrees(e.direction ?? -9))
        stamp.scaleBy(x: scale, y: scale)
        let frame = CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height)
        // A wash of the surface under it so the word reads over whatever it lands on.
        stamp.fill(Path(roundedRect: frame, cornerRadius: 4), with: .color(ink.surface.opacity(0.75)))
        stamp.stroke(Path(roundedRect: frame, cornerRadius: 4), with: .color(color), lineWidth: 2)
        stamp.stroke(Path(roundedRect: frame.insetBy(dx: 2.5, dy: 2.5), cornerRadius: 2.5), with: .color(color.opacity(0.45)), lineWidth: 0.75)
        stamp.draw(resolved, at: .zero, anchor: .center)
        // Ink specks knocked out on impact.
        if t > 0.12, t < 0.5 {
            let spread = easeOut((t - 0.12) / 0.3)
            for _ in 0..<8 {
                let angle = random.unit() * 2 * .pi
                let distance = CGFloat(spread) * random.range(box.width * 0.55, box.width * 0.85)
                let r = random.range(0.6, 1.5)
                stamp.fill(Path(ellipseIn: CGRect(x: CGFloat(cos(angle)) * distance - r, y: CGFloat(sin(angle)) * distance * 0.5 - r, width: r * 2, height: r * 2)),
                           with: .color(color.opacity(1 - spread)))
            }
        }
    }

    // MARK: Shockwave

    private static func shockwave(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ colors: [Color], _ intensity: Double, _ ctx: GraphicsContext) {
        let origin = f.origin(e.origin)
        let bounds = f.clipRect(e.clip) ?? f.panel
        let farthest = [CGPoint(x: bounds.minX, y: bounds.minY), CGPoint(x: bounds.maxX, y: bounds.minY), CGPoint(x: bounds.minX, y: bounds.maxY),
                        CGPoint(x: bounds.maxX, y: bounds.maxY)].map { hypot($0.x - origin.x, $0.y - origin.y) }.max() ?? 300
        let reach = e.reach ?? min(farthest, 900)
        let grow = easeOut(t, 2.2)
        let radius = CGFloat(grow) * reach + 4
        let alpha = (1 - t) * min(1, 0.85 * intensity)
        let circle = CGRect(x: origin.x - radius, y: origin.y - radius, width: radius * 2, height: radius * 2)
        ctx.fill(Path(ellipseIn: circle), with: .radialGradient(Gradient(stops: [.init(color: colors[0].opacity(0), location: 0.55),
                                                                                .init(color: colors[0].opacity(alpha * 0.22), location: 0.97),
                                                                                .init(color: colors[0].opacity(0), location: 1)]),
                                                                center: origin, startRadius: 0, endRadius: radius))
        ctx.stroke(Path(ellipseIn: circle), with: .color(colors[0].opacity(alpha)), lineWidth: CGFloat(5 * (1 - t) + 1))
        let inner = radius * 0.82
        ctx.stroke(Path(ellipseIn: CGRect(x: origin.x - inner, y: origin.y - inner, width: inner * 2, height: inner * 2)),
                   with: .color(colors[colors.count > 1 ? 1 : 0].opacity(alpha * 0.55)), lineWidth: 1.2)
    }

    // MARK: Shatter

    private static func shatter(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ random: inout SeededRandom, _ colors: [Color],
                                _ intensity: Double, _ ctx: GraphicsContext) {
        // The title and its tick, as shards; the whole row with origin .row.
        let target: CGRect = {
            if e.origin == .row { return f.row.insetBy(dx: 10, dy: 4) }
            guard let title = f.title else { return f.row.insetBy(dx: 10, dy: 4) }
            return title.union(f.tick).insetBy(dx: -2, dy: -1)
        }()
        let cell = max(3, 6 * min(1.5, e.scale))
        let columns = max(1, min(80, Int(target.width / cell)))
        let rows = max(1, min(8, Int(target.height / cell)))
        let origin = f.origin(e.origin)
        let gravity = e.gravity ?? 40 * Double(e.effectiveScale)
        let reach = Double(CompletionEffect.naturalReach(.shatter) * e.effectiveScale)
        let aim = e.direction.map { $0 * .pi / 180 }
        for row in 0..<rows {
            for column in 0..<columns {
                let delay = Double(column) / Double(columns) * 0.22 + random.unit() * 0.08
                let local = max(0, min(1, (t - delay) / 0.72))
                let kick = random.unit()
                let spin = (random.unit() - 0.5) * 9
                guard local > 0 else { continue }
                let start = CGPoint(x: target.minX + (CGFloat(column) + 0.5) * cell, y: target.minY + (CGFloat(row) + 0.5) * cell)
                var angle = atan2(Double(start.y - origin.y), Double(start.x - origin.x)) - 0.6 * kick
                if let aim { angle = aim + (kick - 0.5) * 1.2 }
                let distance = reach * (0.4 + 0.6 * kick) * easeOut(local, 2)
                let point = CGPoint(x: start.x + CGFloat(cos(angle) * distance), y: start.y + CGFloat(sin(angle) * distance + gravity * local * local))
                var shard = ctx
                shard.translateBy(x: point.x, y: point.y)
                shard.rotate(by: .radians(spin * local))
                let side = cell * CGFloat(1 - 0.5 * local)
                shard.fill(Path(CGRect(x: -side / 2, y: -side / 2, width: side - 0.6, height: side - 0.6)),
                           with: .color(colors[(row + column) % colors.count].opacity((1 - local) * min(1, intensity))))
            }
        }
    }

    // MARK: Score pop

    private static func scorePop(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ colors: [Color], _ intensity: Double, _ ink: Ink,
                                 _ ctx: GraphicsContext) {
        let words = (e.text?.isEmpty == false ? e.text! : "+1")
        let origin = f.origin(e.origin)
        let rise = Double(e.reach ?? 30 * e.scale)
        let radians = (e.direction ?? -90) * .pi / 180
        let travel = rise * easeOut(t, 2)
        let point = CGPoint(x: origin.x + CGFloat(cos(radians) * travel) + 14, y: origin.y + CGFloat(sin(radians) * travel))
        let pop: Double = t < 0.16 ? 0.5 + 0.75 * easeOut(t / 0.16, 2) : (t < 0.3 ? 1.25 - 0.25 * easeOut((t - 0.16) / 0.14) : 1)
        let alpha = min(1, t / 0.06) * fadeOut(t, from: 0.55) * min(1, intensity)
        let font = Font.system(size: 16 * min(1.6, max(0.7, e.scale)), weight: .black, design: .rounded)
        let outline = ctx.resolve(Text(words).font(font).foregroundColor(ink.surface))
        let face = ctx.resolve(Text(words).font(font).foregroundColor(colors[0]))
        var popped = ctx
        popped.opacity *= alpha
        popped.translateBy(x: point.x, y: point.y)
        popped.scaleBy(x: pop, y: pop)
        // An outline in the surface's colour, so the words read over any row.
        for (dx, dy) in [(-1.2, 0.0), (1.2, 0.0), (0.0, -1.2), (0.0, 1.2), (0.9, 0.9), (-0.9, 0.9), (0.9, -0.9), (-0.9, -0.9)] {
            popped.draw(outline, at: CGPoint(x: dx, y: dy), anchor: .center)
        }
        popped.draw(face, at: .zero, anchor: .center)
    }

    // MARK: Neon flicker

    private static func neonFlicker(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ seed: UInt64, _ colors: [Color], _ intensity: Double,
                                    _ ctx: GraphicsContext) {
        let target = (f.title ?? f.row.insetBy(dx: 54, dy: 6)).insetBy(dx: -6, dy: -3)
        // Lit, then a stutter of seeded on-off frames, a last gasp, and out.
        let frame = Int(t * 42)
        var lit: Double
        switch t {
        case ..<0.14: lit = 1
        case ..<0.62: lit = AmbientPainter.hash01(seed, frame) < 0.4 ? 0.12 : 1
        case ..<0.72: lit = 0.15
        case ..<0.8: lit = 0.8
        default: lit = 0.6 * (1 - (t - 0.8) / 0.2)
        }
        lit *= min(1, intensity)
        let color = colors[0]
        let tube = Path(roundedRect: target, cornerRadius: target.height / 2)
        ctx.stroke(tube, with: .color(color.opacity(0.18 * lit)), lineWidth: 9)
        ctx.stroke(tube, with: .color(color.opacity(0.4 * lit)), lineWidth: 4)
        ctx.stroke(tube, with: .color(color.opacity(lit)), lineWidth: 1.6)
        ctx.stroke(tube, with: .color(Color.white.opacity(0.7 * lit)), lineWidth: 0.6)
    }

    // MARK: Paper tear

    private static func paperTear(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ random: inout SeededRandom, _ colors: [Color],
                                  _ intensity: Double, _ ink: Ink, _ ctx: GraphicsContext) {
        let row = f.row.insetBy(dx: 8, dy: 0)
        let run = easeOut(t / 0.32, 2)
        let alpha = fadeOut(t, from: 0.7) * min(1, intensity)
        // A jagged line across the row's middle, running left to right.
        var points: [CGPoint] = []
        let teeth = max(8, Int(row.width / 9))
        for tooth in 0...teeth {
            let u = CGFloat(tooth) / CGFloat(teeth)
            guard Double(u) <= run else { break }
            points.append(CGPoint(x: row.minX + u * row.width, y: row.midY + (tooth % 2 == 0 ? -1 : 1) * random.range(1.2, 3.4)))
        }
        if points.count > 1 {
            var tear = Path()
            tear.addLines(points)
            ctx.stroke(tear.offsetBy(dx: 0, dy: 1.6), with: .color(ink.shadow.opacity(0.35 * alpha)), lineWidth: 1.4)
            ctx.stroke(tear, with: .color(ink.surface.opacity(alpha)), style: StrokeStyle(lineWidth: 2.4, lineJoin: .miter))
            ctx.stroke(tear.offsetBy(dx: 0, dy: -1.3), with: .color(colors[0].opacity(0.55 * alpha)), lineWidth: 0.6)
        }
        // The trailing corner curls up.
        let curl = easeOut((t - 0.3) / 0.3)
        if curl > 0 {
            let side = CGFloat(curl) * min(16, row.height * 0.45)
            let corner = CGPoint(x: row.maxX, y: row.maxY)
            var fold = Path()
            fold.move(to: CGPoint(x: corner.x - side, y: corner.y))
            fold.addLine(to: CGPoint(x: corner.x, y: corner.y - side))
            fold.addLine(to: CGPoint(x: corner.x - side, y: corner.y - side))
            fold.closeSubpath()
            ctx.fill(fold.offsetBy(dx: -1, dy: 1), with: .color(ink.shadow.opacity(0.3 * alpha)))
            ctx.fill(fold, with: .color(ink.surface.opacity(alpha)))
            ctx.stroke(fold, with: .color(colors[0].opacity(0.5 * alpha)), lineWidth: 0.6)
        }
        // Flecks of paper dropping out of the tear.
        let flecks = max(4, min(20, e.count / 2))
        let gravity = e.gravity ?? 28
        for _ in 0..<flecks {
            let at = random.unit()
            let start = 0.1 + at * 0.3
            let local = (t - start) / 0.6
            let size = random.range(1.2, 2.8)
            let drift = random.range(-6, 6)
            guard local > 0, local < 1 else { continue }
            let x = row.minX + CGFloat(at) * row.width + drift * CGFloat(local)
            let y = row.midY + CGFloat(gravity * local * local) + 2
            var fleck = ctx
            fleck.translateBy(x: x, y: y)
            fleck.rotate(by: .radians(local * 5 + at * 3))
            fleck.fill(Path { path in
                path.move(to: CGPoint(x: -size, y: 0)); path.addLine(to: CGPoint(x: size, y: -size * 0.4)); path.addLine(to: CGPoint(x: 0, y: size))
                path.closeSubpath()
            }, with: .color(colors[colors.count > 1 ? 1 : 0].opacity((1 - local) * alpha)))
        }
    }

    // MARK: Flash

    private static func flash(_ t: Double, _ f: EffectFrames, _ colors: [Color], _ intensity: Double, _ ctx: GraphicsContext) {
        let rise = 0.08
        let level = t < rise ? t / rise : pow(1 - (t - rise) / (1 - rise), 2)
        // Never above 30%: decoration, not a strobe.
        let alpha = min(0.3, 0.16 * intensity) * level
        ctx.fill(Path(f.panel), with: .color(colors[0].opacity(alpha)))
    }

    // MARK: Wave

    private static func wave(_ e: CompletionEffect, _ t: Double, _ f: EffectFrames, _ colors: [Color], _ intensity: Double, _ ctx: GraphicsContext) {
        let bounds = f.clipRect(e.clip) ?? f.panel
        let upward = (e.direction ?? 90) < 0
        let start = f.row.midY
        let end = upward ? bounds.minY - 20 : bounds.maxY + 20
        let move = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
        let y = start + (end - start) * CGFloat(move)
        let band: CGFloat = 26 * min(1.6, max(0.6, e.scale))
        let alpha = min(1, 0.45 * intensity) * (1 - t * 0.6)
        var shape = Path()
        let step: CGFloat = 12
        var x = bounds.minX
        var top: [CGPoint] = []
        var bottom: [CGPoint] = []
        while x <= bounds.maxX + step {
            let wobble = CGFloat(sin(Double(x) / 28 + t * 9)) * 4
            top.append(CGPoint(x: x, y: y - band / 2 + wobble))
            bottom.append(CGPoint(x: x, y: y + band / 2 + wobble))
            x += step
        }
        shape.addLines(top)
        shape.addLines(bottom.reversed())
        shape.closeSubpath()
        ctx.fill(shape, with: .linearGradient(Gradient(stops: [.init(color: colors[0].opacity(0), location: 0),
                                                               .init(color: colors[0].opacity(alpha), location: 0.5),
                                                               .init(color: colors[0].opacity(0), location: 1)]),
                                              startPoint: CGPoint(x: 0, y: y - band / 2 - 4), endPoint: CGPoint(x: 0, y: y + band / 2 + 4)))
        var crest = Path()
        crest.addLines(top.map { CGPoint(x: $0.x, y: $0.y + band / 2) })
        ctx.stroke(crest, with: .color(colors[colors.count > 1 ? 1 : 0].opacity(alpha * 1.6)), lineWidth: 1)
    }
}
