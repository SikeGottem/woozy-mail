// Nebula: a quiet dark theme, a slow cloud of violet and blue gas drifting across the top with a dusting of faint stars, fading out before the tasks begin.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// A violet-blue gas cloud in deep space. Dark.
    static let nebula: Theme = {
        let surface = rgb(11, 12, 26)
        let indigo = rgb(40, 34, 104)
        let deep = rgb(22, 24, 62)
        let violet = rgb(132, 96, 236)
        let blue = rgb(70, 120, 235)
        return sky(id: "nebula", name: "Nebula",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(238, 240, 250), secondary: rgb(210, 214, 238),
                                     accent: rgb(176, 168, 255), amber: rgb(255, 204, 120), red: rgb(255, 150, 160), green: rgb(126, 226, 164),
                                     mist: rgb(190, 196, 245),
                                     dots: [rgb(120, 160, 250), rgb(160, 140, 250), rgb(100, 190, 240), rgb(160, 170, 205)]),
                   panel: [sky(indigo, deep, surface),
                           SceneryLayer(.blobs(.init(count: 4, seed: 11, colors: [.same(violet), .same(blue)], minRadius: 0.2, maxRadius: 0.36,
                                                     speed: 0.03, drift: 0.12)),
                                        opacity: 0.46, region: .topBand(band), blend: .screen),
                           SceneryLayer(.starfield(.init(count: 26, seed: 5, colors: [.same(rgb(220, 225, 255))], minSize: 0.5, maxSize: 1.2,
                                                         twinkle: 0.3, twinkleSpeed: 0.15, brightness: 0.5)),
                                        region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(rgb(34, 30, 92), rgb(52, 70, 160))],
                   extremes: [.same(surface), .same(rgb(84, 74, 170))],
                   rippleColors: [.same(rgb(176, 168, 255))])
    }().inFamily(.spotlight)
}
