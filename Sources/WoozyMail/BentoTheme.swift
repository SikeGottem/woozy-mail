// The Bento theme: a web design system's soft pastel layer translated value for value: slate-violet inks, a four-corner wash for the ground, frosted glass sheets the wash shows through, each with a bright rim and a soft shadow, bigger radii, a green accent, lilac cards and a dark toast.
import SwiftUI

extension Theme {
    static let bento = Theme(
        id: "bento", name: "Bento", summary: "Frosted glass over a pastel wash, with a green accent.",
        font: ThemeFont(families: ["Satoshi", "Satoshi Variable"], fallback: .default,
                        howToGet: "Bento is drawn in Satoshi, which isn't on this Mac, so it uses the system font. Satoshi is free from fontshare.com: download it, open the font files and click Install, then reopen Woozy Mail.",
                        style: TypeFace(titleTracking: -0.5, boldWeight: .semibold))
    ) { dark, ic, face in
        MailInk.bento(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// The source's tokens: light, dark, and the third value each takes under Increase Contrast. Every pair of words on its
    /// ground clears 4.5:1; Increase Contrast pales the tints, drops the wash and puts a firm edge on every card.
    static func bento(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        // The light-mode shadow is a violet-tinted ink, never black; dark mode's is black.
        let shade: Color = dark ? .black : .hex(0x3C285A)
        let edgeIC: Color = dark ? .hex(0x8C869A) : .hex(0x8A8496)
        let label: Color = dark ? .hex(0xF1EEF6) : .hex(0x2A2233)
        let labelIC: Color = dark ? .white : .hex(0x1E1826)
        // Dot hues: the source's domain dots (schedule blue, inbox violet, customers rose, billing orange) and its chart inks,
        // in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan) so a project keeps its place.
        let dots: [Color] = dark
            ? [.hex(0x7D97F5), .hex(0xB48CEB), .hex(0xF09AB5), .hex(0x9DB0FF), .hex(0xA9A2B8), .hex(0xC6A5F2), .hex(0xF2A57C), .hex(0xE0C06A)]
            : [.hex(0x5B7CF0), .hex(0x9B6BE0), .hex(0xE0607E), .hex(0x4560C8), .hex(0x9C96A8), .hex(0x7A4FB5), .hex(0xF08A2E), .hex(0x8C6A14)]
        var ink = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ic ? labelIC : label,
            secondary: dark ? (ic ? .hex(0xDCD7E4) : .hex(0xC3BCD1)) : (ic ? .hex(0x3F3849) : .hex(0x575064)),
            accent: dark ? (ic ? .hex(0x1F6B48) : .hex(0x2E7D58)) : (ic ? .hex(0x1A5A3D) : .hex(0x2B7553)),
            amber: dark ? (ic ? .hex(0xFFC56B) : .hex(0xF2B65C)) : (ic ? .hex(0x6E4300) : .hex(0x834C00)),
            red: dark ? (ic ? .hex(0xFF9B93) : .hex(0xFF8E8A)) : (ic ? .hex(0x9A1B14) : .hex(0xAE242A)),
            green: dark ? (ic ? .hex(0xA6E6C1) : .hex(0x86DBAA)) : (ic ? .hex(0x195C3B) : .hex(0x21734A)),
            surface: dark ? .hex(0x1E1B26) : .hex(0xF6F4FA),
            rim: ic ? edgeIC : (dark ? .hex(0xFFFFFF, 0.07) : .hex(0x3C285A, 0.08)),
            wash: dark ? .hex(0xF1EEF6, ic ? 0.16 : 0.08) : .hex(0x2A2233, ic ? 0.10 : 0.05),
            rule: ic ? edgeIC : (dark ? .hex(0xF1EEF6, 0.12) : .hex(0x2A2233, 0.10)),
            buttonFill: dark ? .hex(0xF1EEF6, ic ? 0.22 : 0.13) : .hex(0x2A2233, ic ? 0.14 : 0.08),
            onAccent: .white,
            raised: dark ? .hex(0x2A2634) : .white,
            shadow: shade,
            veil: dark ? .black.opacity(ic ? 0.6 : 0.45) : .hex(0x1E1628, ic ? 0.30 : 0.16),
            dots: dots,
            hairline: ic ? 1 : 0.5)
        ink.accentText = dark ? (ic ? .hex(0xA4F0C8) : .hex(0x7FD9A8)) : (ic ? .hex(0x1A5A3D) : .hex(0x1F6646))
        ink.sidebar = dark ? .hex(0x14121B) : .hex(0xF4F2F8)
        ink.paper = dark ? .hex(0x1E1B26) : .white
        ink.selection = dark ? .hex(0xF1EEF6, ic ? 0.22 : 0.13) : .hex(0x2A2233, ic ? 0.14 : 0.08)
        ink.hover = dark ? .hex(0xF1EEF6, 0.06) : .hex(0x2A2233, 0.04)
        // In-flow cards (the brief, the waiting reply, notes) take the lilac tint, the source's colour for messages.
        // Over glass the tint is see-through too, so the wash carries on under a card.
        ink.card = dark ? (ic ? .hex(0x1B1624) : .hex(0xC9A8F0, 0.10)) : (ic ? .hex(0xF7F0FA) : .hex(0xC9A3E6, 0.22))
        // The four-corner wash: lavender-blue top left, peach top right, cream bottom right, lilac bottom left. Flat under
        // Increase Contrast.
        if ic {
            ink.ground = .flat(ink.sidebar)
        } else {
            let corners: [(UInt32, UnitPoint, CGSize)] = [
                // Deeper than the source's corners: glass needs colour behind it to read as glass.
                (dark ? 0x232A52 : 0xD5DFFB, .topLeading, CGSize(width: 0.8, height: 0.7)),
                (dark ? 0x3D2230 : 0xFADDD3, .topTrailing, CGSize(width: 0.7, height: 0.65)),
                (dark ? 0x352D18 : 0xF9EBC4, .bottomTrailing, CGSize(width: 0.8, height: 0.7)),
                (dark ? 0x30224A : 0xE6D5F5, .bottomLeading, CGSize(width: 0.7, height: 0.7)),
            ]
            ink.ground = .wash(base: ink.sidebar, stops: corners.map { WashStop(color: .hex($0.0), center: $0.1, size: $0.2) })
        }
        ink.radius = RadiusScale(compact: 8, control: 10, card: 16, box: 16, sheet: 24, modal: 24)
        // The source's floating shadow: a hairline ring, a close soft layer and two large diffuse layers drawn from a smaller
        // shape (its negative spread). Increase Contrast keeps one firm edge and a short shadow.
        let float: [ShadowLayer] = ic
            ? [ShadowLayer(color: .black.opacity(0.25), radius: 12, y: 8, inset: 12)]
            : [ShadowLayer(color: shade.opacity(dark ? 0.2 : 0.04), radius: 2, y: 2),
               ShadowLayer(color: shade.opacity(dark ? 0.55 : 0.16), radius: 16, y: 14, inset: 10),
               ShadowLayer(color: shade.opacity(dark ? 0.5 : 0.18), radius: 32, y: 32, inset: 28)]
        let ring: Color = ic ? edgeIC : (dark ? .hex(0xFFFFFF, 0.07) : .hex(0x3C285A, 0.06))
        // The sheets are frosted glass: white (a pale lilac smoke in dark) the wash shows through, a bright rim where the
        // light catches the edge, and one soft shadow, because the inset layers would show through a see-through sheet.
        // Increase Contrast keeps the solid sheet and its firm edge.
        ink.sheet = ic
            ? SheetLook(edge: ring, edgeWidth: 1, shadows: float)
            : SheetLook(edge: dark ? .white.opacity(0.16) : .white.opacity(0.9), edgeWidth: 1,
                        shadows: [ShadowLayer(color: shade.opacity(dark ? 0.35 : 0.10), radius: 24, y: 12)],
                        glass: dark ? .hex(0xE9DEFF, 0.07) : .white.opacity(0.46))
        ink.floatingShadows = float
        // The open row: the source's selected-item capsule, a small lift.
        ink.objectShadows = ic ? [] : [ShadowLayer(color: shade.opacity(dark ? 0.6 : 0.22), radius: 11, y: 8, inset: 6)]
        ink.modalShadows = ic ? float : [ShadowLayer(color: shade.opacity(dark ? 0.5 : 0.12), radius: 32, y: 24)] + float
        ink.face = face
        ink.toast = ToastColours(
            fill: dark ? (ic ? .hex(0x4A4D4C) : .hex(0x3A3546)) : (ic ? .hex(0x111312) : .hex(0x221C2A)),
            text: dark ? .hex(0xF1EEF6) : .hex(0xF4F2F8),
            action: dark && ic ? .hex(0xA4F0C8) : .hex(0x7EE0AE),
            danger: ic ? (dark ? .hex(0xFFC2BC) : .hex(0xFF9B93)) : .hex(0xFF9B93),
            done: dark && ic ? .hex(0xA4F0C8) : .hex(0x7EE0AE),
            edge: ic ? edgeIC : .white.opacity(0.08))
        return ink
    }
}
