// Sunrise: a light Scenes theme where a low sun turns slow rays up a peach-to-sky-blue morning, thin fog drifts past in front and warm motes float up; the list below stays plain.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// The moment the sun comes up. Light.
    static let sunrise: Theme = {
        let surface = rgb(252, 250, 248)
        let skyBlue = rgb(196, 220, 242)
        let peach = rgb(250, 218, 196)
        let gold = rgb(255, 214, 140)
        let band = Theme.sceneBand
        return sky(id: "sunrise", name: "Sunrise",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(40, 36, 44), secondary: rgb(92, 84, 96),
                                     accent: rgb(44, 96, 156), amber: rgb(150, 92, 0), red: rgb(186, 44, 62), green: rgb(22, 120, 78),
                                     mist: rgb(70, 100, 140),
                                     dots: [rgb(70, 108, 170), rgb(104, 112, 170), rgb(64, 130, 164), rgb(116, 126, 148)]),
                   panel: [
                    // Sky blue overhead warming to peach at the horizon.
                    sky(skyBlue, peach, surface, band: band),
                    // The low sun, off to the right so the date stays on clear sky: its rays turn very slowly.
                    SceneryLayer(.sunburst(.init(color: .same(gold), rays: 16, center: UnitPoint(x: 0.74, y: 0.98), spread: 0.45,
                                                 speed: 2.5, reach: 1.0, intensity: 1.5)),
                                 opacity: 0.75, region: .topBand(band), blend: .normal),
                    // Thin fog drifting across in front of the rays, at its own pace.
                    SceneryLayer(.fog(.init(colors: [.same(.white)], bands: 3, puffs: 5, seed: 7, speed: 9, centerY: 0.6, spread: 0.55,
                                            thickness: 0.2, intensity: 0.9)),
                                 opacity: 0.7, region: .topBand(band)),
                    // Warm motes rising through the light, soft and sparse.
                    SceneryLayer(.particles(.init(style: .dust, count: 26, seed: 9, colors: [.same(rgb(255, 236, 200)), .same(.white)],
                                                  speed: 7, direction: -90, drift: 6, minSize: 1.6, maxSize: 3.2, speedSpread: 0.6, intensity: 1.2)),
                                 region: .topBand(band)),
                    fade(surface, band: band)],
                   pill: [pillSky(skyBlue, peach)],
                   extremes: [.same(surface), .same(rgb(196, 214, 232))],
                   rippleColors: [.same(rgb(44, 96, 156))])
    }().inFamily(.scenes)
}
