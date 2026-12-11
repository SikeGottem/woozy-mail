// The Amber CRT theme: a vintage warm-amber phosphor monitor. Always dark: Menlo monospaced face, warm glowing amber-gold ink on deep charcoal-obsidian, crisp retro square corners, ruled phosphor cards, inverted selection bar and subtle CRT grain.
import SwiftUI

extension Theme {
    static let amberCRT = Theme(
        id: "amber-crt",
        name: "Amber CRT",
        summary: "Vintage warm-amber phosphor on deep charcoal in a monospaced face.",
        font: ThemeFont(
            families: ["Menlo"],
            fallback: .monospaced,
            howToGet: "Amber CRT uses Menlo, which ships with macOS; without it, it uses the system monospaced font.",
            style: TypeFace(titleTracking: 0, boldWeight: .bold)
        ),
        alwaysDark: true,
        category: .retro
    ) { _, ic, face in
        MailInk.amberCRT(increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Warm vintage 1980s amber-phosphor monitor: golden glow on deep espresso-black.
    static func amberCRT(increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let phosphor: Color = .hex(0xFFB338)
        let text: Color = ic ? .white : .hex(0xFFE4B5)
        let ground: Color = .hex(0x0A0704)
        let paper: Color = .hex(0x110C06)
        let dots: [Color] = [
            .hex(0x7AB4FF), .hex(0xD498FF), .hex(0x64DCC8), .hex(0xFFCE70),
            .hex(0xC2B29C), .hex(0xE89EC2), .hex(0xFF8C78), .hex(0x70D0EE),
        ]
        var ink = MailInk(
            isDark: true, increaseContrast: ic,
            primary: text,
            secondary: ic ? .hex(0xF5D9A8) : .hex(0xCFA86E),
            accent: phosphor,
            amber: .hex(0xFFD275),
            red: .hex(0xFF9482),
            green: .hex(0x98E08A),
            surface: paper,
            rim: phosphor.opacity(ic ? 0.72 : 0.34),
            wash: phosphor.opacity(0.08),
            rule: phosphor.opacity(ic ? 0.62 : 0.28),
            buttonFill: phosphor.opacity(ic ? 0.24 : 0.14),
            onAccent: .hex(0x140C04),
            raised: .hex(0x1A1309),
            shadow: .black,
            veil: .black.opacity(0.72),
            dots: dots,
            hairline: 1
        )
        ink.accentText = ic ? .hex(0xFFD685) : phosphor
        ink.sidebar = ground
        ink.paper = paper
        ink.selection = phosphor.opacity(0.22)
        ink.hover = phosphor.opacity(0.08)
        ink.card = .hex(0x171008)
        ink.ground = .flat(ground)
        ink.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        ink.sheet = SheetLook(edge: phosphor.opacity(ic ? 0.72 : 0.32), edgeWidth: 1, shadows: [])
        ink.objectShadows = []
        ink.floatingShadows = []
        ink.modalShadows = []
        ink.toast = ToastColours(
            fill: .hex(0xFFE4B5),
            text: .hex(0x140C04),
            action: .hex(0x7A4200),
            danger: .hex(0x8F180A),
            done: .hex(0x1B5C1E),
            edge: .clear
        )
        ink.face = face
        ink.style = ThemeStyle(
            display: .init(weight: .bold, scale: 0.92, tracking: 0.02, lineSpacing: nil),
            label: .init(weight: .bold, scale: 0.88, uppercase: true, tracking: 0.04),
            body: .init(scale: 0.88, tracking: 0),
            controls: .lined,
            primary: .filled,
            cards: .ruled,
            rowRules: false,
            selection: .inverted,
            focus: .outline,
            iconWeight: .semibold,
            links: .accent,
            greyscale: false,
            grain: ic ? 0 : 0.06,
            dots: .hues,
            homePanel: .ground,
            knockout: true,
            squareShapes: true
        )
        return ink
    }
}
