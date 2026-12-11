// The Nordic theme: crisp Scandinavian frost glass over cool glacial alabaster and pale ice mist, deep fjord slate ink and a steel-blue accent; in dark, quiet arctic twilight glass.
import SwiftUI

extension Theme {
    static let nordic = Theme(
        id: "nordic",
        name: "Nordic",
        summary: "Crisp frost glass over glacial mist, steel blue.",
        font: nil,
        category: .glass
    ) { dark, ic, _ in
        MailInk.nordic(dark: dark, increaseContrast: ic, face: TypeFace(titleTracking: -0.35, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Cool architectural glass: icy mist and slate in light, deep fjord twilight in dark.
    static func nordic(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let slate: Color = .hex(0x233346)
        let frost: Color = .hex(0xDCEBFF)
        let shade: Color = dark ? .black : .hex(0x1B2D44)
        let edgeIC: Color = dark ? .hex(0x889CB4) : .hex(0x63768C)
        let dots: [Color] = dark
            ? [.hex(0x72B2FA), .hex(0xB496F2), .hex(0x5ED0C8), .hex(0x8B9AF5), .hex(0x9BAEC4), .hex(0xCF9AC4), .hex(0xEC82A6), .hex(0x64CAED)]
            : [.hex(0x1B64C4), .hex(0x784AC4), .hex(0x148280), .hex(0x3F55BF), .hex(0x63758A), .hex(0x98648E), .hex(0xC23D74), .hex(0x1680AD)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: dark ? (ic ? .white : .hex(0xECF2FA)) : (ic ? .hex(0x0B1522) : .hex(0x172434)),
            secondary: dark ? (ic ? .hex(0xD4E0EE) : .hex(0xB6C6D8)) : (ic ? .hex(0x2D3E52) : .hex(0x425468)),
            accent: dark ? (ic ? .hex(0x2561A8) : .hex(0x2B6CB8)) : (ic ? .hex(0x1A5296) : .hex(0x2362AD)),
            amber: dark ? .hex(0xF5C46E) : (ic ? .hex(0x693E00) : .hex(0x7A4900)),
            red: dark ? .hex(0xFF948D) : (ic ? .hex(0x961B1A) : .hex(0xA82322)),
            green: dark ? .hex(0x82DCB0) : (ic ? .hex(0x145A3D) : .hex(0x1C6E4B)),
            surface: dark ? .hex(0x161F2B) : .hex(0xF6F9FC),
            rim: ic ? edgeIC : (dark ? frost.opacity(0.12) : .white.opacity(0.86)),
            wash: dark ? frost.opacity(ic ? 0.14 : 0.07) : slate.opacity(ic ? 0.10 : 0.05),
            rule: ic ? edgeIC : (dark ? frost.opacity(0.14) : slate.opacity(0.12)),
            buttonFill: dark ? frost.opacity(ic ? 0.20 : 0.11) : slate.opacity(ic ? 0.15 : 0.08),
            onAccent: .white,
            raised: dark ? .hex(0x202D3E) : .hex(0xFCFEFF),
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x132032, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = dark ? (ic ? .hex(0x9ED0FF) : .hex(0x82BFFF)) : (ic ? .hex(0x174885) : .hex(0x1E5699))
        ink.sidebar = dark ? .hex(0x101823) : .hex(0xE6EEF7)
        ink.paper = dark ? .hex(0x17212E) : .hex(0xF8FBFF)
        ink.selection = dark ? frost.opacity(ic ? 0.22 : 0.13) : slate.opacity(ic ? 0.16 : 0.09)
        ink.hover = dark ? frost.opacity(0.06) : slate.opacity(0.045)
        ink.card = dark ? frost.opacity(ic ? 0.10 : 0.07) : .white.opacity(ic ? 0.90 : 0.58)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = dark
                ? [(0x1A2D46, .topLeading, CGSize(width: 0.85, height: 0.7)), (0x1B253A, .topTrailing, CGSize(width: 0.65, height: 0.6)),
                   (0x172C3D, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0x1E2942, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
                : [(0xCEE2F6, .topLeading, CGSize(width: 0.85, height: 0.7)), (0xEBF2FA, .topTrailing, CGSize(width: 0.7, height: 0.65)),
                   (0xD8EAF2, .bottomTrailing, CGSize(width: 0.75, height: 0.65)), (0xDCE4F7, .bottomLeading, CGSize(width: 0.7, height: 0.7))]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 7, control: 10, card: 13, box: 15, sheet: 18, modal: 22)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : (dark ? frost.opacity(0.16) : .white.opacity(0.90)),
            edgeWidth: ic ? 1 : 0.85,
            shadows: ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.36 : 0.08), radius: 22, y: 10)],
            glass: ic ? nil : (dark ? frost.opacity(0.075) : .white.opacity(0.56))
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.44 : 0.10), radius: 8, y: 3)]
        ink.floatingShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.54 : 0.16), radius: 20, y: 8),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: shade.opacity(dark ? 0.62 : 0.22), radius: 32, y: 16),
            ShadowLayer(color: shade.opacity(dark ? 0.30 : 0.06), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: dark ? .hex(0x233245) : .hex(0x172434),
            text: .hex(0xEDF3FA),
            action: .hex(0x88C4FF),
            danger: .hex(0xFFA098),
            done: .hex(0x82E0B4),
            edge: ic ? edgeIC : .white.opacity(0.10)
        )
        ink.face = face
        return ink
    }
}
