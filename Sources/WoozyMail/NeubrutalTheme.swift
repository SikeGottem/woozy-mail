// The Neubrutal theme: a style theme, not a tint. A loud yellow ground (near-black in dark), every box a block with a thick outline and a hard offset shadow, events, the open row, project tiles, picked chips, cards and toasts as flat saturated colour blocks (pink, coral, orange, lime, mint, cyan, blue, lilac) with black words, square outlined marks, black rules, heavier running text and black underlined links.
import SwiftUI
import WoozyMailCore

extension Theme {
    static let neubrutal = Theme(
        id: "neubrutal", name: "Neubrutal", summary: "Yellow, thick outlines, hard shadows and flat colour.",
        font: ThemeFont(families: ["Avenir Next"], fallback: .default,
                        howToGet: "Neubrutal is drawn in Avenir Next, which isn't on this Mac, so it uses the system font.",
                        style: TypeFace(titleTracking: -0.3, mediumForRegular: true))
    ) { dark, ic, face in
        MailInk.neubrutal(dark: dark, increaseContrast: ic, face: face)
    }
}

extension MailInk {
    /// The loud palette, the same in both appearances: each fill with the hue it stands for, so a calendar's or a project's own
    /// colour lands on the nearest. The hues are spread over the cool ones calendars and projects mostly wear (Classic's dots
    /// run blue, purple, teal, indigo, magenta, cyan), so those land on fills that tell apart at a glance: purple on pink, teal
    /// on lime, indigo on lilac. Black words clear 7:1 on every one; there is no yellow, which is the ground.
    static let neubrutalFills: [ThemeStyle.Loud.Fill] = [
        .init(colour: .hex(0xFF7AC6), hue: 268),  // pink, for purples
        .init(colour: .hex(0xFF7A5C), hue: 330),  // coral, for magentas and reds
        .init(colour: .hex(0xFFA238), hue: 30),   // orange, for reds, oranges and yellows
        .init(colour: .hex(0xB8F02E), hue: 182),  // lime, for teals
        .init(colour: .hex(0x4BE3A6), hue: 120),  // mint, for greens
        .init(colour: .hex(0x38D2F2), hue: 198),  // cyan, for cyans
        .init(colour: .hex(0x82A6FF), hue: 212),  // blue, for blues
        .init(colour: .hex(0xB99CFF), hue: 240),  // lilac, for indigos
    ]

    /// Words on every loud block, in both appearances.
    static let neubrutalBlockWords: Color = .hex(0x111111)

