// The Neubrutal theme: a style theme, not a tint. A loud yellow ground (near-black in dark), warm white sheets, every box drawn with a thick 2 pt outline and a hard offset block shadow with no blur, flat saturated fills (a lilac accent, lime cards, pale yellow picks), small radii, and a heavy geometric grotesque for titles and labels.
import SwiftUI

extension Theme {
    static let neubrutal = Theme(
        id: "neubrutal", name: "Neubrutal", summary: "Yellow, thick outlines, hard shadows and flat colour.",
        font: ThemeFont(families: ["Avenir Next"], fallback: .default,
                        howToGet: "Neubrutal is drawn in Avenir Next, which isn't on this Mac, so it uses the system font.",
                        style: TypeFace(titleTracking: -0.3, boldWeight: .heavy))
    ) { dark, ic, face in
        MailInk.neubrutal(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Light: black ink and black outlines on a yellow ground, warm white sheets and lime cards. Dark: a near-black ground,
    /// warm off-white ink and outlines, and the light theme's yellow kept as the hard shadow, so the blocks still stand up.
    static func neubrutal(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .hex(0xF5EFE3) : .hex(0x111111)
        let ground: Color = dark ? .hex(0x141414) : .hex(0xFFD93D)
        let paper: Color = dark ? .hex(0x1F1E1C) : .hex(0xFFFBF0)
        let raised: Color = dark ? .hex(0x2A2826) : .white
        // The block shadow: black on the yellow, the yellow itself on black.
        let block: Color = dark ? .hex(0xFFD23F) : .hex(0x111111)
        // Flat, saturated, in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan).
        let dots: [UInt32] = dark
            ? [0x6E9BFF, 0xB98CFF, 0x2FD0C8, 0x8A8CFF, 0x9AA6B4, 0xC9A3C6, 0xFF6EC0, 0x4FC8F5]
            : [0x2F6BFF, 0x9B5CFF, 0x00A6A6, 0x4B4BE0, 0x5E6B7A, 0xA0789E, 0xE0389A, 0x12A9E0]
        var neubrutal = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: dark ? .hex(ic ? 0xE2DACB : 0xC9C1B2) : .hex(ic ? 0x2E2A25 : 0x45403A),
            // A loud lilac: black words on it in both appearances.
            accent: dark ? .hex(0xB49BFF) : .hex(0xA685FF),
            amber: dark ? .hex(0xFFC15A) : .hex(0x7A4300),
            red: dark ? .hex(0xFF8A7A) : .hex(0xB3150C),
            green: dark ? .hex(0x6EDB8F) : .hex(0x1C7036),
            surface: paper,
            rim: ink,
            wash: ink.opacity(dark ? 0.1 : 0.07),
            rule: ink,
            buttonFill: ink.opacity(dark ? 0.16 : 0.12),
            onAccent: .black,
            raised: raised,
            shadow: block,
            veil: dark ? .black.opacity(0.6) : .black.opacity(0.18),
            dots: dots.map { Color.hex($0) },
            hairline: ic ? 1.5 : 1)
        neubrutal.accentText = dark ? .hex(0xC4B0FF) : .hex(0x5A2FC2)
        neubrutal.sidebar = ground
        neubrutal.paper = paper
        // A picked chip: a pale flat fill of the ground's colour (a deep ochre in dark).
        neubrutal.selection = dark ? .hex(0x3A3318) : .hex(0xFFE98A)
        neubrutal.hover = ink.opacity(dark ? 0.1 : 0.07)
        // In-flow cards are flat lime (a deep olive in dark), outlined like every other box.
        neubrutal.card = dark ? .hex(0x2C3512) : .hex(0xE2F7A1)
        neubrutal.ground = .flat(ground)
        neubrutal.radius = RadiusScale(compact: 4, control: 6, card: 8, box: 10, sheet: 12, modal: 14)
        // Every block stands on a solid shadow, offset down and right, no blur. Drawn from a shape behind the block (a hair of
        // inset), so the block's own outline casts no second ring over its fill; every block here is opaque.
        func hard(_ offset: CGFloat) -> [ShadowLayer] { [ShadowLayer(color: block, radius: 0, x: offset, y: offset, inset: 0.01)] }
        neubrutal.sheet = SheetLook(edge: ink, edgeWidth: 2, shadows: hard(5))
        neubrutal.objectShadows = hard(3)
        neubrutal.floatingShadows = hard(5)
        neubrutal.modalShadows = hard(7)
        neubrutal.face = face
        neubrutal.style = ThemeStyle(
            display: .init(weight: .heavy, scale: 1.12, tracking: -0.015),
            // Demi bold, not heavy: chunky, while a row of chips still fits the width it had.
            label: .init(weight: .semibold),
            body: .init(),
            homePanel: .ground,
            outline: .init(width: 2, colour: ink),
            hardShadow: .init(offset: 3, colour: block))
        return neubrutal
    }
}
