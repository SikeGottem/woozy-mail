// Step 6 motion characters: what a theme's rows, tick, hover, counts and pill dot do when they move (springy, mechanical, floaty, glitch, typewriter and the five step 1 families), as deterministic scripts and the view modifiers and transitions that play them.
import SwiftUI
import WoozyTodoCore

// MARK: - The style a theme picks

/// The character of a theme's motion. Each one has its own entrance, insertion and removal, press, done pop, hover and count change.
enum MotionCharacter: Equatable, CaseIterable {
    /// Classic's: a short rise and fade on a critically damped spring.
    case standard
    /// Slower and softer: a longer rise with a little blur.
    case calm
    /// Quick: slides in from the leading side.
    case snappy
    /// Overshoots a little and settles.
    case bouncy
    /// No travel: a near-instant fade.
    case instant
    /// Grows from small with a clear overshoot, like a spring let go.
    case springy
    /// Stepped: moves in a few hard jumps, like a machine indexing.
    case mechanical
    /// Long and soft: drifts up and sideways out of a blur.
    case floaty
    /// Arrives with a frame or two of offset jitter, then snaps true.
    case glitch
    /// Typed on: revealed leading to trailing in steps, one row after another.
    case typewriter
}

/// What a row does under the pointer.
enum HoverResponse: Equatable, CaseIterable {
    case none
    /// Rises a point or two.
    case lift
    /// Slides a few points toward the trailing side.
    case slide
    /// A band of light sweeps across it once.
    case sweep
    /// A line grows under it from the leading side.
    case underline
    /// A soft glow comes up behind it.
    case glow
}

/// How a count or heading changes value.
enum CountChange: Equatable, CaseIterable {
    /// Old fades out, new fades in.
    case fade
    /// The new number rolls up from below as the old one rolls away.
    case roll
    /// A split-flap: the old number flips away, the new one flips down.
    case flip
    /// The new number appears after a couple of frames, no travel: a mechanical counter's step.
    case step
    /// The new number jitters in with an offset, like a glitch.
    case scramble
}

/// A theme's motion style. Every part has the character's own default; set one only to mix (a mechanical theme that glows on hover).
struct ThemeMotionStyle: Equatable {
    var character: MotionCharacter
    /// Nil: the character's own.
    var hover: HoverResponse?
    /// Nil: the character's own.
    var count: CountChange?
    /// Seconds between rows as the list enters, 0 to 0.1. Nil: the character's own (0 to 0.08).
    var stagger: Double?
    /// 0.5 to 1.5: scales every distance, scale and turn (not timing). 1 is designed to be obvious without being silly.
    var intensity: Double = 1

    init(_ character: MotionCharacter, hover: HoverResponse? = nil, count: CountChange? = nil, stagger: Double? = nil, intensity: Double = 1) {
        self.character = character
        self.hover = hover
        self.count = count
        self.stagger = stagger
        self.intensity = intensity
    }

    var resolvedHover: HoverResponse { hover ?? character.defaultHover }
    var resolvedCount: CountChange { count ?? character.defaultCount }
    var resolvedStagger: Double { max(0, min(0.1, stagger ?? character.defaultStagger)) }
    var k: Double { max(0.3, min(1.5, intensity)) }
}

extension Motion {
    /// The theme's motion style when it may play: nil under Reduce Motion, with theme animations off, and for a theme without one.
    /// Read at each use, like `reduce`.
    static var style: ThemeMotionStyle? {
        reduce || !PreferenceValues.active.themeAnimations ? nil : Theme.active.effects.motion
    }
}

// MARK: - Poses and scripts

/// Everything a motion can do to a view at one moment. `.identity` leaves it exactly as it is.
struct MotionPose: Equatable {
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var scale: CGFloat = 1
    /// Degrees, in the plane.
    var rotation: Double = 0
    /// Degrees about the horizontal axis (a split-flap flip).
    var flip: Double = 0
    var opacity: Double = 1
    var blur: CGFloat = 0
    /// How much of the view shows, leading to trailing, 0 to 1 (a typed reveal).
    var reveal: CGFloat = 1
    /// A hover sweep band's position across the view, 0 to 1; outside that, none.
    var sweep: Double = -1
    /// A hover underline's length, 0 to 1.
    var underline: CGFloat = 0
    /// A hover glow's strength, 0 to 1.
    var glow: Double = 0

