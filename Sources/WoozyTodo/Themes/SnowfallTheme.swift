// Snowfall: a dark winter-evening scene in the Scenes family, deep twilight blue with a pale haloed moon and snow falling at two depths above the list.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// A quiet winter evening: big slow flakes in front, small quick ones behind, a pale moon. Dark.
    static let snowfall: Theme = {
        let band = Theme.sceneBand
        let surface = rgb(10, 15, 29)
        let top = rgb(30, 50, 98)
        let middle = rgb(18, 30, 62)
        let flake = rgb(232, 241, 255)
        let moon = rgb(238, 242, 255)
        return sky(id: "snowfall", name: "Snowfall",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(238, 243, 252), secondary: rgb(228, 236, 250),
                                     accent: rgb(168, 204, 250), amber: rgb(255, 204, 120), red: rgb(255, 150, 160), green: rgb(126, 226, 164),
                                     mist: rgb(184, 206, 240),
                                     dots: [rgb(120, 160, 250), rgb(150, 150, 245), rgb(100, 190, 235), rgb(160, 175, 205)]),
                   panel: [sky(top, middle, surface, band: band),
                           // The moon, high on the right, with a soft halo; a few faint stars around it.
                           SceneryLayer(.starfield(.init(count: 10, seed: 8, colors: [.same(rgb(214, 226, 255))], minSize: 0.5, maxSize: 1.1,
                                                         twinkle: 0.4, twinkleSpeed: 0.12,
                                                         moon: .init(center: UnitPoint(x: 0.7, y: 0.5), radius: 13, color: .same(moon), phase: 1, glow: 0.7),
                                                         brightness: 0.45)),
                                        region: .topBand(band), clearOfWords: true),
                           // Behind: small quick flakes.
                           SceneryLayer(.particles(.init(style: .snow, count: 70, seed: 3, colors: [.same(flake)], speed: 30, direction: 96,
                                                         drift: 5, minSize: 1, maxSize: 2, speedSpread: 0.4, intensity: 1.1)),
                                        region: .topBand(band), blend: .screen),
                           // In front: big slow soft flakes.
                           SceneryLayer(.particles(.init(style: .snow, count: 16, seed: 12, colors: [.same(flake)], speed: 12, direction: 94,
                                                         drift: 11, minSize: 2.6, maxSize: 4.6, speedSpread: 0.3, intensity: 0.8)),
                                        opacity: 0.9, region: .topBand(band), blend: .screen),
                           fade(surface, band: band)],
                   pill: [pillSky(rgb(24, 40, 84), rgb(38, 62, 120))],
                   extremes: [.same(surface), .same(rgb(80, 100, 148))],
                   rippleColors: [.same(rgb(168, 204, 250))])
    }().inFamily(.scenes)
}