    /// Light: black ink, black 2 pt outlines and black hard shadows on a yellow ground, warm white sheets, cyan cards, orange picks
    /// and a lime open row. Dark: a near-black ground and sheets, cream ink and outlines, the light theme's yellow as the hard
    /// shadow, and the same loud blocks with black words; cards and picks there are deep violet and deep teal so cream words read.
    static func neubrutal(dark: Bool, increaseContrast ic: Bool, face: TypeFace) -> MailInk {
        let ink: Color = dark ? .hex(0xF5EFE3) : .hex(0x111111)
        let ground: Color = dark ? .hex(0x141414) : .hex(0xFFD93D)
        let paper: Color = dark ? .hex(0x1F1E1C) : .hex(0xFFFBF0)
        let raised: Color = dark ? .hex(0x2A2826) : .white
        // The block shadow: black on the yellow, the yellow itself on black.
        let block: Color = dark ? .hex(0xFFD23F) : .hex(0x111111)
        let outlineWidth: CGFloat = ic ? 2.5 : 2
        // Flat, saturated, in Classic's slot order (blue, purple, teal, indigo, slate, mauve, magenta, cyan).
        let dots: [UInt32] = dark
            ? [0x6E9BFF, 0xB98CFF, 0x2FD0C8, 0x8A8CFF, 0x9AA6B4, 0xC9A3C6, 0xFF6EC0, 0x4FC8F5]
            : [0x2F6BFF, 0x9B5CFF, 0x00A6A6, 0x4B4BE0, 0x5E6B7A, 0xA0789E, 0xE0389A, 0x12A9E0]
        var neubrutal = MailInk(
            isDark: dark, increaseContrast: ic,
            primary: ink,
            secondary: dark ? .hex(ic ? 0xE2DACB : 0xC9C1B2) : .hex(ic ? 0x2E2A25 : 0x45403A),
            // A loud lilac: black words on it in both appearances.
            accent: dark ? .hex(0xB49BFF) : .hex(0xA685FF),
            amber: dark ? .hex(0xFFC15A) : .hex(0x7A4300),
            red: dark ? .hex(0xFF8A7A) : .hex(0xB3150C),
            green: dark ? .hex(0x6EDB8F) : .hex(0x1C7036),
            surface: paper,
            rim: ink,
            wash: ink.opacity(dark ? 0.1 : 0.07),
            rule: ink,
            buttonFill: ink.opacity(dark ? 0.16 : 0.12),
            onAccent: .black,
            raised: raised,
            shadow: block,
            // A flat veil: white in light, so the yellow under it pales to lemon rather than going olive and the command bar's
            // black block stands out; black in dark.
            veil: dark ? .black.opacity(0.7) : .white.opacity(0.72),
            dots: dots.map { Color.hex($0) },
            hairline: ic ? 2 : 1.5)
        neubrutal.accentText = dark ? .hex(0xC4B0FF) : .hex(0x5A2FC2)
        neubrutal.sidebar = ground
        neubrutal.paper = paper
        // A picked chip: a flat orange block (a deep teal in dark, where its words are cream).
        neubrutal.selection = dark ? .hex(0x0E4F5C) : .hex(0xFFA238)
        neubrutal.hover = ink.opacity(dark ? 0.1 : 0.07)
        // In-flow cards are flat cyan (a deep violet in dark), outlined like every other box.
        neubrutal.card = dark ? .hex(0x3B2A80) : .hex(0x7FE3F5)
        neubrutal.ground = .flat(ground)
        neubrutal.radius = RadiusScale(compact: 2, control: 4, card: 6, box: 6, sheet: 8, modal: 10)
        // Every block stands on a solid shadow, offset down and right, no blur. Drawn from a shape behind the block (a hair of
        // inset), so the block's own outline casts no second ring over its fill; every block here is opaque.
        func hard(_ offset: CGFloat) -> [ShadowLayer] { [ShadowLayer(color: block, radius: 0, x: offset, y: offset, inset: 0.01)] }
        neubrutal.sheet = SheetLook(edge: ink, edgeWidth: outlineWidth, shadows: hard(6))
        neubrutal.objectShadows = hard(4)
        neubrutal.floatingShadows = hard(6)
        neubrutal.modalShadows = hard(8)
        neubrutal.face = face
        // The toast is a pink block with black words, in both appearances.
        neubrutal.toast = ToastColours(fill: .hex(0xFF7AC6), text: neubrutalBlockWords, action: neubrutalBlockWords,
                                       danger: .hex(0x6E0A00), done: .hex(0x053016), edge: neubrutalBlockWords)
        neubrutal.style = ThemeStyle(
            display: .init(weight: .heavy, scale: 1.12, tracking: -0.015),
            // Demi bold, not heavy: chunky, while a row of chips still fits the width it had.
            label: .init(weight: .semibold),
            body: .init(),
            links: .underlinedInk,
            homePanel: .ground,
            squareShapes: true,
            outline: .init(width: outlineWidth, colour: ink),
            hardShadow: .init(offset: 4, colour: block),
            // The open row: a lime block in light, which every word colour clears; a deep magenta one in dark, under cream words.
            loud: .init(fills: neubrutalFills, plain: .white, openRow: dark ? .hex(0x6A0E46) : .hex(0xB8F02E), words: neubrutalBlockWords))
        return neubrutal
    }
}

/// A task's tick in a loud style: an outlined square, white while open, a lilac square inside it once started, lime with a
/// black check when done.
struct LoudTick: View {
    var done: Bool
    var started = false
    var size: CGFloat = 18
    @Environment(\.ink) private var ink

    var body: some View {
        let words = ink.style.loud?.words ?? .black
        ZStack {
            Rectangle().fill(done ? Color.hex(0xB8F02E) : .white)
            if done {
                Image(systemName: "checkmark").font(.system(size: size * 0.6, weight: .black)).foregroundStyle(words)
            } else if started {
                Rectangle().fill(ink.accent).overlay(Rectangle().strokeBorder(words, lineWidth: 1)).padding(size * 0.25)
            }
        }
        .overlay(Rectangle().strokeBorder(words, lineWidth: 2))
        .frame(width: size, height: size)
        .background(Rectangle().fill(ink.shadow).offset(x: 2, y: 2))
        .accessibilityHidden(true)
    }
}

/// A step's mark in a loud style: the tick's square, with waiting dashed and can-start plain.
struct LoudMarker: View {
    var state: StepState
    @Environment(\.ink) private var ink

    var body: some View {
        let words = ink.style.loud?.words ?? .black
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                switch state {
                case .done:
                    Rectangle().fill(Color.hex(0xB8F02E))
                    Image(systemName: "checkmark").font(.system(size: side * 0.6, weight: .black)).foregroundStyle(words)
                    Rectangle().strokeBorder(words, lineWidth: 2)
                case .doingNow:
                    Rectangle().fill(ink.accent)
                    Rectangle().fill(words).padding(side * 0.3)
                    Rectangle().strokeBorder(words, lineWidth: 2)
                case .canStart:
                    Rectangle().fill(.white)
                    Rectangle().strokeBorder(words, lineWidth: 2)
                case .waiting:
                    Rectangle().fill(ink.raised)
                    Rectangle().strokeBorder(ink.primary, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                }
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
