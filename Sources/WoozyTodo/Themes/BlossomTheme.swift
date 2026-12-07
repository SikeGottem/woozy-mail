// Blossom: a light theme, a pale pink-white spring sky with a few soft petals of light drifting slowly across the top band.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// Cherry blossom in early spring: blush sky, out-of-focus petals of light. Light.
    static let blossom: Theme = {
        let surface = rgb(254, 251, 251)
        let blush = rgb(250, 226, 234)
        let milk = rgb(253, 238, 242)
        let petal = rgb(246, 196, 214)
        return sky(id: "blossom", name: "Blossom",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(48, 36, 46), secondary: rgb(92, 72, 86),
                                     accent: rgb(120, 76, 140), amber: rgb(150, 92, 0), red: rgb(186, 44, 62), green: rgb(22, 120, 78),
                                     mist: rgb(120, 96, 130),
                                     dots: [rgb(104, 104, 180), rgb(130, 100, 176), rgb(80, 128, 170), rgb(122, 124, 150)]),
                   panel: [sky(blush, milk, surface),
                           SceneryLayer(.blobs(.init(count: 6, seed: 11, colors: [.same(petal), .same(.white), .same(rgb(250, 210, 224))],
                                                     minRadius: 0.06, maxRadius: 0.12, speed: 0.02, bokeh: false, drift: 0.16)),
                                        opacity: 0.95, region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(blush, milk)],
                   extremes: [.same(surface), .same(rgb(244, 208, 220))],
                   rippleColors: [.same(rgb(120, 76, 140))])
    }().inFamily(.shelves)
}
