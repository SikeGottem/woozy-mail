// The Atelier theme: luxury gallery stationery. Warm ivory alabaster (or rich obsidian velvet in dark), Baskerville serif display titles, small-caps labels, burnished antique-gold accents, lined controls, a primary accent dot button, ruled cards and subtle fine-paper grain.
import SwiftUI

extension Theme {
    static let atelier = Theme(
        id: "atelier",
        name: "Atelier",
        summary: "Gallery stationery: warm ivory, serif display, small-caps and antique gold.",
        font: ThemeFont(
            families: ["Baskerville", "Georgia"],
            fallback: .serif,
            howToGet: "Atelier uses Baskerville, which ships with macOS; without it, it falls back to the system serif.",
            style: TypeFace(titleTracking: 0.1, boldWeight: .semibold)
        ),
        category: .editorial
    ) { dark, ic, face in
        MailInk.atelier(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Quiet gallery luxury: ivory linen and espresso ink in light, obsidian velvet and warm champagne in dark.
    static func atelier(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let text: Color = dark ? (ic ? .white : .hex(0xF3ECE0)) : (ic ? .hex(0x120E0A) : .hex(0x211B15))
        let paper: Color = dark ? .hex(0x141215) : .hex(0xFBF8F3)
        let ground: Color = dark ? .hex(0x0D0C0F) : .hex(0xF3EDE3)
        let goldFill: Color = dark ? (ic ? .hex(0xE0B466) : .hex(0xD4A455)) : (ic ? .hex(0x704910) : .hex(0x825617))
        let goldText: Color = dark ? (ic ? .hex(0xF2CE88) : .hex(0xE5BA6E)) : (ic ? .hex(0x633F0C) : .hex(0x734B12))
        let dots: [Color] = dark
            ? [.hex(0x7BAEE8), .hex(0xBA96DB), .hex(0x6AC8B6), .hex(0x909AE6), .hex(0xB5ACA0), .hex(0xCFA0B8), .hex(0xE3889E), .hex(0x72C0D8)]
            : [.hex(0x2A5E9E), .hex(0x724CA6), .hex(0x1E786C), .hex(0x4654A6), .hex(0x766D62), .hex(0x915E7C), .hex(0xAD3E5E), .hex(0x247494)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: text,
            secondary: dark ? (ic ? .hex(0xDDD4C4) : .hex(0xBDB3A2)) : (ic ? .hex(0x3D3329) : .hex(0x594D40)),
            accent: goldFill,
            amber: dark ? .hex(0xF5C472) : (ic ? .hex(0x6B3E00) : .hex(0x7A4800)),
            red: dark ? .hex(0xF7968E) : (ic ? .hex(0x941E1C) : .hex(0xA62826)),
            green: dark ? .hex(0x8CD6A4) : (ic ? .hex(0x1E5C38) : .hex(0x276E44)),
            surface: paper,
            rim: text.opacity(ic ? 0.62 : 0.18),
            wash: text.opacity(ic ? 0.12 : 0.05),
            rule: text.opacity(ic ? 0.54 : 0.16),
            buttonFill: text.opacity(ic ? 0.18 : 0.08),
            onAccent: dark ? .hex(0x14100A) : .white,
            raised: dark ? .hex(0x1D1A1F) : .hex(0xFFFDF9),
            shadow: dark ? .black : .hex(0x2E2215),
            veil: dark ? .black.opacity(ic ? 0.66 : 0.50) : .hex(0x1E160D, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = goldText
        ink.sidebar = ground
        ink.paper = paper
        ink.selection = text.opacity(ic ? 0.18 : 0.09)
        ink.hover = text.opacity(0.045)
        ink.card = .clear
        ink.ground = .flat(ground)
        ink.radius = RadiusScale(compact: 2, control: 3, card: 3, box: 4, sheet: 4, modal: 8)
        ink.sheet = SheetLook(edge: text.opacity(ic ? 0.54 : 0.16), edgeWidth: ic ? 1 : 0.5, shadows: [])
        ink.objectShadows = []
        ink.floatingShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.45 : 0.12), radius: 16, y: 6)]
        ink.modalShadows = [ShadowLayer(color: ink.shadow.opacity(dark ? 0.55 : 0.18), radius: 28, y: 14)]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x27232A) : .hex(0x211B15),
            text: .hex(0xF7F1E7),
            action: .hex(0xE8BE72),
            danger: .hex(0xFFA098),
            done: .hex(0x8ED9A6),
            edge: goldFill.opacity(0.35)
        )
        ink.face = face
        ink.style = ThemeStyle(
            display: .init(weight: .regular, scale: 1.18, tracking: 0.01, lineSpacing: 1),
            label: .init(weight: .medium, tracking: 0.04),
            body: .init(),
            controls: .lined,
            primary: .dot,
            cards: .ruled,
            rowRules: true,
            selection: .bar,
            focus: .outline,
            iconWeight: .light,
            links: .underlinedInk,
            greyscale: false,
            grain: ic ? 0 : 0.05,
            dots: .hues,
            homePanel: .ground,
            serifRoles: [.display, .label],
            smallCapsLabels: true,
            headRule: ic ? 2 : 1
        )
        return ink
    }
}
