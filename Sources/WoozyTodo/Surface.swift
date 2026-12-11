// The surface itself, drawn the way the theme's surface kind says: opaque, flat, outlined with a hard offset shadow, or liquid glass (with an opaque fallback and a snapshot stand-in).
import AppKit
import SwiftUI
import WoozyTodoCore

struct SurfaceBackground: View {
    let form: SurfaceForm
    let isKey: Bool
    let shape: MorphRect
    var lifted = false
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme
    @Environment(\.isSnapshot) private var isSnapshot
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(form: SurfaceForm, isKey: Bool, shape: MorphRect, lifted: Bool = false) {
        self.form = form
        self.isKey = isKey
        self.shape = shape
        self.lifted = lifted
    }

    /// Fills the space it's given. The snapshot renderer uses this.
    init(form: SurfaceForm, isKey: Bool, radius: CGFloat) {
        self.init(form: form, isKey: isKey, shape: MorphRect(frame: nil, radius: radius))
    }

    /// What's drawn for the theme's kind right now. Glass gives way to its opaque surface whenever text could suffer for it.
    static func drawnKind(_ kind: SurfaceKind, increaseContrast: Bool, reduceTransparency: Bool) -> SurfaceKind {
        kind == .liquidGlass && (increaseContrast || reduceTransparency) ? .opaque : kind
    }

    /// Scenery for this form, unless Increase Contrast or Reduce Transparency asks for a plain ground.
    private var showsScenery: Bool {
        !theme.scenery.layers(form).isEmpty && !Self.dropsScenery(increaseContrast: ink.increaseContrast, reduceTransparency: reduceTransparency)
    }

    /// Scenery is decoration: it goes entirely whenever the system asks for plainer, more legible surfaces.
    static func dropsScenery(increaseContrast: Bool, reduceTransparency: Bool) -> Bool { increaseContrast || reduceTransparency }

    private var rimWidth: CGFloat {
        theme.surface.kind == .outlinedOffsetShadow ? max(ink.hairlineWidth, theme.surface.outline) : ink.hairlineWidth
    }

    var body: some View {
        let shadows = theme.surface.shadows(form: form, isKey: isKey, lifted: lifted)
        ZStack {
            Group {
                switch Self.drawnKind(theme.surface.kind, increaseContrast: ink.increaseContrast, reduceTransparency: reduceTransparency) {
                case .opaque:
                    shape.fill(ink.surface)
                        .shadow(color: ink.shadow.opacity(shadows.tight.alpha), radius: shadows.tight.radius, x: shadows.tight.x, y: shadows.tight.y)
                        .shadow(color: ink.shadow.opacity(shadows.wide.alpha), radius: shadows.wide.radius, x: shadows.wide.x, y: shadows.wide.y)
                    shape.strokeBorder(ink.rim, lineWidth: ink.hairlineWidth)
                case .flat:
                    shape.fill(ink.surface)
                    shape.strokeBorder(ink.rim, lineWidth: ink.hairlineWidth)
                case .outlinedOffsetShadow:
                    // The wide shadow is the hard one: drawn as the shape itself, offset and unblurred, so it can't go soft at any size.
                    shape.fill(ink.shadow.opacity(shadows.wide.alpha))
                        .offset(x: shadows.wide.x, y: shadows.wide.y)
                    shape.fill(ink.surface)
                    shape.strokeBorder(ink.rim, lineWidth: max(ink.hairlineWidth, theme.surface.outline))
                case .liquidGlass:
                    GlassGround(shape: shape, isSnapshot: isSnapshot)
                }
            }
            .allowsHitTesting(false)
            // Step 4: scenery, edge treatments and an edge glow. Each is drawn only when the theme asks, so a theme without them draws
            // exactly what it did before.
            if showsScenery {
                // Drawn in the surface's own rect: the live stage is taller and wider than the pill or a short panel, and a layer's
                // region is a fraction of the surface, as the stills show it (step 6; before it, live scenery spread over the stage).
                SceneryView(layers: theme.scenery.layers(form), scrim: theme.scenery.scrim, frame: shape.frame)
                    .clipShape(shape)
                    .sceneryPointerSource()
                // The rim again, over the scenery, so the edge stays crisp.
                shape.strokeBorder(ink.rim, lineWidth: rimWidth)
                    .allowsHitTesting(false)
            }
            if theme.surface.edge != .none {
                SurfaceEdgeView(edge: theme.surface.edge, shape: shape)
                    .allowsHitTesting(false)
            }
            if let glow = theme.effects.glow, !ink.increaseContrast, form == .panel ? glow.panelEdge : glow.pillEdge {
                let color = glow.edgeColor.resolve(ink)
                shape.strokeBorder(color, lineWidth: max(1, rimWidth))
                    .shadow(color: color.opacity(glow.opacity), radius: glow.radius)
                    .shadow(color: color.opacity(glow.opacity * 0.6), radius: glow.radius * 0.3)
                    .allowsHitTesting(false)
            }
        }
        .animation(Motion.swap, value: lifted)
        .animation(Motion.height(form), value: isKey)
    }
}

