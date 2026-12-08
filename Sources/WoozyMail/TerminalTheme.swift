// The Terminal theme: a style theme drawn as a shell window. Always dark: one monospaced face (Menlo), phosphor green on near-black, square corners, no shadows, panes and cards drawn as thin green lines instead of filled blocks, the open row as an inverted line, and square dots and switches. It matches Woozy Todo's Terminal.
import SwiftUI

extension Theme {
    static let terminal = Theme(
        id: "terminal", name: "Terminal", summary: "Green on black in a monospaced face, like a shell window.",
        font: ThemeFont(families: ["Menlo"], fallback: .monospaced,
                        howToGet: "Terminal is drawn in Menlo, which isn't on this Mac, so it uses the system's monospaced font.",
                        style: TypeFace(titleTracking: 0, boldWeight: .bold)),
        alwaysDark: true
    ) { _, ic, face in
        MailInk.terminal(increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// One appearance, whatever the system says: a black window, near-black panes edged with a dim green line, pale green
    /// words and a phosphor-green accent. Colour is kept for meaning (amber, red, the project dots); everything else is the
    /// one green. Every word clears 4.5:1 on every pane; Increase Contrast makes the words white and the lines firmer.
    static func terminal(increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let phosphor: Color = .hex(0x4AF678)
        let ink: Color = ic ? .white : .hex(0xCDF8D4)
        let ground: Color = .black
        let paper: Color = .hex(0x080C09)
        // The bright half of the old sixteen colours, so projects and calendars tell apart on black.
        let dots: [UInt32] = [0x6CA8FF, 0xD68CFF, 0x5FD7D7, 0xE5C07B, 0xFF8F70, 0xA8B8AC, 0xFF87C8, 0x5FD7AF]
        var terminal = MailInk(
            isDark: true, increaseContrast: ic,
            primary: ink,
            secondary: ic ? .hex(0xBEEBC8) : .hex(0x8FC49B),
            accent: phosphor,
            amber: .hex(0xFFC850),
            red: .hex(0xFFA096),
            green: phosphor,
            surface: paper,
            rim: phosphor.opacity(ic ? 0.7 : 0.35),
            wash: phosphor.opacity(0.08),
            rule: phosphor.opacity(ic ? 0.6 : 0.28),
            buttonFill: phosphor.opacity(ic ? 0.25 : 0.14),
            onAccent: .black,
            raised: .hex(0x101811),
            shadow: .black,
            veil: .black.opacity(0.7),
            dots: dots.map { Color.hex($0) },
            hairline: 1)
        terminal.accentText = phosphor
        terminal.sidebar = ground
        terminal.paper = paper
        terminal.selection = phosphor.opacity(0.22)
        terminal.hover = phosphor.opacity(0.08)
        terminal.card = .hex(0x0D130E)
        terminal.ground = .flat(ground)
        terminal.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        // A pane is a line round near-black, like a split in a shell; nothing casts a shadow.
        terminal.sheet = SheetLook(edge: phosphor.opacity(ic ? 0.7 : 0.3), edgeWidth: 1, shadows: [])
        terminal.objectShadows = []
        terminal.floatingShadows = []
        terminal.modalShadows = []
        terminal.face = face
        // The toast is a status line: an inverted bar.
        terminal.toast = ToastColours(fill: .hex(0xCDF8D4), text: .black, action: .hex(0x004D1A), danger: .hex(0x8A0000),
                                      done: .hex(0x004D1A), edge: .clear)
        terminal.style = ThemeStyle(
            display: .init(weight: .bold, scale: 0.92, tracking: 0, lineSpacing: nil),
            label: .init(weight: .bold, scale: 0.88, tracking: 0),
            body: .init(scale: 0.88, tracking: 0),
            controls: .filled,
            primary: .filled,
            cards: .ruled,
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
