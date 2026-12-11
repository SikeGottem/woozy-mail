// The Sakura theme: frosted petal glass over a rose-quartz and warm blush wash, deep plum-espresso ink and a berry-rose accent; in dark, velvety plum-dusk glass.
import SwiftUI

extension Theme {
    static let sakura = Theme(
        id: "sakura",
        name: "Sakura",
        summary: "Frosted blossom glass over rose-quartz petals, berry rose.",
        font: nil,
        category: .glass
    ) { dark, ic, _ in
        MailInk.sakura(dark: dark, increaseContrast: ic, face: TypeFace(titleTracking: -0.3, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Blossom glass: soft petal wash with deep plum ink in light, velvety dusk plum in dark.
    static func sakura(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let plum: Color = .hex(0x472436)
        let petal: Color = .hex(0xFFE3EC)
        let shade: Color = dark ? .black : .hex(0x4F1E37)
        let edgeIC: Color = dark ? .hex(0xA68997) : .hex(0x826072)
        let dots: [Color] = dark
            ? [.hex(0x78B0FA), .hex(0xC694F2), .hex(0x66D2BA), .hex(0x949CF5), .hex(0xBDA4B0), .hex(0xE09AC4), .hex(0xF57EA6), .hex(0x6EC6EB)]
            : [.hex(0x2068CC), .hex(0x864BC4), .hex(0x168A7B), .hex(0x4856C4), .hex(0x826A78), .hex(0xA6628E), .hex(0xC4356B), .hex(0x1A82B0)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xF8EDF1)) : (ic ? .hex(0x1D0A14) : .hex(0x2E1622)),
            secondary: dark ? (ic ? .hex(0xE4D1DA) : .hex(0xCDB4C0)) : (ic ? .hex(0x4A293A) : .hex(0x603C4E)),
            accent: dark ? (ic ? .hex(0x9E2756) : .hex(0xB33264)) : (ic ? .hex(0x8E1E4B) : .hex(0xA8295C)),
            amber: dark ? .hex(0xF7C272) : (ic ? .hex(0x6B3E00) : .hex(0x7A4700)),
            red: dark ? .hex(0xFF948E) : (ic ? .hex(0x96181A) : .hex(0xA82022)),
            green: dark ? .hex(0x88DBA4) : (ic ? .hex(0x165934) : .hex(0x1E6B40)),
            surface: dark ? .hex(0x22161D) : .hex(0xFDF7F9),
            rim: ic ? edgeIC : (dark ? petal.opacity(0.12) : .white.opacity(0.84)),
            wash: dark ? petal.opacity(ic ? 0.15 : 0.075) : plum.opacity(ic ? 0.11 : 0.055),
            rule: ic ? edgeIC : (dark ? petal.opacity(0.14) : plum.opacity(0.13)),
            buttonFill: dark ? petal.opacity(ic ? 0.20 : 0.11) : plum.opacity(ic ? 0.15 : 0.085),
            onAccent: .white,
            raised: dark ? .hex(0x2E1F28) : .hex(0xFFFBFC),
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x2D111E, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = dark ? (ic ? .hex(0xFFA8C8) : .hex(0xFF8FB8)) : (ic ? .hex(0x821843) : .hex(0x94204F))
        ink.sidebar = dark ? .hex(0x191016) : .hex(0xF5E5EC)
        ink.paper = dark ? .hex(0x23171F) : .hex(0xFDF8FA)
        ink.selection = dark ? petal.opacity(ic ? 0.22 : 0.13) : plum.opacity(ic ? 0.16 : 0.095)
        ink.hover = dark ? petal.opacity(0.06) : plum.opacity(0.045)
        ink.card = dark ? petal.opacity(ic ? 0.10 : 0.07) : .white.opacity(ic ? 0.90 : 0.56)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = dark
                ? [(0x381C2E, .topLeading, CGSize(width: 0.8, height: 0.7)), (0x2A1A29, .topTrailing, CGSize(width: 0.65, height: 0.6)),
                   (0x3B2028, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0x321B35, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
                : [(0xF7CFE0, .topLeading, CGSize(width: 0.8, height: 0.7)), (0xFCECE6, .topTrailing, CGSize(width: 0.7, height: 0.65)),
                   (0xF4D7E4, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0xEBD4EE, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : (dark ? petal.opacity(0.14) : .white.opacity(0.88)),
            edgeWidth: ic ? 1 : 0.8,
            shadows: ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.35 : 0.09), radius: 22, y: 10)],
            glass: ic ? nil : (dark ? petal.opacity(0.07) : .white.opacity(0.55))
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.42 : 0.11), radius: 8, y: 3)]
        ink.floatingShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.52 : 0.16), radius: 20, y: 8),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.62 : 0.22), radius: 32, y: 16),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x36222E) : .hex(0x2E1622),
            text: .hex(0xFAF0F4),
            action: .hex(0xFF9BC0),
            danger: .hex(0xFFA098),
            done: .hex(0x8FE0AA),
            edge: ic ? edgeIC : .white.opacity(0.10)
        )
        ink.face = face
        return ink
    }
}
