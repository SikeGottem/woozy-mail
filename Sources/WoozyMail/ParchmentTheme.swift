// The Parchment theme: eye-strain-free warm book-cream paper with sepia ink and deep teal accents; in dark, a calm solarized ocean-teal inkwell with sunlit cream words.
import SwiftUI

extension Theme {
    static let parchment = Theme(
        id: "parchment",
        name: "Parchment",
        summary: "Warm book-cream paper and deep teal, solarized inkwell in dark.",
        font: nil,
        category: .editorial
    ) { dark, ic, _ in
        MailInk.parchment(dark: dark, increaseContrast: ic, face: TypeFace(design: .serif, titleTracking: -0.15, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Warm low-glare reading sheets inspired by fine paper and classic Solarized tones.
    static func parchment(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let sepia: Color = .hex(0x463B2D)
        let cream: Color = .hex(0xEAE2CE)
        let shade: Color = dark ? .black : .hex(0x423522)
        let edgeIC: Color = dark ? .hex(0x7B9AA4) : .hex(0x7A6D5B)
        let dots: [Color] = dark
            ? [.hex(0x6AB0EE), .hex(0xB894EB), .hex(0x52D0C2), .hex(0x8B9AF2), .hex(0x96B0B8), .hex(0xD298BE), .hex(0xEC82A2), .hex(0x5CC4E2)]
            : [.hex(0x1E62B8), .hex(0x7848B8), .hex(0x0E7A74), .hex(0x4052B8), .hex(0x766A5A), .hex(0x966084), .hex(0xBE3868), .hex(0x147A9E)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xEDE6D6)) : (ic ? .hex(0x1A140C) : .hex(0x2B2218)),
            secondary: dark ? (ic ? .hex(0xCFE0E4) : .hex(0xA8C0C6)) : (ic ? .hex(0x433829) : .hex(0x584B3A)),
            accent: dark ? (ic ? .hex(0x1A6B68) : .hex(0x1F7A76)) : (ic ? .hex(0x145E5B) : .hex(0x1A6E6A)),
            amber: dark ? .hex(0xF5C268) : (ic ? .hex(0x6E3F00) : .hex(0x7D4900)),
            red: dark ? .hex(0xFF948A) : (ic ? .hex(0x9A1C16) : .hex(0xAD241E)),
            green: dark ? .hex(0x86DBA0) : (ic ? .hex(0x195C34) : .hex(0x226E40)),
            surface: dark ? .hex(0x0D242C) : .hex(0xF8F2E4),
            rim: ic ? edgeIC : (dark ? cream.opacity(0.11) : sepia.opacity(0.11)),
            wash: dark ? cream.opacity(ic ? 0.14 : 0.065) : sepia.opacity(ic ? 0.11 : 0.055),
            rule: ic ? edgeIC : (dark ? cream.opacity(0.14) : sepia.opacity(0.14)),
            buttonFill: dark ? cream.opacity(ic ? 0.20 : 0.10) : sepia.opacity(ic ? 0.15 : 0.085),
            onAccent: .white,
            raised: dark ? .hex(0x153540) : .hex(0xFCF8EE),
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x2C2214, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = dark ? (ic ? .hex(0x88EAE4) : .hex(0x6ADCD5)) : (ic ? .hex(0x10524F) : .hex(0x165E5A))
        ink.sidebar = dark ? .hex(0x081B22) : .hex(0xEFE8D6)
        ink.paper = dark ? .hex(0x0F2932) : .hex(0xFAF5E8)
        ink.selection = dark ? cream.opacity(ic ? 0.22 : 0.13) : sepia.opacity(ic ? 0.16 : 0.095)
        ink.hover = dark ? cream.opacity(0.06) : sepia.opacity(0.045)
        ink.card = dark ? cream.opacity(ic ? 0.10 : 0.07) : sepia.opacity(ic ? 0.08 : 0.055)
        ink.ground = .flat(ink.sidebar)
        ink.radius = RadiusScale(compact: 6, control: 9, card: 11, box: 13, sheet: 15, modal: 20)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : (dark ? cream.opacity(0.13) : sepia.opacity(0.13)),
            edgeWidth: ic ? 1 : 0.5,
            shadows: ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.40 : 0.07), radius: 10, y: 3)]
        )
        ink.objectShadows = []
        ink.floatingShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.54 : 0.16), radius: 18, y: 7),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.62 : 0.22), radius: 30, y: 14),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x1A3D49) : .hex(0x2B2218),
            text: .hex(0xFAF4E6),
            action: .hex(0x74E4DC),
            danger: .hex(0xFFA098),
            done: .hex(0x88E0A6),
            edge: ic ? edgeIC : .white.opacity(0.10)
        )
        ink.face = face
        return ink
    }
}
