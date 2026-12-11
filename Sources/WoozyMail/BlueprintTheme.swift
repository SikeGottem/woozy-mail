// The Blueprint theme: an architectural drafting sheet. Deep Prussian cobalt with luminous cyan drafting lines in dark mode, and crisp engineering vellum with cobalt technical ink in light mode; monospaced technical face, lined controls, ruled cards, hairline row dividers, bar selection and sharp square geometry.
import SwiftUI

extension Theme {
    static let blueprint = Theme(
        id: "blueprint",
        name: "Blueprint",
        summary: "Architectural drafting sheet: Prussian cobalt, cyan hairlines and technical type.",
        font: ThemeFont(
            families: ["SF Mono", "Menlo"],
            fallback: .monospaced,
            howToGet: "Blueprint uses Menlo, which ships with macOS; without it, it falls back to the system monospaced font.",
            style: TypeFace(titleTracking: 0.2, boldWeight: .semibold)
        ),
        category: .retro
    ) { dark, ic, face in
        MailInk.blueprint(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// Technical drafting tokens: Prussian blueprint in dark, clean architectural vellum in light.
    static func blueprint(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let draftingInk: Color = dark ? (ic ? .white : .hex(0xE8F4FF)) : (ic ? .hex(0x061D3D) : .hex(0x0B2B57))
        let cyan: Color = dark ? .hex(0x5CE1FF) : (ic ? .hex(0x084699) : .hex(0x0E57B8))
        let paper: Color = dark ? .hex(0x0D2442) : .hex(0xF2F7FC)
        let ground: Color = dark ? .hex(0x081A32) : .hex(0xE4EEF8)
        let dots: [Color] = dark
            ? [.hex(0x5CE1FF), .hex(0xC29EFF), .hex(0x64E6C8), .hex(0x8FA8FF), .hex(0x9CB8D4), .hex(0xE0A0CE), .hex(0xFF8AB4), .hex(0x70D4F5)]
            : [.hex(0x0E57B8), .hex(0x6B42B8), .hex(0x0B7A72), .hex(0x364EB8), .hex(0x526B87), .hex(0x8F5484), .hex(0xB83268), .hex(0x0F78A8)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: draftingInk,
            secondary: dark ? (ic ? .hex(0xCCE6FF) : .hex(0x9BC4EB)) : (ic ? .hex(0x1D406E) : .hex(0x345987)),
            accent: cyan,
            amber: dark ? .hex(0xFFD070) : (ic ? .hex(0x6E3F00) : .hex(0x7C4800)),
            red: dark ? .hex(0xFF948E) : (ic ? .hex(0x981A18) : .hex(0xAA2220)),
            green: dark ? .hex(0x7EE6B0) : (ic ? .hex(0x125B38) : .hex(0x196E45)),
            surface: paper,
            rim: cyan.opacity(ic ? 0.78 : (dark ? 0.34 : 0.28)),
            wash: cyan.opacity(ic ? 0.16 : 0.08),
            rule: cyan.opacity(ic ? 0.72 : (dark ? 0.28 : 0.22)),
            buttonFill: cyan.opacity(ic ? 0.22 : 0.11),
            onAccent: dark ? .hex(0x06192E) : .white,
            raised: dark ? .hex(0x133057) : .hex(0xFAFDFE),
            shadow: .black,
            veil: dark ? .black.opacity(ic ? 0.68 : 0.52) : .hex(0x081A32, ic ? 0.32 : 0.18),
            dots: dots,
            hairline: ic ? 1 : 0.75
        )
        ink.accentText = dark ? (ic ? .hex(0x96EEFF) : .hex(0x6CE4FF)) : (ic ? .hex(0x063E8A) : .hex(0x0B4EA6))
        ink.sidebar = ground
        ink.paper = paper
        ink.selection = cyan.opacity(ic ? 0.24 : 0.14)
        ink.hover = cyan.opacity(0.07)
        ink.card = cyan.opacity(dark ? (ic ? 0.12 : 0.07) : (ic ? 0.10 : 0.055))
        ink.ground = .flat(ground)
        ink.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        ink.sheet = SheetLook(edge: cyan.opacity(ic ? 0.78 : (dark ? 0.36 : 0.28)), edgeWidth: 1, shadows: [])
        ink.objectShadows = []
        ink.floatingShadows = [ShadowLayer(color: .black.opacity(dark ? 0.5 : 0.16), radius: 14, y: 6)]
        ink.modalShadows = [ShadowLayer(color: .black.opacity(dark ? 0.6 : 0.22), radius: 24, y: 12)]
        ink.toast = ToastColours(
            fill: dark ? .hex(0xE8F4FF) : .hex(0x0B2B57),
            text: dark ? .hex(0x081A32) : .hex(0xF2F7FC),
            action: dark ? .hex(0x0A4B9E) : .hex(0x6CE4FF),
            danger: dark ? .hex(0x9E1918) : .hex(0xFFA098),
            done: dark ? .hex(0x125E3A) : .hex(0x7EE6B0),
            edge: cyan.opacity(0.45)
        )
        ink.face = face
        ink.style = ThemeStyle(
            display: .init(weight: .semibold, scale: 0.96, uppercase: true, tracking: 0.05, lineSpacing: 0),
            label: .init(weight: .medium, scale: 0.88, uppercase: true, tracking: 0.06),
            body: .init(scale: 0.92),
            controls: .lined,
            primary: .filled,
            cards: .ruled,
            rowRules: true,
            selection: .bar,
            focus: .outline,
            iconWeight: .regular,
            links: .accent,
            greyscale: false,
            grain: ic ? 0 : 0.04,
            dots: .hues,
            homePanel: .ground,
            headRule: ic ? 2 : 1
        )
        return ink
    }
}