    static let identity = MotionPose()

    static func mix(_ a: MotionPose, _ b: MotionPose, _ p: Double) -> MotionPose {
        func m(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(p) }
        func m(_ x: Double, _ y: Double) -> Double { x + (y - x) * p }
        return MotionPose(dx: m(a.dx, b.dx), dy: m(a.dy, b.dy), scale: m(a.scale, b.scale), rotation: m(a.rotation, b.rotation), flip: m(a.flip, b.flip),
                          opacity: m(a.opacity, b.opacity), blur: max(0, m(a.blur, b.blur)), reveal: m(a.reveal, b.reveal),
                          sweep: b.sweep < 0 && a.sweep < 0 ? -1 : m(a.sweep, b.sweep), underline: m(a.underline, b.underline), glow: m(a.glow, b.glow))
    }

    /// Distances, scale and turns scaled by `k` (opacity, reveal and the hover marks are left alone).
    func scaled(_ k: Double) -> MotionPose {
        var pose = self
        pose.dx *= CGFloat(k)
        pose.dy *= CGFloat(k)
        pose.scale = 1 + (scale - 1) * CGFloat(k)
        pose.rotation *= k
        pose.flip *= k
        pose.blur *= CGFloat(k)
        return pose
    }
}

/// A motion as a list of timed moves, evaluated at any moment: the same pose at the same time, every time. That's what makes every
/// character testable and renderable as stills, and lets SwiftUI drive it from a single linear progress value.
struct MotionScript: Equatable {
    enum Curve: Equatable {
        case linear
        case easeOut
        case easeInOut
        /// A damped spring: `damping` under 1 overshoots.
        case spring(response: Double, damping: Double)
        /// Hard jumps: `n` equal steps.
        case steps(Int)
        /// Holds where it was for the segment's length, then is at `to` at once: one frame of a glitch, a held delay.
        case jump
    }

    struct Segment: Equatable {
        var to: MotionPose
        var duration: Double
        var curve: Curve
    }

    var start: MotionPose
    var segments: [Segment]

    static let identity = MotionScript(start: .identity, segments: [])

    var duration: Double { segments.reduce(0) { $0 + max(0, $1.duration) } }
    var end: MotionPose { segments.last?.to ?? start }

    func pose(at time: Double) -> MotionPose {
        var from = start
        var elapsed = max(0, time)
        for segment in segments {
            let length = max(0, segment.duration)
            if elapsed < length {
                return MotionPose.mix(from, segment.to, Self.progress(segment.curve, elapsed, length))
            }
            elapsed -= length
            from = segment.to
        }
        return end
    }

    static func progress(_ curve: Curve, _ time: Double, _ length: Double) -> Double {
        guard length > 0 else { return 1 }
        let u = max(0, min(1, time / length))
        switch curve {
        case .linear: return u
        case .easeOut: return 1 - pow(1 - u, 3)
        case .easeInOut: return u < 0.5 ? 4 * u * u * u : 1 - pow(-2 * u + 2, 3) / 2
        case .jump: return u >= 1 ? 1 : 0
        case .steps(let n):
            let count = Double(max(1, n))
            return min(1, floor(u * count + 1e-9) / count)
        case .spring(let response, let damping):
            let omega = 2 * Double.pi / max(0.05, response)
            let zeta = max(0.05, damping)
            let t = time
            if zeta < 1 {
                let wd = omega * sqrt(1 - zeta * zeta)
                return 1 - exp(-zeta * omega * t) * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
            }
            return 1 - exp(-omega * t) * (1 + omega * t)
        }
    }

    /// The same moves, held at the start for `delay` first.
    func delayed(_ delay: Double) -> MotionScript {
        guard delay > 0 else { return self }
        return MotionScript(start: start, segments: [Segment(to: start, duration: delay, curve: .jump)] + segments)
    }

    func scaled(_ k: Double) -> MotionScript {
        MotionScript(start: start.scaled(k), segments: segments.map { Segment(to: $0.to.scaled(k), duration: $0.duration, curve: $0.curve) })
    }
}

// MARK: - Each character's scripts

