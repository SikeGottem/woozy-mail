// The Swiss theme: International Typographic Style. Stark alabaster (or studio matte black in dark), Helvetica Neue heavy display headers, crisp structural outlines, tight 2pt hard offset shadows, signal vermilion accents, hairline row rules and zero corner radius.
import SwiftUI

extension Theme {
    static let swiss = Theme(
        id: "swiss",
        name: "Swiss",
        summary: "Bauhaus modernism: crisp outlines, tight hard shadows, Helvetica and signal red.",
        font: ThemeFont(
            families: ["Helvetica Neue"],
            fallback: .default,
            howToGet: "Swiss uses Helvetica Neue, which ships with macOS; without it, it uses the system font.",
            style: TypeFace(titleTracking: -0.4, boldWeight: .bold)
        ),
        category: .editorial
    ) { dark, ic, face in
        MailInk.swiss(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// International Typographic Style: crisp black/white geometry, signal vermilion and structural outlines.
    static func swiss(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let stroke: Color = dark ? .hex(0xF2F1EC) : .hex(0x111111)
        let paper: Color = dark ? .hex(0x141414) : .hex(0xFAF9F5)
        let ground: Color = dark ? .hex(0x0B0B0B) : .hex(0xEEEDE7)
        let signalRed: Color = dark ? (ic ? .hex(0xD92B1E) : .hex(0xE03224)) : (ic ? .hex(0xB81E12) : .hex(0xCC2416))
        let redWords: Color = dark ? (ic ? .hex(0xFF8C80) : .hex(0xFF786B)) : (ic ? .hex(0xA6190E) : .hex(0xBA2014))
        let dots: [Color] = dark
            ? [.hex(0x6EB0FF), .hex(0xBD94F5), .hex(0x5CD6C0), .hex(0x8C9BFF), .hex(0xA8A8A8), .hex(0xDA9AC2), .hex(0xF57CA6), .hex(0x64C8EE)]
            : [.hex(0x0058CC), .hex(0x703AC4), .hex(0x0B7A72), .hex(0x344BC4), .hex(0x636363), .hex(0x945280), .hex(0xC22862), .hex(0x0E74A8)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: stroke,
            secondary: dark ? (ic ? .hex(0xDCDAD3) : .hex(0xB5B3AC)) : (ic ? .hex(0x333333) : .hex(0x4D4D4A)),
            accent: signalRed,
            amber: dark ? .hex(0xF5C468) : (ic ? .hex(0x6E3F00) : .hex(0x7A4800)),
            red: redWords,
            green: dark ? .hex(0x82DBA4) : (ic ? .hex(0x125A34) : .hex(0x1A6B40)),
            surface: paper,
            rim: stroke.opacity(ic ? 0.85 : 0.45),
            wash: stroke.opacity(ic ? 0.14 : 0.06),
            rule: stroke.opacity(ic ? 0.72 : 0.25),
            buttonFill: stroke.opacity(ic ? 0.20 : 0.09),
            onAccent: .white,
            raised: dark ? .hex(0x1E1E1E) : .white,
            shadow: stroke,
            veil: dark ? .black.opacity(ic ? 0.70 : 0.52) : .black.opacity(ic ? 0.34 : 0.18),
            dots: dots,
            hairline: ic ? 1.25 : 1
        )
        ink.accentText = redWords
        ink.sidebar = ground
        ink.paper = paper
        ink.selection = stroke.opacity(ic ? 0.22 : 0.11)
        ink.hover = stroke.opacity(0.05)
        ink.card = dark ? .hex(0x1B1B1B) : .white
        ink.ground = .flat(ground)
        ink.radius = RadiusScale(compact: 0, control: 0, card: 0, box: 0, sheet: 0, modal: 0)
        let edgeColor = dark ? stroke.opacity(ic ? 0.9 : 0.55) : stroke
        let hardShade = dark ? Color.black : Color.hex(0x111111)
        ink.sheet = SheetLook(
            edge: edgeColor,
            edgeWidth: ic ? 2 : 1.5,
            shadows: ic ? [] : [ShadowLayer(color: hardShade, radius: 0, x: 3, y: 3)],
            edgeOnTop: true
        )
        ink.objectShadows = []
        ink.floatingShadows = [ShadowLayer(color: hardShade, radius: 0, x: 4, y: 4)]
        ink.modalShadows = [ShadowLayer(color: hardShade, radius: 0, x: 6, y: 6)]
        ink.toast = ToastColours(
            fill: stroke,
            text: paper,
            action: dark ? .hex(0xB81E12) : .hex(0xFF8C80),
            danger: dark ? .hex(0xA6190E) : .hex(0xFF948A),
            done: dark ? .hex(0x125A34) : .hex(0x82E0A8),
            edge: stroke
        )
        ink.face = face
        ink.style = ThemeStyle(
            display: .init(weight: .bold, scale: 1.15, uppercase: false, tracking: -0.025, lineSpacing: 0),
            label: .init(weight: .bold, scale: 0.90, uppercase: true, tracking: 0.05),
            body: .init(),
            controls: .filled,
            primary: .filled,
            cards: .filled,
            rowRules: true,
            selection: .bar,
            focus: .outline,
            iconWeight: .semibold,
            links: .accent,
            greyscale: false,
            grain: 0,
            dots: .hues,
            homePanel: .ground,
            headRule: 2,
            outline: ThemeStyle.Outline(width: ic ? 1.75 : 1.25, colour: edgeColor),
            hardShadow: ic ? nil : ThemeStyle.HardShadow(offset: 2, colour: hardShade)
        )
        return ink
    }
}
