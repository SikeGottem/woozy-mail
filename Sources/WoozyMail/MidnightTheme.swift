// The Midnight theme: pitch-deep OLED obsidian with an electric-cobalt aurora glow and crisp smoked-silver glass sheets. Always dark.
import SwiftUI

extension Theme {
    static let midnight = Theme(
        id: "midnight",
        name: "Midnight",
        summary: "OLED obsidian glass over a subtle cobalt aurora, electric blue.",
        font: nil,
        alwaysDark: true,
        category: .minimal
    ) { _, ic, _ in
        MailInk.midnight(increaseContrast: ic, face: TypeFace(titleTracking: -0.35, boldWeight: .semibold))
    }
}

extension MailInk {
    /// Pitch-deep obsidian surfaces with luminous electric-cobalt glass highlights.
    static func midnight(increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let silver: Color = .hex(0xD8E6FF)
        let edgeIC: Color = .hex(0x8899B8)
        let dots: [Color] = [
            .hex(0x66B2FF), .hex(0xB894FF), .hex(0x52E0CC), .hex(0x8C9EFF),
            .hex(0x9BA8C2), .hex(0xDA98CC), .hex(0xFF7CA8), .hex(0x58D4F5),
        ]
        var ink = MailInk(
            isDark: true, increaseContrast: ic,
            primary: ic ? .white : .hex(0xF0F4FC),
            secondary: ic ? .hex(0xD6E0F0) : .hex(0xB0BDD4),
            accent: ic ? .hex(0x1E62CC) : .hex(0x2570E6),
            amber: .hex(0xFFC86B),
            red: .hex(0xFF8C86),
            green: .hex(0x6EE4A8),
            surface: .hex(0x0E121B),
            rim: ic ? edgeIC : silver.opacity(0.11),
            wash: silver.opacity(ic ? 0.14 : 0.065),
            rule: ic ? edgeIC : silver.opacity(0.13),
            buttonFill: silver.opacity(ic ? 0.20 : 0.11),
            onAccent: .white,
            raised: .hex(0x161C29),
            shadow: .black,
            veil: .black.opacity(ic ? 0.70 : 0.55),
            dots: dots,
            hairline: ic ? 1 : 0.5
        )
        ink.accentText = ic ? .hex(0x9ACCFF) : .hex(0x78BAFF)
        ink.sidebar = .hex(0x080A10)
        ink.paper = .hex(0x0F131C)
        ink.selection = silver.opacity(ic ? 0.22 : 0.125)
        ink.hover = silver.opacity(0.055)
        ink.card = silver.opacity(ic ? 0.10 : 0.065)
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = [
                (0x122244, .topLeading, CGSize(width: 0.85, height: 0.7)),
                (0x1A1638, .topTrailing, CGSize(width: 0.65, height: 0.6)),
                (0x0D2434, .bottomTrailing, CGSize(width: 0.75, height: 0.65)),
                (0x141B36, .bottomLeading, CGSize(width: 0.7, height: 0.7)),
            ]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 11, card: 14, box: 16, sheet: 20, modal: 24)
        ink.sheet = SheetLook(
            edge: ic ? edgeIC : silver.opacity(0.15),
            edgeWidth: ic ? 1 : 0.75,
            shadows: ic ? [] : [ShadowLayer(color: .black.opacity(0.55), radius: 24, y: 12)],
            glass: ic ? nil : silver.opacity(0.055)
        )
        ink.objectShadows = ic ? [] : [ShadowLayer(color: .black.opacity(0.50), radius: 10, y: 4)]
        ink.floatingShadows = [
            ShadowLayer(color: .black.opacity(0.65), radius: 22, y: 10),
            ShadowLayer(color: .black.opacity(0.35), radius: 2, y: 1),
        ]
        ink.modalShadows = [
            ShadowLayer(color: .black.opacity(0.72), radius: 34, y: 18),
            ShadowLayer(color: .black.opacity(0.35), radius: 3, y: 2),
        ]
        ink.toast = ToastColours(
            fill: .hex(0x1A2233),
            text: .hex(0xF0F4FC),
            action: .hex(0x7CC0FF),
            danger: .hex(0xFF948E),
            done: .hex(0x72E4AA),
            edge: ic ? edgeIC : silver.opacity(0.14)
        )
        ink.face = face
        return ink
    }
}