extension MotionCharacter {
    var defaultStagger: Double {
        switch self {
        case .standard: 0.025
        case .calm: 0.045
        case .snappy: 0.015
        case .bouncy: 0.035
        case .instant: 0
        case .springy: 0.04
        case .mechanical: 0.06
        case .floaty: 0.07
        case .glitch: 0.02
        case .typewriter: 0.08
        }
    }

    var defaultHover: HoverResponse {
        switch self {
        case .standard, .bouncy, .springy, .floaty: .lift
        case .calm: .glow
        case .snappy, .mechanical: .slide
        case .instant, .typewriter: .underline
        case .glitch: .sweep
        }
    }

    var defaultCount: CountChange {
        switch self {
        case .standard, .snappy, .bouncy, .springy: .roll
        case .calm, .floaty, .instant: .fade
        case .mechanical: .flip
        case .typewriter: .step
        case .glitch: .scramble
        }
    }

    private typealias S = MotionScript.Segment

    /// Each pose for one frame after the start's own frame, then true.
    private static func glitchJumps(_ poses: [MotionPose], frame: Double = 1.0 / 30) -> [MotionScript.Segment] {
        poses.map { S(to: $0, duration: frame, curve: .jump) } + [S(to: .identity, duration: frame, curve: .jump)]
    }

    /// Hidden to in place: a row arriving, in the list's entrance or as it's added.
    var arrival: MotionScript {
        switch self {
        case .standard:
            MotionScript(start: MotionPose(dy: 6, opacity: 0), segments: [S(to: .identity, duration: 0.4, curve: .spring(response: 0.32, damping: 1))])
        case .calm:
            MotionScript(start: MotionPose(dy: 10, opacity: 0, blur: 2), segments: [S(to: .identity, duration: 0.55, curve: .easeOut)])
        case .snappy:
            MotionScript(start: MotionPose(dx: -12, opacity: 0), segments: [S(to: .identity, duration: 0.28, curve: .spring(response: 0.2, damping: 0.85))])
        case .bouncy:
            MotionScript(start: MotionPose(dy: 16, scale: 0.9, opacity: 0),
                         segments: [S(to: .identity, duration: 0.75, curve: .spring(response: 0.42, damping: 0.55))])
        case .instant:
            MotionScript(start: MotionPose(opacity: 0), segments: [S(to: .identity, duration: 0.05, curve: .linear)])
        case .springy:
            MotionScript(start: MotionPose(dy: 10, scale: 0.55, opacity: 0),
                         segments: [S(to: .identity, duration: 0.9, curve: .spring(response: 0.45, damping: 0.42))])
        case .mechanical:
            MotionScript(start: MotionPose(dx: -28, opacity: 0), segments: [S(to: .identity, duration: 0.24, curve: .steps(4))])
        case .floaty:
            MotionScript(start: MotionPose(dx: 8, dy: 22, opacity: 0, blur: 5), segments: [S(to: .identity, duration: 0.95, curve: .easeOut)])
        case .glitch:
            MotionScript(start: MotionPose(dx: 14, opacity: 0.6),
                         segments: Self.glitchJumps([MotionPose(dx: -9, opacity: 0.3), MotionPose(dx: 5, opacity: 1), MotionPose(dx: -2)]))
        case .typewriter:
            MotionScript(start: MotionPose(reveal: 0), segments: [S(to: .identity, duration: 0.36, curve: .steps(10))])
        }
    }

