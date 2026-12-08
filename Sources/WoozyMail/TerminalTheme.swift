// The Terminal theme: a style theme drawn as a text-mode screen. One monospaced face (Menlo), square corners, no shadows, solid blocks of the old sixteen-colour palette (a navy ground, black sheets, plum cards, a cyan cursor colour) in dark, white paper on the old dialog grey in light, the open row as an inverted block, and square dots and switches.
import SwiftUI

extension Theme {
    static let terminal = Theme(
        id: "terminal", name: "Terminal", summary: "Monospace on solid blocks of colour, like a text-mode screen.",
        font: ThemeFont(families: ["Menlo"], fallback: .monospaced,
                        howToGet: "Terminal is drawn in Menlo, which isn't on this Mac, so it uses the system's monospaced font.",
                        style: TypeFace(titleTracking: 0, boldWeight: .bold))
    ) { dark, ic, face in
        MailInk.terminal(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Dark: a navy ground the list sits on, black sheets, plum cards and a blue raised block, white words and a cyan accent.
    /// Light: the same structure as a printout: white paper on the old dialog grey, pale plum cards, black words and a deep blue
    /// accent. Every word clears 4.5:1 on every block; Increase Contrast makes the notes and the rules firmer.
    static func terminal(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .white : .black
        let ground: Color = dark ? .hex(0x000080) : .hex(0xC0C0C0)
        let paper: Color = dark ? .black : .hex(0xFFFFFF)
        let accent: Color = dark ? .hex(0x55FFFF) : .hex(0x0000AA)
        let dots: [UInt32] = dark
            ? [0x6E6EFF, 0xB070FF, 0x00B8B8, 0x9090FF, 0xB0B0B0, 0xD090D0, 0xFF60FF, 0x60E0FF]
            : [0x0000AA, 0x6A00AA, 0x007070, 0x3333CC, 0x555555, 0x804880, 0xAA00AA, 0x006A99]
        var terminal = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: dark ? (ic ? .hex(0xE0E0E0) : .hex(0xC0C0C0)) : (ic ? .hex(0x1A1A1A) : .hex(0x3A3A3A)),
            accent: accent,
            amber: dark ? .hex(0xFFFF55) : .hex(0x664600),
            red: dark ? .hex(0xFF8A8A) : .hex(0x990000),
            green: dark ? .hex(0x55FF55) : .hex(0x006600),
            surface: paper,
            rim: ink.opacity(ic ? 0.8 : 0.35),
            wash: ink.opacity(dark ? 0.16 : 0.08),
            rule: ink.opacity(ic ? 0.7 : 0.32),
            buttonFill: ink.opacity(dark ? (ic ? 0.3 : 0.2) : (ic ? 0.18 : 0.11)),
            onAccent: dark ? .black : .white,
            raised: dark ? .hex(0x0000AA) : .white,
            shadow: .black,
            veil: .black.opacity(dark ? 0.6 : 0.3),
            dots: dots.map { Color.hex($0) },
            hairline: 1)
        terminal.accentText = accent
        terminal.sidebar = ground
        terminal.paper = paper
        terminal.selection = dark ? .hex(0x0000AA) : .hex(0xA9E4E4)
        terminal.hover = ink.opacity(dark ? 0.12 : 0.06)
        terminal.card = dark ? .hex(0x660066) : .hex(0xEDD5ED)
        terminal.ground = .flat(ground)
        terminal.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        // Blocks meet blocks: no edge, no shadow; Increase Contrast gives the sheet a solid 1 pt edge.
        terminal.sheet = SheetLook(edge: ic ? ink : .clear, edgeWidth: ic ? 1 : 0, shadows: [])
        terminal.objectShadows = []
        terminal.floatingShadows = []
        terminal.modalShadows = []
        terminal.face = face
        // The toast is a block of its own: the old dialog grey in dark, a navy block in light.
        terminal.toast = dark
            ? ToastColours(fill: .hex(0xC0C0C0), text: .black, action: .hex(0x0000AA), danger: .hex(0xA00000),
                           done: .hex(0x005A00), edge: .clear)
            : ToastColours(fill: .hex(0x000080), text: .white, action: .hex(0x55FFFF), danger: .hex(0xFF8A8A),
                           done: .hex(0x55FF55), edge: .clear)
        terminal.style = ThemeStyle(
            display: .init(weight: .bold, scale: 0.92, tracking: 0, lineSpacing: nil),
            label: .init(weight: .bold, scale: 0.88, tracking: 0),
            body: .init(scale: 0.88, tracking: 0),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: false,
            selection: .inverted,
            focus: .outline,
            iconWeight: .semibold,
            links: .accent,
            greyscale: false,
            grain: 0,
            dots: .hues,
            homePanel: .ground,
            squareShapes: true)
        return terminal
    }
}
