// The Riso theme: a style theme printed in two spot inks on paper, like a risograph poster: blue for words and line work, a warm red-orange for fills and marks, their overprint where they meet, flat screens of the inks instead of shades, heavy Avenir Next, the open row a solid block of blue with its words knocked out to paper, and pictures turned into a duotone of the two inks with paper grain.
import SwiftUI

extension Theme {
    static let riso = Theme(
        id: "riso", name: "Riso", summary: "Two spot inks on paper: blue line work, red-orange fills.",
        font: ThemeFont(families: ["Avenir Next"], fallback: .rounded,
                        howToGet: "Riso is drawn in Avenir Next, which isn't on this Mac, so it uses the rounded system font.",
                        style: TypeFace(titleTracking: -0.1, boldWeight: .heavy))
    ) { dark, ic, face in
        MailInk.riso(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Blue and red-orange on cream paper, or the same two inks drawn light on a dark paper. Every word clears 4.5:1; words on
    /// an orange fill are the two inks' overprint, so even they are printed, not a third colour.
    static func riso(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let paper: Color = dark ? .hex(0x23201C) : .hex(0xFBF8F1)
        let groundColour: Color = dark ? .hex(0x1A1815) : .hex(0xF2ECDF)
        // The two inks. On dark paper they are drawn light, so the blue still carries words.
        let blue: Color = dark ? .hex(0x97A3FF) : .hex(0x2337B4)
        let orange: Color = dark ? .hex(0xFF6A3B) : .hex(0xEA4F1F)
        // The orange as words: deeper on cream so it reads there.
        let orangeWords: Color = dark ? .hex(0xFF6A3B) : .hex(0xA82F08)
        // Blue printed over the orange: the darkest thing on the sheet, and the words on an orange fill.
        let overprint: Color = .hex(0x201116)
        var riso = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: blue,
            secondary: blue.opacity(ic ? 0.92 : 0.84),
            accent: orange,
            // Red, amber and green keep their meanings: a crimson apart from the orange, an ochre, a print green.
            amber: dark ? .hex(0xE0B450) : .hex(0x7A5600),
            red: dark ? .hex(0xFF7A8A) : .hex(0xB0123A),
            green: dark ? .hex(0x6FCB8C) : .hex(0x1E6B3A),
            surface: paper,
            rim: blue.opacity(ic ? 1 : 0.85),
            wash: blue.opacity(ic ? 0.16 : 0.09),
            rule: blue.opacity(ic ? 0.75 : 0.3),
            buttonFill: blue.opacity(ic ? 0.22 : 0.13),
            onAccent: dark ? paper : overprint,
            raised: paper,
            shadow: .black,
            veil: groundColour.opacity(0.7),
            dots: Self.risoDots(dark: dark, paper: paper, blue: blue, orange: orange),
            hairline: ic ? 1 : 0.75)
        riso.accentText = orangeWords
        riso.sidebar = groundColour
        riso.paper = paper
        riso.selection = blue.opacity(dark ? (ic ? 0.14 : 0.11) : (ic ? 0.16 : 0.12))
        riso.hover = blue.opacity(dark ? 0.1 : 0.06)
        // In-flow cards are a flat screen of the orange, as a poster's tinted boxes.
        riso.card = orange.opacity(dark ? 0.1 : 0.11)
        riso.ground = .flat(groundColour)
        riso.radius = RadiusScale(compact: 8, control: 12, card: 14, box: 16, sheet: 18, modal: 22)
        // Sheets are drawn, not lifted: a solid blue line round the edge and no shadow anywhere.
        riso.sheet = SheetLook(edge: blue, edgeWidth: ic ? 2 : 1.5, shadows: [], edgeOnTop: true)
        riso.objectShadows = []
        riso.floatingShadows = []
        riso.modalShadows = []
        riso.face = face
        // The toast is a solid block of the blue, its words knocked out to paper.
        riso.toast = ToastColours(fill: .hex(0x2337B4), text: .hex(0xFBF8F1), action: .hex(0xFFB59A),
                                  danger: .hex(0xFFC2CC), done: .hex(0xB5F0C8), edge: .clear)
        riso.style = ThemeStyle(
            display: .init(weight: .heavy, scale: 1.15, tracking: -0.01),
            label: .init(weight: .bold, tracking: 0.01),
            body: .init(),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: false,
            selection: .inverted,
            focus: .ring,
            iconWeight: .bold,
            links: .accent,
            greyscale: false,
            grain: ic ? 0 : 0.09,
            dots: .hues,
            homePanel: .ground,
            duotone: true,
            knockout: true)
        return riso
    }

    /// Eight marks in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan), each a screen of the blue
    /// over a screen of the orange: the nearest each hue comes in two inks, and never red, amber or green.
    private static func risoDots(dark: Bool, paper: Color, blue: Color, orange: Color) -> [Color] {
        // (blue, orange) screen strengths per slot.
        let screens: [(Double, Double)] = [(1, 0), (1, 0.5), (0.6, 0), (1, 0.22), (0.5, 0.2), (0.55, 0.45), (0.8, 0.7), (0.4, 0)]
        let p = Contrast.RGBA(paper), b = Contrast.RGBA(blue), o = Contrast.RGBA(orange)
        return screens.map { sb, so in
            func channel(_ paper: Double, _ blue: Double, _ orange: Double) -> Double {
                let withBlue = paper * (1 - sb) + blue * sb
                // On cream the inks multiply (an overprint); on dark paper they are laid light over each other.
                return dark ? withBlue * (1 - so * 0.6) + orange * so * 0.6 : withBlue * (1 - so + orange * so)
            }
            return Color(red: channel(p.r, b.r, o.r), green: channel(p.g, b.g, o.g), blue: channel(p.b, b.b, o.b))
        }
    }
}