    /// In place to gone: a row leaving.
    var departure: MotionScript {
        switch self {
        case .standard:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dy: -4, opacity: 0), duration: 0.12, curve: .easeOut)])
        case .calm:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dy: -6, opacity: 0, blur: 2), duration: 0.25, curve: .easeOut)])
        case .snappy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dx: 14, opacity: 0), duration: 0.1, curve: .easeOut)])
        case .bouncy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.9, opacity: 0), duration: 0.16, curve: .easeOut)])
        case .instant:
            MotionScript(start: .identity, segments: [S(to: MotionPose(opacity: 0), duration: 0.04, curve: .linear)])
        case .springy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.06), duration: 0.06, curve: .easeOut),
                                                      S(to: MotionPose(scale: 0.5, opacity: 0), duration: 0.14, curve: .easeInOut)])
        case .mechanical:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dx: 28, opacity: 0), duration: 0.16, curve: .steps(3))])
        case .floaty:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dx: 6, dy: -14, opacity: 0, blur: 4), duration: 0.35, curve: .easeOut)])
        case .glitch:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dx: 8, opacity: 0.7), duration: 1.0 / 30, curve: .jump),
                                                      S(to: MotionPose(dx: -12, opacity: 0.35), duration: 1.0 / 30, curve: .jump),
                                                      S(to: MotionPose(opacity: 0), duration: 1.0 / 30, curve: .jump)])
        case .typewriter:
            MotionScript(start: .identity, segments: [S(to: MotionPose(reveal: 0), duration: 0.2, curve: .steps(6))])
        }
    }

    /// In place to pressed (a release plays it backwards).
    var press: MotionScript {
        switch self {
        case .standard: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.96), duration: 0.14, curve: .spring(response: 0.12, damping: 1))])
        case .calm: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.97), duration: 0.2, curve: .easeOut)])
        case .snappy: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.9), duration: 0.12, curve: .spring(response: 0.1, damping: 0.9))])
        case .bouncy: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.86), duration: 0.3, curve: .spring(response: 0.2, damping: 0.5))])
        case .instant: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.94), duration: 0.02, curve: .jump)])
        case .springy: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.78), duration: 0.4, curve: .spring(response: 0.25, damping: 0.4))])
        case .mechanical: MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.88, rotation: -12), duration: 0.12, curve: .steps(3))])
        case .floaty: MotionScript(start: .identity, segments: [S(to: MotionPose(dy: 1.5, scale: 0.94), duration: 0.3, curve: .easeOut)])
        case .glitch:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dx: 2, scale: 0.92), duration: 0.001, curve: .jump),
                                                      S(to: MotionPose(dx: -1.5, scale: 0.92), duration: 1.0 / 30, curve: .jump),
                                                      S(to: MotionPose(scale: 0.92), duration: 1.0 / 30, curve: .jump)])
        case .typewriter: MotionScript(start: .identity, segments: [S(to: MotionPose(dy: 1.2, scale: 0.9), duration: 0.02, curve: .jump)])
        }
    }

    /// The tick's answer when the task becomes done: from in place, out and back to in place.
    var done: MotionScript {
        switch self {
        case .standard:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.12), duration: 0.1, curve: .easeOut),
                                                      S(to: .identity, duration: 0.3, curve: .spring(response: 0.25, damping: 1))])
        case .calm:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.06), duration: 0.2, curve: .easeOut), S(to: .identity, duration: 0.35, curve: .easeInOut)])
        case .snappy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.15), duration: 0.07, curve: .easeOut),
                                                      S(to: .identity, duration: 0.2, curve: .spring(response: 0.15, damping: 0.9))])
        case .bouncy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.28), duration: 0.1, curve: .easeOut),
                                                      S(to: .identity, duration: 0.6, curve: .spring(response: 0.35, damping: 0.45))])
        case .instant:
            .identity
        case .springy:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 1.4), duration: 0.09, curve: .easeOut),
                                                      S(to: .identity, duration: 0.8, curve: .spring(response: 0.4, damping: 0.35))])
        case .mechanical:
            MotionScript(start: .identity, segments: [S(to: MotionPose(scale: 0.85, rotation: 90), duration: 0.18, curve: .steps(3)),
                                                      S(to: .identity, duration: 0.06, curve: .jump)])
        case .floaty:
            MotionScript(start: .identity, segments: [S(to: MotionPose(dy: -4, scale: 1.1), duration: 0.3, curve: .easeOut),
                                                      S(to: .identity, duration: 0.45, curve: .easeInOut)])
        case .glitch:
            MotionScript(start: .identity, segments: Self.glitchJumps([MotionPose(dx: 3, opacity: 0.4), MotionPose(dx: -3), MotionPose(dx: 1, scale: 1.15)], frame: 0.035))
        case .typewriter:
            MotionScript(start: MotionPose(reveal: 0), segments: [S(to: .identity, duration: 0.25, curve: .steps(5))])
        }
    }

    /// The curve a hover uses in this character, and its length.
    private var hoverCurve: (MotionScript.Curve, Double) {
        switch self {
        case .standard: (.spring(response: 0.24, damping: 1), 0.28)
        case .calm: (.easeOut, 0.35)
        case .snappy: (.spring(response: 0.14, damping: 0.9), 0.16)
        case .bouncy: (.spring(response: 0.3, damping: 0.5), 0.5)
        case .instant: (.jump, 0.02)
        case .springy: (.spring(response: 0.32, damping: 0.42), 0.6)
        case .mechanical: (.steps(3), 0.12)
        case .floaty: (.easeOut, 0.45)
        case .glitch: (.steps(2), 0.07)
        case .typewriter: (.steps(6), 0.24)
        }
    }

    static func hoverPose(_ response: HoverResponse) -> MotionPose {
        switch response {
        case .none: .identity
        case .lift: MotionPose(dy: -3)
        case .slide: MotionPose(dx: 4)
        case .sweep: .identity
        case .underline: MotionPose(underline: 1)
        case .glow: MotionPose(glow: 1)
        }
    }

    /// Not hovered to hovered.
    func hoverIn(_ response: HoverResponse) -> MotionScript {
        let (curve, length) = hoverCurve
        if response == .sweep {
            // Once across, then nothing: a sweep never sits on the row.
            return MotionScript(start: MotionPose(sweep: 0), segments: [S(to: MotionPose(sweep: 1), duration: 0.55, curve: self == .glitch ? .steps(6) : .easeInOut),
                                                                        S(to: .identity, duration: 0.001, curve: .jump)])
        }
        var segments = [S(to: Self.hoverPose(response), duration: length, curve: curve)]
        if self == .glitch {
            segments.insert(S(to: MotionPose(dx: 2.5), duration: 1.0 / 30, curve: .jump), at: 0)
        }
        return MotionScript(start: .identity, segments: segments)
    }

    /// Hovered to not hovered.
    func hoverOut(_ response: HoverResponse) -> MotionScript {
        let (curve, length) = hoverCurve
        let from = response == .sweep ? .identity : Self.hoverPose(response)
        // Leaving is quieter than arriving: no overshoot on the way back.
        let back: MotionScript.Curve = if case .spring(let r, _) = curve { .spring(response: r, damping: 1) } else { curve }
        return MotionScript(start: from, segments: [S(to: .identity, duration: length, curve: back)])
    }

    /// A count's old value leaving and new value arriving.
    static func countScripts(_ change: CountChange, character: MotionCharacter) -> (insertion: MotionScript, removal: MotionScript) {
        let springy = character == .springy || character == .bouncy
        let curve: MotionScript.Curve = springy ? .spring(response: 0.32, damping: 0.5) : .spring(response: 0.24, damping: 1)
        switch change {
        case .fade:
            let length = character == .instant ? 0.06 : (character == .calm || character == .floaty ? 0.35 : 0.18)
            return (MotionScript(start: MotionPose(opacity: 0), segments: [S(to: .identity, duration: length, curve: .easeOut)]),
                    MotionScript(start: .identity, segments: [S(to: MotionPose(opacity: 0), duration: length * 0.7, curve: .easeOut)]))
        case .roll:
            return (MotionScript(start: MotionPose(dy: 9, opacity: 0), segments: [S(to: .identity, duration: springy ? 0.55 : 0.3, curve: curve)]),
                    MotionScript(start: .identity, segments: [S(to: MotionPose(dy: -9, opacity: 0), duration: 0.16, curve: .easeOut)]))
        case .flip:
            return (MotionScript(start: MotionPose(flip: -90, opacity: 0), segments: [S(to: MotionPose(flip: -90, opacity: 0), duration: 0.09, curve: .jump),
                                                                                      S(to: .identity, duration: 0.12, curve: .steps(3))]),
                    MotionScript(start: .identity, segments: [S(to: MotionPose(flip: 90, opacity: 0.2), duration: 0.09, curve: .steps(3))]))
        case .step:
            return (MotionScript(start: MotionPose(opacity: 0), segments: [S(to: MotionPose(opacity: 0), duration: 2.0 / 30, curve: .jump),
                                                                            S(to: .identity, duration: 0.001, curve: .jump)]),
                    MotionScript(start: .identity, segments: [S(to: MotionPose(opacity: 0), duration: 0.001, curve: .jump)]))
        case .scramble:
            return (MotionScript(start: MotionPose(dx: 5, opacity: 0.5), segments: glitchJumps([MotionPose(dx: -4, opacity: 0.8), MotionPose(dx: 2)])),
                    MotionScript(start: .identity, segments: [S(to: MotionPose(dx: -6, opacity: 0), duration: 1.0 / 30, curve: .jump)]))
        }
    }

    /// A row's entrance as the list opens: held hidden for its place in the stagger, then arriving.
    func entrance(index: Int, stagger: Double) -> MotionScript {
        arrival.delayed(Double(max(0, min(index, 12))) * stagger)
    }
}

