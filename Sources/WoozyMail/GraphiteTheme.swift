// The Graphite theme: a calm, always-dark charcoal look: a near-black ground, slightly lighter panels and fields with soft corners, hairline rules, white words with grey notes, a soft blue accent used sparingly and small saturated dots.
import SwiftUI

extension Theme {
    static let graphite = Theme(id: "graphite", name: "Graphite", summary: "Always dark: charcoal panels, hairlines and a soft blue.",
                                font: nil, alwaysDark: true) { _, ic, _ in
        // The system font, its headings a step lighter and its titles a touch tighter.
        MailInk.graphite(increaseContrast: ic, face: TypeFace(titleTracking: -0.3, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Dark whatever the system says. Increase Contrast brightens the notes, firms every edge to a visible grey and drops
    /// the shadows to one short one.
    static func graphite(increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let edge: Color = .hex(0x8E8E95)
        var ink = MailInk(
            isDark: true, increaseContrast: ic,
            primary: .white.opacity(ic ? 1 : 0.92),
            secondary: ic ? .hex(0xD0D0D5) : .hex(0xADADB4),
            accent: .hex(0x3168D4),
            amber: .hex(0xF5B24A),
            red: .hex(0xFF7A70),
            green: .hex(0x5BD27A),
            surface: .hex(0x232326),
            rim: ic ? edge : .white.opacity(0.08),
            wash: .white.opacity(ic ? 0.12 : 0.06),
            rule: ic ? edge : .white.opacity(0.09),
            buttonFill: .white.opacity(ic ? 0.2 : 0.1),
            onAccent: .white,
            raised: .hex(0x2E2E33),
            shadow: .black,
            veil: .black.opacity(ic ? 0.6 : 0.45),
            // Small saturated dots in Classic's slots (blue, purple, teal, indigo, slate, mauve, magenta, cyan).
            dots: [.hex(0x2F8CFF), .hex(0xBF6AF2), .hex(0x3CC8B4), .hex(0x6E6CF0), .hex(0x9A9AA2), .hex(0xC08FB0), .hex(0xF0508A), .hex(0x5CC8F0)],
            hairline: ic ? 1 : 0.5)
        ink.accentText = ic ? .hex(0xA8C8FF) : .hex(0x7EADFF)
        ink.sidebar = .hex(0x1C1C1F)
        ink.paper = .hex(0x232326)
        ink.selection = .white.opacity(ic ? 0.2 : 0.11)
        ink.hover = .white.opacity(0.05)
        ink.card = .hex(0x2A2A2E)
        ink.ground = .flat(ink.sidebar)
        ink.radius = RadiusScale(compact: 7, control: 10, card: 12, box: 12, sheet: 12, modal: 16)
        ink.sheet = SheetLook(edge: ic ? edge : .white.opacity(0.07), edgeWidth: ic ? 1 : 0.5,
                              shadows: [ShadowLayer(color: .black.opacity(0.35), radius: 6, y: 2)])
        ink.floatingShadows = [ShadowLayer(color: .black.opacity(ic ? 0.5 : 0.55), radius: 16, y: 8),
                               ShadowLayer(color: .black.opacity(0.3), radius: 2, y: 1)]
        ink.modalShadows = [ShadowLayer(color: .black.opacity(0.6), radius: 30, y: 16),
                            ShadowLayer(color: .black.opacity(0.3), radius: 3, y: 2)]
        ink.face = face
        return ink
    }
}
