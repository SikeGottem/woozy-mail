// The Amber Glass theme: frosted cream sheets over a warm apricot-to-cream ground built from gradients, warm brown words, an orange accent and generous corners; in dark, smoky glass over a deep amber-black.
import SwiftUI

extension Theme {
    static let amberGlass = Theme(id: "amber-glass", name: "Amber Glass", summary: "Frosted cream glass over a warm apricot glow, orange.",
                                  font: nil) { dark, ic, _ in
        MailInk.amberGlass(dark: dark, increaseContrast: ic, face: TypeFace(titleTracking: -0.3, boldWeight: .semibold))
    }
}

extension MailInk {
    /// The sheets are see-through: the contrast test checks their words over the lightest and darkest of the ground under
    /// them. Increase Contrast makes the sheets solid, the ground flat and every edge firm.
    static func amberGlass(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let brown: Color = .hex(0x5A3A1E)
        let cream: Color = .hex(0xFFE8CC)
        let edgeIC: Color = dark ? .hex(0xA08A75) : .hex(0x8A7360)
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xF6EADB)) : (ic ? .hex(0x1A0F06) : .hex(0x2B1D12)),
            secondary: dark ? (ic ? .hex(0xE2D2C0) : .hex(0xCDB8A2)) : (ic ? .hex(0x4A3826) : .hex(0x5C4836)),
            accent: dark ? .hex(0xF59A23) : (ic ? .hex(0xE08510) : .hex(0xF59A23)),
            amber: dark ? .hex(0xFFC870) : (ic ? .hex(0x6E4000) : .hex(0x7A4600)),
            red: dark ? .hex(0xFF8A75) : (ic ? .hex(0x9A1F10) : .hex(0xA32A14)),
            green: dark ? .hex(0x86D48E) : (ic ? .hex(0x1E6A2A) : .hex(0x2E7D3A)),
            surface: dark ? .hex(0x2A1E15) : .hex(0xFBF2E6),
            rim: ic ? edgeIC : (dark ? cream.opacity(0.12) : .white.opacity(0.75)),
            wash: dark ? cream.opacity(ic ? 0.14 : 0.07) : brown.opacity(ic ? 0.11 : 0.06),
            rule: ic ? edgeIC : (dark ? cream.opacity(0.13) : brown.opacity(0.13)),
            buttonFill: dark ? cream.opacity(ic ? 0.2 : 0.11) : brown.opacity(ic ? 0.15 : 0.09),
            // Dark brown words on the orange: white on it would be under 3:1.
            onAccent: .hex(0x24160A),
            raised: dark ? .hex(0x34261B) : .hex(0xFFF9F1),
            shadow: dark ? .black : .hex(0x7A3E08),
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x3A2410, ic ? 0.3 : 0.16),
            // Classic's slots (blue, purple, teal, indigo, slate, mauve, magenta, cyan), warmed; no red, amber or green.
            dots: dark
                ? [.hex(0x6AA8FF), .hex(0xC394F0), .hex(0x5CCBB4), .hex(0x8F98F5), .hex(0xBBA894), .hex(0xD7A0BE), .hex(0xF07EAE), .hex(0x62C3EE)]
                : [.hex(0x1E6FE8), .hex(0x9B51E0), .hex(0x1F9E89), .hex(0x4B5BD6), .hex(0x8A7B6E), .hex(0xB07A9A), .hex(0xD9468A), .hex(0x1B9BD1)],
            hairline: ic ? 1 : 0.5)
        ink.accentText = dark ? (ic ? .hex(0xFFD09A) : .hex(0xFFB45C)) : (ic ? .hex(0x7A3C00) : .hex(0x833F02))
        ink.sidebar = dark ? .hex(0x1E140C) : .hex(0xF4E2C8)
        ink.paper = dark ? .hex(0x2A1E15) : .hex(0xFCF5EC)
        ink.selection = dark ? cream.opacity(ic ? 0.22 : 0.13) : brown.opacity(ic ? 0.16 : 0.10)
        ink.hover = dark ? cream.opacity(0.06) : brown.opacity(0.05)
        ink.card = dark ? cream.opacity(ic ? 0.1 : 0.07) : .white.opacity(ic ? 0.9 : 0.5)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            // Apricot glowing in from the left, cream to the right, a hint of orange low down.
            let corners: [(UInt32, UnitPoint, CGSize)] = dark
                ? [(0x3A2210, .topLeading, CGSize(width: 0.8, height: 0.7)), (0x2A1A10, .topTrailing, CGSize(width: 0.6, height: 0.6)),
                   (0x45260F, .bottomTrailing, CGSize(width: 0.7, height: 0.6)), (0x4A2A12, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
                : [(0xF8CFA8, .topLeading, CGSize(width: 0.8, height: 0.7)), (0xFBEBD5, .topTrailing, CGSize(width: 0.6, height: 0.6)),
                   (0xF7D8B2, .bottomTrailing, CGSize(width: 0.7, height: 0.6)), (0xF7C29C, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 12, card: 16, box: 18, sheet: 20, modal: 24)
        // Frosted glass: white (smoke in dark) over the ground with a faint white edge and a very soft warm shadow.
        ink.sheet = SheetLook(edge: ic ? edgeIC : (dark ? cream.opacity(0.12) : .white.opacity(0.8)), edgeWidth: ic ? 1 : 0.75,
                              shadows: ic ? [] : [ShadowLayer(color: ink.shadow.opacity(dark ? 0.3 : 0.08), radius: 20, y: 8)],
                              glass: ic ? nil : (dark ? cream.opacity(0.07) : .white.opacity(0.52)))
        ink.objectShadows = ic ? [] : [ShadowLayer(color: ink.shadow.opacity(dark ? 0.4 : 0.10), radius: 8, y: 3)]
        ink.floatingShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.5 : 0.16), radius: 20, y: 8),
                               ShadowLayer(color: ink.shadow.opacity(dark ? 0.3 : 0.06), radius: 2, y: 1)]
        ink.modalShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.6 : 0.22), radius: 32, y: 16),
                            ShadowLayer(color: ink.shadow.opacity(dark ? 0.3 : 0.06), radius: 3, y: 2)]
        ink.face = face
        return ink
    }
}