// MARK: - Drawing a pose

/// One 3D transform for the whole pose (move, scale, turn and flip about the centre), so a resting pose is exactly the identity.
private struct PoseGeometry: GeometryEffect {
    var pose: MotionPose

    var animatableData: EmptyAnimatableData {
        get { EmptyAnimatableData() }
        set {}
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard pose.dx != 0 || pose.dy != 0 || pose.scale != 1 || pose.rotation != 0 || pose.flip != 0 else { return ProjectionTransform() }
        var transform = CATransform3DIdentity
        transform.m34 = pose.flip != 0 ? -1 / max(200, size.height * 6) : 0
        transform = CATransform3DTranslate(transform, size.width / 2 + pose.dx, size.height / 2 + pose.dy, 0)
        transform = CATransform3DScale(transform, pose.scale, pose.scale, 1)
        transform = CATransform3DRotate(transform, pose.rotation * .pi / 180, 0, 0, 1)
        transform = CATransform3DRotate(transform, pose.flip * .pi / 180, 1, 0, 0)
        transform = CATransform3DTranslate(transform, -size.width / 2, -size.height / 2, 0)
        return ProjectionTransform(transform)
    }
}

/// The part of a view a typed reveal shows: everything (far past the view's edges, so glows aren't cut) at 1.
struct RevealClip: Shape {
    var fraction: CGFloat

