// The Matcha theme: frosted rice-paper sheets over a soft sage and warm cream wash, deep forest ink, a rich matcha green accent and calm rounded corners; in dark, mossy tea-house glass over deep cypress.
import SwiftUI

extension Theme {
    static let matcha = Theme(
        id: "matcha",
        name: "Matcha",
        summary: "Frosted rice-paper glass over a soft sage wash, forest green.",
        font: nil,
        category: .glass
    ) { dark, ic, _ in
        MailInk.matcha(dark: dark, increaseContrast: ic, face: TypeFace(titleTracking: -0.3, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Calm botanical tokens: warm rice paper and sage mist in light, deep cypress and mossy glass in dark.
    /// Under Increase Contrast the wash flattens, sheets turn solid and every edge firms up.
    static func matcha(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let moss: Color = .hex(0x283A2C)
        let mist: Color = .hex(0xE6F2E4)
        let shade: Color = dark ? .black : .hex(0x1E3324)
        let edgeIC: Color = dark ? .hex(0x88A08D) : .hex(0x637A68)
        let dots: [Color] = dark
            ? [.hex(0x6CB4F5), .hex(0xBA98EB), .hex(0x6AD4B4), .hex(0x909DF5), .hex(0xA4B5A7), .hex(0xD49EBE), .hex(0xEB86A6), .hex(0x6EC8E0)]
            : [.hex(0x1E6AC8), .hex(0x7E4EC4), .hex(0x168A6E), .hex(0x4658C4), .hex(0x687C6C), .hex(0x9C6886), .hex(0xC64272), .hex(0x1A84A8)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xEEF4EC)) : (ic ? .hex(0x0D1910) : .hex(0x1B2B1F)),
            secondary: dark ? (ic ? .hex(0xD7E4D5) : .hex(0xBCCBB9)) : (ic ? .hex(0x2D4232) : .hex(0x415646)),
            accent: dark ? (ic ? .hex(0x276E46) : .hex(0x2E7D4F)) : (ic ? .hex(0x1F5E39) : .hex(0x2C6E46)),
            amber: dark ? .hex(0xF5C26B) : (ic ? .hex(0x693F00) : .hex(0x784800)),
            red: dark ? .hex(0xFF938A) : (ic ? .hex(0x961B15) : .hex(0xA6241E)),
            green: dark ? .hex(0x8EE0A6) : (ic ? .hex(0x165934) : .hex(0x1E6B40)),
            surface: dark ? .hex(0x18221B) : .hex(0xF7FAF5),
            rim: ic ? edgeIC : (dark ? mist.opacity(0.11) : .white.opacity(0.8)),
            wash: dark ? mist.opacity(ic ? 0.14 : 0.07) : moss.opacity(ic ? 0.11 : 0.055),
            rule: ic ? edgeIC : (dark ? mist.opacity(0.13) : moss.opacity(0.12)),
            buttonFill: dark ? mist.opacity(ic ? 0.2 : 0.11) : moss.opacity(ic ? 0.15 : 0.085),
            onAccent: .white,
            raised: dark ? .hex(0x223026) : .hex(0xFCFEFA),
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x142619, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = dark ? (ic ? .hex(0xA8F0BE) : .hex(0x88DCA3)) : (ic ? .hex(0x185231) : .hex(0x1F5E39))
        ink.sidebar = dark ? .hex(0x111914) : .hex(0xE8F0E5)
        ink.paper = dark ? .hex(0x19241D) : .hex(0xF9FCF7)
        ink.selection = dark ? mist.opacity(ic ? 0.22 : 0.13) : moss.opacity(ic ? 0.16 : 0.095)
        ink.hover = dark ? mist.opacity(0.06) : moss.opacity(0.045)
        ink.card = dark ? mist.opacity(ic ? 0.10 : 0.07) : .white.opacity(ic ? 0.90 : 0.56)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = dark
                ? [(0x1C3325, .topLeading, CGSize(width: 0.8, height: 0.7)), (0x1D2820, .topTrailing, CGSize(width: 0.65, height: 0.6)),
                   (0x273522, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0x192C23, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
                : [(0xD3E6CE, .topLeading, CGSize(width: 0.8, height: 0.7)), (0xF2F0DF, .topTrailing, CGSize(width: 0.7, height: 0.65)),
                   (0xE1ECD8, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0xCEE1C9, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 11, card: 15, box: 17, sheet: 20, modal: 24)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : (dark ? mist.opacity(0.14) : .white.opacity(0.85)),
            edgeWidth: ic ? 1 : 0.75,
            shadows: ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.34 : 0.08), radius: 22, y: 10)],
            glass: ic ? nil : (dark ? mist.opacity(0.07) : .white.opacity(0.56))
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.42 : 0.10), radius: 8, y: 3)]
        ink.floatingShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.52 : 0.15), radius: 20, y: 8),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.05), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.62 : 0.22), radius: 32, y: 16),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x28382D) : .hex(0x1B2B1F),
            text: .hex(0xF1F7EF),
            action: .hex(0x8FE3AC),
            danger: .hex(0xFFA098),
            done: .hex(0x8FE3AC),
            edge: ic ? edgeIC : .white.opacity(0.10)
        )
        ink.face = face
        return ink
    }
}