/// Real glass over whatever is behind the window, with the theme's tint laid over it so words stay readable on any wallpaper. The
/// snapshot renderer can't draw glass, so there it's a stand-in: the sample wallpaper, frosted, under the same tint.
private struct GlassGround: View {
    let shape: MorphRect
    let isSnapshot: Bool
    @Environment(\.ink) private var ink
    @Environment(\.theme) private var theme

    var body: some View {
        let style = theme.surface.glass
        let tint = ink.surface.opacity(style.tint(dark: ink.isDark))
        ZStack {
            if isSnapshot {
                // The same wallpaper, already soft, as frosted glass shows it: a little brighter and more saturated.
                GlassBackdrop(dark: ink.isDark, highlight: false)
                    .saturation(1.3)
                    .clipShape(shape)
            } else {
                Color.clear.glassEffect(style.clear ? .clear : .regular, in: shape)
            }
            shape.fill(tint)
            // The lit edge glass has: brighter at the top, where the light comes from.
            shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(ink.isDark ? 0.32 : 0.75), Color.white.opacity(ink.isDark ? 0.06 : 0.2)],
                                              startPoint: .top, endPoint: .bottom),
                               lineWidth: 1)
                // On the GPU: a gradient stroke on the morphing shape is otherwise shaded by Core Graphics on the main thread every frame.
                .drawingGroup()
            shape.strokeBorder(ink.rim, lineWidth: ink.hairlineWidth)
        }
    }
}

/// A wallpaper-like backdrop for stills of the glass theme: soft colour fields, so the glass stand-in has something to frost.
struct GlassBackdrop: View {
    let dark: Bool
    /// A soft light patch, as on a real wallpaper. Off inside the glass stand-in, where it would read as a reflection.
    var highlight = true

    var body: some View {
        let colors: [Color] = dark
            ? [Color(red: 0.08, green: 0.10, blue: 0.28), Color(red: 0.30, green: 0.10, blue: 0.38), Color(red: 0.55, green: 0.22, blue: 0.20), Color(red: 0.05, green: 0.25, blue: 0.35)]
            : [Color(red: 0.40, green: 0.62, blue: 0.98), Color(red: 0.78, green: 0.55, blue: 0.95), Color(red: 1.0, green: 0.70, blue: 0.48), Color(red: 0.45, green: 0.85, blue: 0.80)]
        ZStack {
            LinearGradient(colors: [colors[0], colors[1]], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [colors[2], colors[2].opacity(0)], center: UnitPoint(x: 0.85, y: 0.2), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [colors[3], colors[3].opacity(0)], center: UnitPoint(x: 0.1, y: 0.85), startRadius: 0, endRadius: 360)
            if highlight {
                RadialGradient(colors: [Color.white.opacity(dark ? 0.08 : 0.35), .clear], center: UnitPoint(x: 0.3, y: 0.35), startRadius: 0, endRadius: 180)
            }
        }
    }
}

/// The theme's extra edge: a second outline, an inner bevel, or a gradient rim.
private struct SurfaceEdgeView: View {
    let edge: SurfaceEdge
    let shape: MorphRect
    @Environment(\.ink) private var ink

    var body: some View {
        switch edge {
        case .none:
            EmptyView()
        case .doubleOutline(let gap, let width, let color):
            shape.inset(by: gap).strokeBorder(color.resolve(ink), lineWidth: width)
        case .innerBevel(let depth, let light, let dark):
            ZStack {
                shape.strokeBorder(light.resolve(ink), lineWidth: depth)
                    .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.strokeBorder(dark.resolve(ink), lineWidth: depth)
                    .mask(LinearGradient(colors: [.clear, .black, .black], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        case .gradientRim(let width, let colors):
            shape.strokeBorder(LinearGradient(colors: colors.map { $0.resolve(ink) }, startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: width)
                // Flattened on the GPU. Left to itself a gradient stroke on the morphing shape was shaded by Core Graphics on the main
                // thread, at 64-bit colour, on every frame of an open or close: 89 frames over 16.7 ms in five opens (Nebula, 40 rows).
                .drawingGroup()
        }
    }
}