    func path(in rect: CGRect) -> Path {
        let far: CGFloat = 4000
        let width = fraction >= 1 ? rect.width + far * 2 : far + rect.width * max(0, fraction)
        return Path(CGRect(x: rect.minX - far, y: rect.minY - far, width: width, height: rect.height + far * 2))
    }
}

extension View {
    /// The pose applied: identity draws the view exactly as it was.
    func motionPose(_ pose: MotionPose) -> some View {
        modifier(PoseGeometry(pose: pose))
            .opacity(max(0, min(1, pose.opacity)))
            .blur(radius: max(0, pose.blur))
            .clipShape(RevealClip(fraction: pose.reveal))
    }
}

/// A script at a progress from 0 to 1, which SwiftUI animates linearly over the script's length. Transitions and presses use it.
struct PoseAt: ViewModifier, Animatable {
    var progress: Double
    let script: MotionScript

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.motionPose(script.pose(at: max(0, min(1, progress)) * script.duration))
    }
}

/// A one-shot script played each time `plays` goes up by one (animated linearly over the script's length). At rest, a whole number,
/// it shows the script's end.
struct ScriptedPose: ViewModifier, Animatable {
    var plays: Double
    let script: MotionScript

    var animatableData: Double {
        get { plays }
        set { plays = newValue }
    }

    static func local(_ plays: Double) -> Double {
        let fraction = plays - floor(plays)
        return fraction == 0 ? 1 : fraction
    }

    var pose: MotionPose { script.pose(at: Self.local(plays) * script.duration) }

    func body(content: Content) -> some View { content.motionPose(pose) }
}

// MARK: - The modifiers views attach

/// Whether a one-shot may play here: the theme has a style, motion is allowed, and this isn't a still.
private struct MotionGate {
    let theme: Theme
    let ambient: AmbientState
    let isSnapshot: Bool

    var style: ThemeMotionStyle? {
        guard let style = theme.effects.motion, ambient.effects, !Motion.reduce, !isSnapshot else { return nil }
        return style
    }
}

private struct ThemeRowEntrance: ViewModifier {
    let index: Int
    let presented: Bool
    @Environment(\.theme) private var theme
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var plays = 0.0

    func body(content: Content) -> some View {
        let style = MotionGate(theme: theme, ambient: ambient, isSnapshot: isSnapshot).style
        let script = style.map { $0.character.entrance(index: index, stagger: $0.resolvedStagger).scaled($0.k) } ?? .identity
        content
            .modifier(ScriptedPose(plays: plays, script: script))
            .onChange(of: presented) { _, now in
                guard now, style != nil, script.duration > 0 else { return }
                withAnimation(.linear(duration: script.duration)) { plays += 1 }
            }
    }
}

