// The Editorial theme: a style theme drawn like a printed magazine page. Newsprint ground (or an ink-black page), titles in a high-contrast serif set large and tight, labels in small capitals with open tracking, a heavy rule above each section like a masthead, thin column rules between rows, square corners, tinted boxes instead of floating cards, Home as one flat coral spot panel, and pictures under a halftone screen.
import SwiftUI

extension Theme {
    static let editorial = Theme(
        id: "editorial", name: "Editorial", summary: "Newsprint, serif headlines and one coral.",
        font: nil
    ) { dark, ic, face in
        MailInk.editorial(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Warm black ink on newsprint, or warm white on an ink-black page, and one coral. Every word clears 4.5:1 on the page,
    /// the sheet and a tinted box; Increase Contrast firms the ink, the notes and the rules.
    static func editorial(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .hex(0xF2EDE3) : .hex(0x1C1916)
        // The page the window is laid on, the sheet a little lighter, floating cards lighter again.
        let ground: Color = dark ? .hex(0x13110F) : .hex(0xEEEBE4)
        let paper: Color = dark ? .hex(0x1A1816) : .hex(0xF6F4EF)
        let raised: Color = dark ? .hex(0x25221E) : .hex(0xFBFAF7)
        // A printed box's tint: a sidebar on a newspaper page.
        let box: Color = dark ? .hex(0x2B2723) : .hex(0xE7E2D8)
        // The coral from the page: a fill white (or black, in dark) words clear 4.5:1 on, and words of the same coral.
        let coralFill: Color = dark ? .hex(0xEE7A60) : .hex(0xC4442D)
        let coralWords: Color = dark ? .hex(0xF08C73) : .hex(0xAD3822)
        let dots: [Color] = (dark
            ? [0x7FA8E0, 0xB197D9, 0x6FBFB8, 0x939CE0, 0x9AA6B4, 0xB4A6BE, 0xC98FC6, 0x7FBCD9]
            : [0x2B5C9E, 0x6B4C9A, 0x2A7270, 0x45509A, 0x5A6574, 0x6E6078, 0x8E4A86, 0x2A6E8E]).map { Color.hex($0) }
        var editorial = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: ink.opacity(ic ? 0.86 : 0.7),
            accent: coralFill,
            amber: dark ? .hex(0xE2B35E) : .hex(0x845000),
            // Red is a wine red, kept apart from the coral, so danger never reads as the spot colour.
            red: dark ? .hex(0xFF8FA0) : .hex(0x9C1339),
            green: dark ? .hex(0x7FC28E) : .hex(0x2E6B3C),
            surface: paper,
            rim: ink.opacity(ic ? 0.6 : 0.22),
            wash: ink.opacity(ic ? 0.12 : 0.06),
            rule: ink.opacity(ic ? 0.55 : 0.2),
            buttonFill: ink.opacity(ic ? 0.16 : 0.08),
            onAccent: dark ? .black : .white,
            raised: raised,
            shadow: dark ? .black : .hex(0x2A1E14),
            veil: dark ? .black.opacity(ic ? 0.5 : 0.36) : .hex(0x2A1E14, ic ? 0.3 : 0.12),
            dots: dots,
            hairline: ic ? 1 : 0.5)
        editorial.accentText = coralWords
        editorial.sidebar = ground
        editorial.paper = paper
        editorial.selection = ink.opacity(ic ? 0.18 : 0.1)
        editorial.hover = ink.opacity(0.045)
        editorial.card = box
        editorial.ground = .flat(ground)
        // Print has square corners; only the small controls keep a hair of rounding, like a stamped label.
        editorial.radius = RadiusScale(compact: 2, control: 2, card: 0, box: 0, sheet: 0, modal: 0)
        // The sheet is a page laid on the page: a rule for an edge, no shadow.
        editorial.sheet = SheetLook(edge: ink.opacity(ic ? 0.6 : 0.22), edgeWidth: ic ? 1 : 0.5, shadows: [])
        editorial.objectShadows = []
        // Cards that float lift only a little, a sheet of paper on a desk.
        editorial.floatingShadows = [ShadowLayer(color: editorial.shadow.opacity(dark ? 0.5 : 0.12), radius: 10, y: 3)]
        editorial.modalShadows = [ShadowLayer(color: editorial.shadow.opacity(dark ? 0.6 : 0.2), radius: 24, y: 10)]
        editorial.face = face
        // The toast is a block of ink with paper words and a coral doing-word.
        editorial.toast = ToastColours(fill: dark ? .hex(0xF2EDE3) : .hex(0x1C1916), text: dark ? .hex(0x1C1916) : .hex(0xF6F4EF),
                                       action: dark ? .hex(0xA83520) : .hex(0xF08C73), danger: dark ? .hex(0x9C1339) : .hex(0xFF8FA0),
                                       done: dark ? .hex(0x2E6B3C) : .hex(0x7FC28E), edge: .clear)
        editorial.style = ThemeStyle(
            display: .init(weight: .semibold, scale: 1.25, tracking: -0.012, lineSpacing: 0),
            label: .init(tracking: 0.01),
            body: .init(),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: true,
            selection: .bar,
            focus: .ring,
            iconWeight: .regular,
            links: .accent,
            greyscale: false,
            grain: 0,
            dots: .hues,
            homePanel: .deepColour,
            serifRoles: [.display, .label],
            smallCapsLabels: true,
            headRule: ic ? 3 : 2,
            homeSpot: true,
            halftone: ic ? 0 : 0.16)
        return editorial
    }
}
