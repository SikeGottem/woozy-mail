// Forest: a dark theme of deep woodland at first light, a mossy band with slow pale-gold shafts of light falling from above.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// Deep forest at first light: moss in the canopy, pale gold shafts turning slowly. Dark.
    static let forest: Theme = {
        let surface = rgb(10, 17, 13)
        let moss = rgb(44, 66, 38)
        let canopy = rgb(22, 38, 26)
        let gold = rgb(236, 208, 140)
        return sky(id: "forest", name: "Forest",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(240, 240, 228), secondary: rgb(220, 224, 208),
                                     accent: gold, amber: rgb(255, 204, 120), red: rgb(255, 150, 156), green: rgb(126, 226, 164),
                                     mist: rgb(226, 222, 180),
                                     dots: [rgb(130, 160, 240), rgb(160, 150, 230), rgb(110, 184, 220), rgb(160, 172, 196)]),
                   panel: [sky(moss, canopy, surface),
                           SceneryLayer(.sunburst(.init(color: .same(gold), rays: 14, center: UnitPoint(x: 0.7, y: -0.6), spread: 0.3,
                                                        speed: 1.5, reach: 1.2, intensity: 0.9)),
                                        opacity: 0.25, region: .topBand(band), blend: .screen),
                           drift(gold, centerY: 0.15, opacity: 0.16, blend: .screen, speed: 0.04),
                           fade(surface)],
                   pill: [pillSky(canopy, moss)],
                   extremes: [.same(surface), .same(rgb(70, 92, 56))],
                   rippleColors: [.same(gold)])
    }().inFamily(.spotlight)
}
