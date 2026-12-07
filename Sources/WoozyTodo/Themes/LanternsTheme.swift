// Lanterns: a festival night, warm paper lanterns rising slowly into a deep blue-violet sky full of faint stars; dark, in the Scenes family.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let lanterns: Theme = {
        let band = Theme.sceneBand
        let surface = rgb(12, 12, 28)
        let night = rgb(26, 24, 66)
        let violet = rgb(46, 34, 86)
        let warm = rgb(150, 70, 60)
        let gold = rgb(255, 196, 120)
        let rose = rgb(255, 160, 140)
        let colors = SkyColors(isDark: true, surface: surface, primary: rgb(244, 240, 248), secondary: rgb(218, 212, 232),
                               accent: rgb(255, 206, 160), amber: rgb(255, 206, 120), red: rgb(255, 150, 160), green: rgb(126, 228, 166),
                               mist: rgb(220, 200, 240),
                               dots: [rgb(140, 160, 250), rgb(180, 160, 250), rgb(120, 190, 235), rgb(170, 170, 205)])
        func layer(_ kind: SceneryLayer.Kind, _ opacity: Double, blend: SceneryBlend = .screen, x: CGFloat = 0, width: CGFloat = 1, clearOfWords: Bool = false) -> SceneryLayer {
            SceneryLayer(kind, opacity: opacity, region: SceneryRegion(x: x, y: 0, width: width, height: 1, points: band), blend: blend, clearOfWords: clearOfWords)
        }
        return sky(id: "lanterns", name: "Lanterns", colors: colors,
                   panel: [
                       // The night: deep blue at the top, violet lower down.
                       sky(night, violet, surface, band: band),
                       // Faint stars, twinkling slowly.
                       layer(.starfield(.init(count: 40, seed: 9, colors: [.same(rgb(230, 226, 255))], minSize: 0.6, maxSize: 1.4, twinkle: 0.5, twinkleSpeed: 0.2,
                                              brightness: 0.6, twinkleDepth: 0.8)), 0.8),
                       // A warm glow low in the scene, where the lanterns come from. Breathes slowly.
                       layer(.aurora(.init(colors: [.same(warm)], centerY: 0.82, amplitude: 0.06, thickness: 0.45, blur: 18, speed: 0.03)), 0.75),
                       // Far lanterns: small and slow, across the width.
                       layer(.particles(.init(style: .embers, count: 18, seed: 41, colors: [.same(gold), .same(rose)], speed: 6, direction: -88, drift: 6,
                                              minSize: 3, maxSize: 4.5, speedSpread: 0.5, intensity: 1.5)), 0.8, x: 0.3, width: 0.7),
                       // Near lanterns: few, larger, warmer, kept right of the date.
                       layer(.particles(.init(style: .embers, count: 8, seed: 17, colors: [.same(gold)], speed: 10, direction: -84, drift: 10,
                                              minSize: 6, maxSize: 9, speedSpread: 0.6, intensity: 2)), 1, x: 0.5, width: 0.4, clearOfWords: true),
                       fade(surface, band: band),
                   ],
                   pill: [pillSky(night, violet),
                          SceneryLayer(.particles(.init(style: .embers, count: 4, seed: 3, colors: [.same(gold)], speed: 5, direction: -88, drift: 4,
                                                        minSize: 1.4, maxSize: 2.2, intensity: 0.7)), opacity: 0.7, blend: .screen)],
                   extremes: [.same(surface), .same(rgb(92, 60, 96))],
                   rippleColors: [.same(rgb(255, 206, 160))]).inFamily(.scenes)
    }()
}
