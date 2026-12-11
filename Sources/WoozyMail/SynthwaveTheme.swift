// The Synthwave theme: retro-futurist midnight neon. Deep ultraviolet obsidian with a magenta and electric-cyan horizon wash, smoked violet glass sheets with glowing neon rims, bold Avenir Next geometry and crisp knockout selection. Always dark.
import SwiftUI

extension Theme {
    static let synthwave = Theme(
        id: "synthwave",
        name: "Synthwave",
        summary: "Ultraviolet glass over a neon magenta and cyan horizon, bold retro-futurism.",
        font: ThemeFont(
            families: ["Avenir Next"],
            fallback: .rounded,
            howToGet: "Synthwave uses Avenir Next, which ships with macOS; without it, it falls back to the rounded system font.",
            style: TypeFace(titleTracking: -0.2, boldWeight: .bold)
        ),
        alwaysDark: true,
        category: .glass
    ) { _, ic, face in
        MailInk.synthwave(increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Neon ultraviolet midnight: glowing magenta & electric-cyan wash behind smoked dark-violet glass.
    static func synthwave(increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let neonPink: Color = .hex(0xFF4FD8)
        let neonCyan: Color = .hex(0x52F0FF)
        let mist: Color = .hex(0xF5E6FF)
        let edgeIC: Color = .hex(0xC29CE6)
        let dots: [Color] = [
            .hex(0x52F0FF), .hex(0xC88CFF), .hex(0x54F2C8), .hex(0x889EFF),
            .hex(0xB8A6D4), .hex(0xFF8CE0), .hex(0xFF66B2), .hex(0x66D6FF),
        ]
        var ink = MailInk(
            isDark: true, increaseContrast: ic,
            primary: ic ? .white : .hex(0xF7EEFF),
            secondary: ic ? .hex(0xE2D0F5) : .hex(0xC5AEDD),
            accent: ic ? .hex(0xB81896) : .hex(0xCC22A8),
            amber: .hex(0xFFD266),
            red: .hex(0xFF8599),
            green: .hex(0x66F0B4),
            surface: .hex(0x130D24),
            rim: ic ? edgeIC : neonPink.opacity(0.28),
            wash: mist.opacity(ic ? 0.16 : 0.08),
            rule: ic ? edgeIC : neonPink.opacity(0.22),
            buttonFill: mist.opacity(ic ? 0.22 : 0.12),
            onAccent: .white,
            raised: .hex(0x1E1538),
            shadow: .black,
            veil: .black.opacity(ic ? 0.72 : 0.56),
            dots: dots,
            hairline: ic ? 1 : 0.75
        )
        ink.accentText = ic ? .hex(0x8CF6FF) : neonCyan
        ink.sidebar = .hex(0x0B0718)
        ink.paper = .hex(0x150F29)
        ink.selection = neonPink.opacity(ic ? 0.26 : 0.16)
        ink.hover = mist.opacity(0.065)
        ink.card = mist.opacity(ic ? 0.11 : 0.07)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = [
                (0x3D1048, .topLeading, CGSize(width: 0.85, height: 0.7)),
                (0x112B4A, .topTrailing, CGSize(width: 0.75, height: 0.65)),
                (0x451238, .bottomTrailing, CGSize(width: 0.75, height: 0.65)),
                (0x1E164A, .bottomLeading, CGSize(width: 0.75, height: 0.7)),
            ]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : neonPink.opacity(0.32),
            edgeWidth: 1,
            shadows: ic ? [] : [ShadowLayer(color: .hex(0xFF2CC8, 0.18), radius: 22, y: 8)],
            glass: ic ? nil : .hex(0x1A1136, 0.72)
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: .black.opacity(0.55), radius: 10, y: 4)]
        ink.floatingShadows = [
            ShadowLayer(color: .black.opacity(0.68), radius: 22, y: 10),
            ShadowLayer(color: .hex(0xFF2CC8, 0.18), radius: 8, y: 2),
        ]
        ink.modalShadows = [
            ShadowLayer(color: .black.opacity(0.75), radius: 34, y: 16),
            ShadowLayer(color: .hex(0x52F0FF, 0.14), radius: 10, y: 2),
        ]
        ink.toast = ToastColours(
            fill: .hex(0x231742),
            text: .hex(0xF8F0FF),
            action: neonCyan,
            danger: .hex(0xFF8C9E),
            done: .hex(0x66F0B4),
            edge: neonPink.opacity(0.42)
        )
        ink.face = face
        ink.style = ThemeStyle(
            display: .init(weight: .bold, scale: 1.05, tracking: -0.01),
            label: .init(weight: .semibold, tracking: 0.03),
            body: .init(),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: false,
            selection: .bar,
            focus: .ring,
            iconWeight: .medium,
            links: .accent,
            greyscale: false,
            grain: ic ? 0 : 0.04,
            dots: .hues,
            homePanel: .deepColour
        )
        return ink
    }
}
