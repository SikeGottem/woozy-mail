// The Dusk theme: luminous frosted glass over a golden-hour coral and lavender twilight wash, deep indigo ink and a sunset coral accent; in dark, rich midnight-violet glass.
import SwiftUI

extension Theme {
    static let dusk = Theme(
        id: "dusk",
        name: "Dusk",
        summary: "Frosted twilight glass over coral and lavender, sunset coral.",
        font: nil,
        category: .glass
    ) { dark, ic, _ in
        MailInk.dusk(dark: dark, increaseContrast: ic, face: TypeFace(titleTracking: -0.35, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Golden-hour twilight: coral and lavender glow behind luminous glass in light, midnight violet in dark.
    static func dusk(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let indigo: Color = .hex(0x2A2346)
        let glow: Color = .hex(0xEFE3FF)
        let shade: Color = dark ? .black : .hex(0x302050)
        let edgeIC: Color = dark ? .hex(0x968EB0) : .hex(0x70648C)
        let dots: [Color] = dark
            ? [.hex(0x78B0FF), .hex(0xC296F8), .hex(0x62D4C0), .hex(0x94A0FA), .hex(0xAEA4C4), .hex(0xDC9AC8), .hex(0xF584A4), .hex(0x68C8EE)]
            : [.hex(0x2068D0), .hex(0x804CC8), .hex(0x168A7C), .hex(0x4656CC), .hex(0x766B8E), .hex(0xA46494), .hex(0xC83C74), .hex(0x1882B4)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xF2EEFA)) : (ic ? .hex(0x120E24) : .hex(0x211B38)),
            secondary: dark ? (ic ? .hex(0xDCD4EE) : .hex(0xC0B6D6)) : (ic ? .hex(0x362E52) : .hex(0x4D436A)),
            accent: dark ? (ic ? .hex(0xB83D24) : .hex(0xCC4A2E)) : (ic ? .hex(0xA4311A) : .hex(0xBD3E24)),
            amber: dark ? .hex(0xF7C670) : (ic ? .hex(0x6B3E00) : .hex(0x7A4800)),
            red: dark ? .hex(0xFF948C) : (ic ? .hex(0x96181A) : .hex(0xA82022)),
            green: dark ? .hex(0x86DDA8) : (ic ? .hex(0x165934) : .hex(0x1E6B40)),
            surface: dark ? .hex(0x1B1729) : .hex(0xFAF7FC),
            rim: ic ? edgeIC : (dark ? glow.opacity(0.13) : .white.opacity(0.86)),
            wash: dark ? glow.opacity(ic ? 0.15 : 0.075) : indigo.opacity(ic ? 0.11 : 0.055),
            rule: ic ? edgeIC : (dark ? glow.opacity(0.14) : indigo.opacity(0.13)),
            buttonFill: dark ? glow.opacity(ic ? 0.21 : 0.12) : indigo.opacity(ic ? 0.15 : 0.085),
            onAccent: .white,
            raised: dark ? .hex(0x27213B) : .hex(0xFDFBFF),
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x1C1430, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = dark ? (ic ? .hex(0xFFB49A) : .hex(0xFF9A7B)) : (ic ? .hex(0x8C2612) : .hex(0x9E2F18))
        ink.sidebar = dark ? .hex(0x13101F) : .hex(0xEEE6F4)
        ink.paper = dark ? .hex(0x1D182C) : .hex(0xFBF9FD)
        ink.selection = dark ? glow.opacity(ic ? 0.22 : 0.13) : indigo.opacity(ic ? 0.16 : 0.095)
        ink.hover = dark ? glow.opacity(0.06) : indigo.opacity(0.045)
        ink.card = dark ? glow.opacity(ic ? 0.10 : 0.07) : .white.opacity(ic ? 0.90 : 0.56)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = dark
                ? [(0x3A2136, .topLeading, CGSize(width: 0.85, height: 0.7)), (0x242048, .topTrailing, CGSize(width: 0.7, height: 0.65)),
                   (0x3B232B, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0x2A1E46, .bottomLeading, CGSize(width: 0.75, height: 0.7))]
                : [(0xFAD2C2, .topLeading, CGSize(width: 0.8, height: 0.7)), (0xDDD6FA, .topTrailing, CGSize(width: 0.75, height: 0.65)),
                   (0xF7DFC4, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0xE6D3F5, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 12, card: 16, box: 18, sheet: 22, modal: 24)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : (dark ? glow.opacity(0.16) : .white.opacity(0.88)),
            edgeWidth: ic ? 1 : 0.85,
            shadows: ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.36 : 0.10), radius: 24, y: 12)],
            glass: ic ? nil : (dark ? glow.opacity(0.075) : .white.opacity(0.54))
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.44 : 0.11), radius: 8, y: 3)]
        ink.floatingShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.54 : 0.16), radius: 20, y: 8),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.62 : 0.22), radius: 32, y: 16),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x2F2646) : .hex(0x211B38),
            text: .hex(0xF4F0FA),
            action: .hex(0xFFA282),
            danger: .hex(0xFFA098),
            done: .hex(0x8BE0AE),
            edge: ic ? edgeIC : .white.opacity(0.10)
        )
        ink.face = face
        return ink
    }
}
