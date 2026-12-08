// The Editorial theme, named Broadsheet: a style theme drawn as a printed newspaper page. Every word in a serif (Charter, with New York small capitals for labels), black ink on newsprint or ivory ink on a near-black page, one red kept for what is late and for now, panes laid as columns on one sheet with hairline column rules, no fills, shadows or round corners, cards and events as ruled boxes, square printed marks, and pictures in grey under a halftone screen.
import SwiftUI

extension Theme {
    static let editorial = Theme(
        id: "editorial", name: "Broadsheet", summary: "Black ink on newsprint, set in serif columns.",
        font: ThemeFont(families: ["Charter"], fallback: .serif,
                        howToGet: "Broadsheet is set in Charter, which comes with macOS; without it, it uses the system serif.",
                        style: TypeFace(titleTracking: -0.3, boldWeight: .bold))
    ) { dark, ic, face in
        MailInk.editorial(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// One ink on one paper, and one red. The accent is the ink itself, so a primary button, today and the unread mark are
    /// printed solid in ink; links are underlined in ink. Every word clears 4.5:1 on the page; Increase Contrast firms the
    /// notes and the rules.
    static func editorial(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .hex(0xEDE6D6) : .hex(0x141210)
        // One continuous sheet of newsprint: the ground and the panes are the same paper.
        let paper: Color = dark ? .hex(0x131210) : .hex(0xF3EFE6)
        // What floats over the page (menus, the command bar, the event card): a cleaner sheet with an ink edge.
        let raised: Color = dark ? .hex(0x1C1A17) : .hex(0xFAF8F3)
        // The one red, kept for late, urgent and now.
        let red: Color = dark ? .hex(0xFF8A7A) : .hex(0xB0151B)
        // Marks told apart by tone of ink, never by hue.
        let tones: [UInt32] = dark
            ? [0xEDE6D6, 0xC9C1B1, 0xA69F91, 0xDCD4C4, 0xB7AFA0, 0x958E81, 0xD2CABA, 0xAEA798]
            : [0x141210, 0x46413A, 0x625C53, 0x2D2924, 0x534E46, 0x766F65, 0x3A362F, 0x5A544B]
        var editorial = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: ink.opacity(ic ? 0.86 : 0.72),
            accent: ink,
            // Amber and green keep their meaning, with most of the colour taken out, like a second ink run thin.
            amber: dark ? .hex(0xD8B46A) : .hex(0x7A5410),
            red: red,
            green: dark ? .hex(0x9CC4A2) : .hex(0x2F5B3A),
            surface: paper,
            rim: ink.opacity(ic ? 0.8 : 0.55),
            wash: ink.opacity(ic ? 0.12 : 0.06),
            rule: ink.opacity(ic ? 0.6 : 0.24),
            buttonFill: ink.opacity(ic ? 0.16 : 0.07),
            onAccent: paper,
            raised: raised,
            shadow: .black,
            veil: dark ? .black.opacity(ic ? 0.5 : 0.4) : .hex(0x141210, ic ? 0.3 : 0.14),
            dots: tones.map { Color.hex($0) },
            hairline: ic ? 1 : 0.5)
        editorial.accentText = ink
        editorial.sidebar = paper
        editorial.paper = paper
        editorial.selection = ink.opacity(ic ? 0.16 : 0.08)
        editorial.hover = ink.opacity(0.045)
        // No tinted boxes: a card is the area between two rules.
        editorial.card = .clear
        editorial.ground = .flat(paper)
        editorial.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        // A pane has no edge of its own: it is a column of the one page, set off by a column rule (`columnRules`).
        editorial.sheet = SheetLook(edge: .clear, edgeWidth: 0, shadows: [])
        editorial.objectShadows = []
        editorial.floatingShadows = []
        editorial.modalShadows = []
        editorial.face = face
        // The toast is a slug of reversed type: paper words on a block of ink.
        editorial.toast = ToastColours(fill: ink, text: paper, action: paper, danger: dark ? .hex(0xB0151B) : .hex(0xFF8A7A),
                                       done: paper, edge: .clear)
        editorial.style = ThemeStyle(
            display: .init(weight: .bold, scale: 1.25, tracking: -0.02, lineSpacing: 0),
            label: .init(tracking: 0.02),
            body: .init(),
            controls: .lined,
            primary: .filled,
            cards: .ruled,
            rowRules: true,
            selection: .bar,
            focus: .outline,
            iconWeight: .regular,
            links: .underlinedInk,
            greyscale: true,
            grain: 0,
            dots: .ink,
            homePanel: .ground,
            // Labels in New York, which has true small capitals; Charter has none.
            serifRoles: [.label],
            smallCapsLabels: true,
            headRule: ic ? 3 : 2,
            homeSpot: false,
            halftone: ic ? 0 : 0.16,
            squareShapes: true,
            columnRules: true,
            printedMarks: true)
        return editorial
    }
}
