// The Riso theme: a style theme printed like a two-colour risograph zine. Two spot inks only, a deep blue and a fluorescent orange, on cream paper (or a blue-black paper in dark): the list's pane a solid flood of blue with its words knocked out to paper, the open row a flood of orange with its words in the two inks' overprint, events as solid blocks and flat screens of the two inks, the primary a solid orange block, marks in orange, a little paper grain, no shadows and no third hue.
import SwiftUI

extension Theme {
    static let riso = Theme(
        id: "riso", name: "Riso", summary: "A two-ink print: floods of blue, orange blocks, paper words.",
        font: ThemeFont(families: ["Avenir Next"], fallback: .rounded,
                        howToGet: "Riso is drawn in Avenir Next, which isn't on this Mac, so it uses the rounded system font.",
                        style: TypeFace(titleTracking: -0.1, boldWeight: .heavy))
    ) { dark, ic, face in
        MailInk.riso(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// The two inks and their overprint. Blue carries words and floods, orange fills and marks; where blue is printed over
    /// orange they multiply to a near-black, which is the darkest thing on the sheet and the words on any orange block.
    private enum RisoInk {
        static let cream: UInt32 = 0xFBF8F1
        static let blue: UInt32 = 0x2337B4
        static let orange: UInt32 = 0xFF6C2F
        /// Blue over orange, multiplied.
        static let overprint: UInt32 = 0x231721
    }

    /// Cream paper with blue words, or a blue-black paper with the inks drawn light. Every word clears 4.5:1, paper words on
    /// the blue flood and overprint words on the orange blocks included.
    static func riso(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let cream: Color = .hex(RisoInk.cream)
        let blueInk: Color = .hex(RisoInk.blue)
        let orange: Color = .hex(RisoInk.orange)
        let overprint: Color = .hex(RisoInk.overprint)
        let paper: Color = dark ? .hex(0x161A2E) : cream
        let groundColour: Color = dark ? .hex(0x0E1122) : .hex(0xF1EADB)
        // The blue as words: the ink itself on cream, drawn light on the dark paper so it still reads.
        let blue: Color = dark ? .hex(0xA9B5FF) : blueInk
        let notes = ic ? 0.92 : 0.84
        var riso = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: blue,
            secondary: blue.opacity(notes),
            accent: orange,
            // Red, amber and green keep their meanings, pulled toward the inks: a pink-crimson apart from the orange, the
            // orange taken deep for amber, and a blue-green.
            amber: dark ? .hex(0xF5B55A) : .hex(0xB2410A),
            red: dark ? .hex(0xFF8FB4) : .hex(0xB4124E),
            green: dark ? .hex(0x6FD6AE) : .hex(0x1B6B50),
            surface: paper,
            rim: blue.opacity(ic ? 1 : 0.85),
            // Wells, tracks and the toolbar: a screen of an ink, orange on cream, the blue on the dark paper.
            wash: dark ? blueInk.opacity(ic ? 0.55 : 0.45) : orange.opacity(ic ? 0.22 : 0.16),
            rule: blue.opacity(ic ? 0.75 : 0.3),
            buttonFill: blue.opacity(ic ? 0.22 : 0.13),
            onAccent: overprint,
            raised: paper,
            shadow: .black,
            // Dimmed with the overprint, so what is behind a card stays a print and goes dark, not foggy.
            veil: overprint.opacity(dark ? 0.62 : 0.5),
            dots: Self.risoDots(dark: dark, paper: paper, blue: blue, orange: orange),
            hairline: ic ? 1 : 0.75)
        // The orange as words: deep on cream, lifted on the dark paper.
        riso.accentText = dark ? .hex(0xFF8A5C) : .hex(0xB8330A)
        riso.sidebar = groundColour
        riso.paper = paper
        riso.selection = blue.opacity(dark ? (ic ? 0.14 : 0.11) : (ic ? 0.16 : 0.12))
        riso.hover = blue.opacity(dark ? 0.1 : 0.06)
        // In-flow cards are a flat screen of one ink: orange on cream, blue on the dark paper.
        riso.card = dark ? Self.screen(RisoInk.blue, 0.45, on: 0x161A2E) : Self.screen(RisoInk.orange, 0.12, on: RisoInk.cream)
        riso.ground = .flat(groundColour)
        // Cut paper: nearly square.
        riso.radius = RadiusScale(compact: 3, control: 4, card: 4, box: 6, sheet: 6, modal: 8)
        // Sheets are drawn, not lifted: a solid line of the blue round the edge and no shadow anywhere.
        riso.sheet = SheetLook(edge: dark ? blue.opacity(0.6) : blueInk, edgeWidth: ic ? 2 : 1.5, shadows: [], edgeOnTop: true)
        riso.objectShadows = []
        riso.floatingShadows = []
        riso.modalShadows = []
        riso.face = face
        // The toast is a solid block of the blue, its words knocked out to paper.
        riso.toast = ToastColours(fill: blueInk, text: cream, action: .hex(0xFFBC9E), danger: .hex(0xFFC2D2), done: .hex(0xA8EFCB),
                                  edge: .clear)
        riso.style = ThemeStyle(
            display: .init(weight: .heavy, scale: 1.15, tracking: -0.01),
            label: .init(weight: .bold, scale: 0.93, tracking: 0),
            body: .init(),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: false,
            selection: .inverted,
            focus: .ring,
            iconWeight: .semibold,
            links: .accent,
            greyscale: false,
            grain: ic ? 0 : 0.09,
            dots: .hues,
            homePanel: .ground,
            duotone: true,
            knockout: true,
            flood: Self.risoFlood(dark: dark, ic: ic),
            eventInks: Self.risoEvents(dark: dark, paper: paper, words: blue),
            blockSegments: true,
            flatTools: true)
        return riso
    }

    /// The list's pane: a flood of the blue (deeper and darker on the dark paper), cream words knocked out of it, orange marks,
    /// the open row a flood of orange with overprint words, and calendars marked in cream, orange and light screens.
    private static func risoFlood(dark: Bool, ic: Bool) -> Flood {
        let cream: Color = .hex(RisoInk.cream)
        let orange: Color = .hex(RisoInk.orange)
        let overprint: Color = .hex(RisoInk.overprint)
        let block: Color = dark ? .hex(0x1E2C8E) : .hex(RisoInk.blue)
        let deep: Color = dark ? .hex(0x141E66) : .hex(0x1A2A8C)
        let lightBlue: Color = .hex(0xA9B8FF)
        let peach: Color = .hex(0xFFBC9E)
        return Flood(
            block: block, deep: deep, words: cream, notes: ic ? 0.94 : 0.86,
            mark: orange, onMark: overprint, accentWords: peach,
            red: .hex(0xFFC2D2), amber: .hex(0xFFD58A), green: .hex(0xA8EFCB),
            rule: cream.opacity(ic ? 0.6 : 0.3),
            // Blue, purple, teal, indigo, slate, mauve, magenta, cyan, as cream, orange and light screens of the two inks.
            dots: [0xFBF8F1, 0xFFBC9E, 0xA9B8FF, 0xD3DAFF, 0xC9C4D8, 0xFFDCCB, 0xFF6C2F, 0xE6EBFF].map { Color.hex($0) },
            open: InkBlock(colour: orange, words: overprint),
            events: EventInks(first: InkBlock(colour: cream, words: .hex(RisoInk.blue)),
                              second: InkBlock(colour: orange, words: overprint, notes: 0.86),
                              firstScreen: InkBlock(colour: deep, words: cream, edge: lightBlue),
                              secondScreen: InkBlock(colour: deep, words: cream, edge: peach),
                              firstTint: lightBlue, secondTint: peach),
            grain: ic ? 0 : 0.11)
    }

    /// Events on the sheets. On cream: solid blue with paper words, solid orange with overprint words, and flat screens of each
    /// with the full ink over them. On the dark paper a screen of orange would print brown, so screens are drawn as a line of
    /// the ink round the paper with the words in the ink.
    private static func risoEvents(dark: Bool, paper: Color, words: Color) -> EventInks {
        let cream: Color = .hex(RisoInk.cream)
        let blue: Color = .hex(RisoInk.blue)
        let orange: Color = .hex(RisoInk.orange)
        let overprint: Color = .hex(RisoInk.overprint)
        if dark {
            let orangeWords: Color = .hex(0xFF8A5C)
            return EventInks(first: InkBlock(colour: blue, words: cream, notes: 0.86),
                             second: InkBlock(colour: orange, words: overprint, notes: 0.86),
                             firstScreen: InkBlock(colour: paper, words: words, edge: .hex(0x6F7FE0)),
                             secondScreen: InkBlock(colour: paper, words: orangeWords, edge: orange),
                             firstTint: .hex(0x7F8EF0), secondTint: orangeWords)
        }
        return EventInks(first: InkBlock(colour: blue, words: cream, notes: 0.86),
                         second: InkBlock(colour: orange, words: overprint, notes: 0.86),
                         firstScreen: InkBlock(colour: screen(RisoInk.blue, 0.28, on: RisoInk.cream), words: blue),
                         secondScreen: InkBlock(colour: screen(RisoInk.orange, 0.3, on: RisoInk.cream), words: overprint, notes: 0.86),
                         firstTint: screen(RisoInk.blue, 0.55, on: RisoInk.cream), secondTint: screen(RisoInk.orange, 0.75, on: RisoInk.cream))
    }

    /// A flat screen of an ink at `share` on a paper, as one solid colour.
    private static func screen(_ ink: UInt32, _ share: Double, on paper: UInt32) -> Color {
        let i = Contrast.RGBA(.hex(ink)), p = Contrast.RGBA(.hex(paper))
        return Color(red: p.r + (i.r - p.r) * share, green: p.g + (i.g - p.g) * share, blue: p.b + (i.b - p.b) * share)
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
