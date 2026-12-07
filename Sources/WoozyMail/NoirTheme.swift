// The Noir theme: a style theme, not a tint. Black ground (or its white twin), one neo-grotesque set light and large in capitals for titles, capitals for labels, hairline rules as the only structure (no fills, no shadows, no rounded shapes), words underlined instead of coloured, thin icons, pictures in grey with grain, and one red: the primary action's dot and the few marks that must be seen.
import SwiftUI

extension Theme {
    static let noir = Theme(
        id: "noir", name: "Noir", summary: "Black, hairlines, thin capitals and one red.",
        font: ThemeFont(families: ["Helvetica Neue"], fallback: .default,
                        howToGet: "Noir is drawn in Helvetica Neue, which isn't on this Mac, so it uses the system font.",
                        style: TypeFace(titleTracking: -0.4, boldWeight: .medium))
    ) { dark, ic, face in
        MailInk.noir(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// One ink on one ground, and one red. Every word clears 4.5:1 on black and on white; Increase Contrast makes the notes
    /// and the rules firmer.
    static func noir(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .white : .black
        let ground: Color = dark ? .black : .white
        // The red: a fill that white words clear 4.5:1 on, and brighter words of the same red where red carries text.
        let redFill: Color = dark ? .hex(0xE3051F) : .hex(0xD40F26)
        let redWords: Color = dark ? .hex(0xF5142D) : .hex(0xC20D21)
        // Marks told apart by tone, never by hue.
        let tones: [Double] = dark ? [1, 0.78, 0.6, 0.9, 0.7, 0.5, 0.85, 0.65] : [0, 0.3, 0.45, 0.15, 0.35, 0.55, 0.22, 0.4]
        var noir = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: ink.opacity(ic ? 0.82 : 0.64),
            accent: redFill,
            // Amber and green keep their meaning, drawn with the colour taken nearly out of them.
            amber: dark ? .hex(0xD9B36A) : .hex(0x76561A),
            red: redWords,
            green: dark ? .hex(0x8CC09A) : .hex(0x2B6A3D),
            surface: ground,
            rim: ink.opacity(ic ? 0.7 : 0.28),
            wash: ink.opacity(ic ? 0.12 : 0.06),
            rule: ink.opacity(ic ? 0.6 : 0.24),
            buttonFill: ink.opacity(ic ? 0.18 : 0.1),
            onAccent: .white,
            raised: ground,
            shadow: .black,
            veil: dark ? .black.opacity(0.72) : .white.opacity(0.72),
            dots: tones.map { Color(white: $0) },
            hairline: ic ? 1 : 0.5)
        noir.accentText = redWords
        noir.sidebar = ground
        noir.paper = ground
        noir.selection = ink.opacity(ic ? 0.22 : 0.14)
        noir.hover = ink.opacity(0.06)
        // No fills behind groups: a card is the area between two rules.
        noir.card = .clear
        noir.ground = .flat(ground)
        noir.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        // A hairline edge, no shadow anywhere.
        noir.sheet = SheetLook(edge: ink.opacity(ic ? 0.7 : 0.28), edgeWidth: ic ? 1 : 0.5, shadows: [])
        noir.objectShadows = []
        noir.floatingShadows = []
        noir.modalShadows = []
        noir.face = face
        // The toast is an inverted block: ground-coloured words on the ink.
        noir.toast = ToastColours(fill: ink, text: ground, action: ground, danger: dark ? .hex(0xC20D21) : .hex(0xF5142D),
                                  done: ground, edge: .clear)
        noir.style = ThemeStyle(
            display: .init(weight: .light, scale: 1.25, uppercase: true, tracking: -0.02, lineSpacing: 0),
            label: .init(weight: .regular, uppercase: true, tracking: 0.02),
            body: .init(),
            controls: .lined,
            primary: .dot,
            cards: .ruled,
            rowRules: true,
            selection: .inverted,
            focus: .outline,
            iconWeight: .light,
            links: .underlinedInk,
            greyscale: true,
            grain: ic ? 0 : 0.07,
            dots: .ink,
            homePanel: .ground)
        return noir
    }
}