private struct ThemeTickDone: ViewModifier {
    let done: Bool
    @Environment(\.theme) private var theme
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var plays = 0.0

    func body(content: Content) -> some View {
        let style = MotionGate(theme: theme, ambient: ambient, isSnapshot: isSnapshot).style
        let script = style.map { $0.character.done.scaled($0.k) } ?? .identity
        content
            .modifier(ScriptedPose(plays: plays, script: script))
            .onChange(of: done) { _, now in
                guard now, style != nil, script.duration > 0 else { return }
                withAnimation(.linear(duration: script.duration)) { plays += 1 }
            }
    }
}

private struct ThemeHover: ViewModifier {
    let hovered: Bool
    var color: Color?
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var plays = 0.0

    func body(content: Content) -> some View {
        let style = MotionGate(theme: theme, ambient: ambient, isSnapshot: isSnapshot).style
        let response = style?.resolvedHover ?? .none
        let script: MotionScript = style.map { hovered ? $0.character.hoverIn(response).scaled($0.k) : $0.character.hoverOut(response).scaled($0.k) } ?? .identity
        let pose = ScriptedPose(plays: plays, script: script).pose
        content
            .modifier(ScriptedPose(plays: plays, script: script))
            .background { HoverMarks(pose: pose, color: color ?? ink.accent) }
            .onChange(of: hovered) { _, now in
                guard style != nil, response != .none else { return }
                let length = style.map { now ? $0.character.hoverIn(response).duration : $0.character.hoverOut(response).duration } ?? 0
                withAnimation(.linear(duration: max(0.02, length))) { plays += 1 }
            }
    }
}

/// The hover's sweep, underline and glow, behind the row's own content. Nothing at all at rest.
struct HoverMarks: View {
    let pose: MotionPose
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            if pose.glow > 0 {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.1 * pose.glow))
                    .shadow(color: color.opacity(0.35 * pose.glow), radius: 8 * pose.glow)
            }
            if pose.underline > 0 {
                Rectangle().fill(color)
                    .frame(width: max(0, size.width - 54) * pose.underline, height: 1.5)
                    .offset(x: 54, y: size.height - 5)
            }
            if pose.sweep >= 0, pose.sweep <= 1 {
                let band = max(40, size.width * 0.28)
                LinearGradient(colors: [color.opacity(0), color.opacity(0.18), color.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: band, height: size.height)
                    .offset(x: -band + CGFloat(pose.sweep) * (size.width + band))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ThemeValueChange<Value: Hashable>: ViewModifier {
    let value: Value
    @Environment(\.theme) private var theme
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot

    func body(content: Content) -> some View {
        let style = MotionGate(theme: theme, ambient: ambient, isSnapshot: isSnapshot).style
        // With no style the key never changes, so nothing here ever transitions.
        let key: AnyHashable = style == nil ? AnyHashable(0) : AnyHashable(value)
        let transition: AnyTransition = style.map { AnyTransition.themeCount($0) } ?? .identity
        let length = style.map { MotionCharacter.countScripts($0.resolvedCount, character: $0.character).insertion.duration } ?? 0
        ZStack {
            content.id(key).transition(transition)
        }
        .animation(style == nil ? nil : .linear(duration: max(0.02, length)), value: key)
    }
}

/// The pill's working dot, beating once a second in time with the live timer.
private struct ThemeLiveBeat: ViewModifier {
    let since: Date?
    let active: Bool
    @Environment(\.theme) private var theme
    @Environment(\.ink) private var ink
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot

    func body(content: Content) -> some View {
        let beat = max(0, min(1, theme.effects.pill.beat))
        let running = beat > 0 && active && since != nil && ambient.running && !isSnapshot && !Motion.reduce
        if running, let since {
            let color = theme.effects.pill.beatColor.resolve(ink)
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let level = beat * Self.level(elapsed: timeline.date.timeIntervalSince(since))
                content
                    .background {
                        Circle()
                            .fill(RadialGradient(colors: [color.opacity(0.9), color.opacity(0.35), color.opacity(0)],
                                                 center: .center, startRadius: 0, endRadius: 11))
                            .frame(width: 22, height: 22)
                            .scaleEffect(0.45 + 0.75 * level)
                            .opacity(level)
                            .allowsHitTesting(false)
                    }
                    .scaleEffect(1 + 0.22 * level)
            }
        } else {
            content
        }
    }

    /// 1 on each whole second since the timer started, decaying to almost nothing by the next.
    static func level(elapsed: Double) -> Double {
        let fraction = elapsed - floor(elapsed)
        return exp(-fraction * 5)
    }
}

extension View {
    /// A row's part in the list's entrance: attach to each row's cell with its index down the list and whether the panel is open.
    /// Plays once each time `presented` turns true. Identity for a theme without a motion style, under Reduce Motion, with theme
    /// animations off, and in stills.
    func themeRowEntrance(index: Int, presented: Bool) -> some View { modifier(ThemeRowEntrance(index: index, presented: presented)) }

    /// The tick's pop when its task becomes done. Attach to the tick mark with its checked state.
    func themeTickDone(_ done: Bool) -> some View { modifier(ThemeTickDone(done: done)) }

    /// The row's answer to the pointer. Attach to the row's content (not its click target) with its hovered state; `color` tints the
    /// sweep, underline and glow (the theme's accent by default).
    func themeHover(isHovered: Bool, color: Color? = nil) -> some View { modifier(ThemeHover(hovered: isHovered, color: color)) }

    /// A count or heading changing value in the theme's way (roll, flip, step, scramble, fade). Attach to the `Text` showing it.
    func themeCountChange(value: some Hashable) -> some View { modifier(ThemeValueChange(value: value)) }

    /// The pill's working dot beating with the live timer's seconds. `since` is when the timer started; `active` while it's live.
    func themeLiveBeat(since: Date?, active: Bool) -> some View { modifier(ThemeLiveBeat(since: since, active: active)) }
}

/// The tick's press in the theme's character, or Classic's 0.96 press (`PressStyle`) for a theme without one.
struct ThemeTickPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ThemeTickPressBody(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct ThemeTickPressBody<Label: View>: View {
    let label: Label
    let pressed: Bool
    @Environment(\.theme) private var theme
    @Environment(\.ambient) private var ambient
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let style = MotionGate(theme: theme, ambient: ambient, isSnapshot: isSnapshot).style
        let script = style.map { $0.character.press.scaled($0.k) } ?? .identity
        label
            .modifier(PoseAt(progress: pressed && style != nil ? 1 : 0, script: script))
            .scaleEffect(style == nil && pressed && !Motion.reduce ? 0.96 : 1)
            .animation(style == nil ? Motion.press : .linear(duration: max(0.02, script.duration)), value: pressed)
    }
}

extension AnyTransition {
    /// A row arriving and leaving in the theme's character, after `delay`. Falls back to `listRow(delay:)` exactly when the theme has no
    /// style, under Reduce Motion and with theme animations off.
    static func themeRow(delay: Double = 0) -> AnyTransition {
        guard let style = Motion.style else { return .listRow(delay: delay) }
        let arrive = style.character.arrival.scaled(style.k)
        let leave = style.character.departure.scaled(style.k)
        return .asymmetric(
            insertion: AnyTransition.modifier(active: PoseAt(progress: 0, script: arrive), identity: PoseAt(progress: 1, script: arrive))
                .animation(.linear(duration: max(0.02, arrive.duration)).delay(delay)),
            removal: AnyTransition.modifier(active: PoseAt(progress: 1, script: leave), identity: PoseAt(progress: 0, script: leave))
                .animation(.linear(duration: max(0.02, leave.duration))))
    }

    /// A count's change in the style's way.
    static func themeCount(_ style: ThemeMotionStyle) -> AnyTransition {
        let scripts = MotionCharacter.countScripts(style.resolvedCount, character: style.character)
        let arrive = scripts.insertion.scaled(style.k)
        let leave = scripts.removal.scaled(style.k)
        return .asymmetric(
            insertion: AnyTransition.modifier(active: PoseAt(progress: 0, script: arrive), identity: PoseAt(progress: 1, script: arrive)),
            removal: AnyTransition.modifier(active: PoseAt(progress: 1, script: leave), identity: PoseAt(progress: 0, script: leave))
                .animation(.linear(duration: max(0.02, leave.duration))))
    }
}
