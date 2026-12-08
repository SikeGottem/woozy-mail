// Midnight: a clear night sky in the band behind the heading, deep indigo fading to navy with a sparse twinkling starfield and a rare faint shooting star.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// A clear night: stars only in the band, one faint meteor now and then. Dark.
    static let midnight: Theme = {
        let surface = rgb(8, 10, 22)
        let indigo = rgb(52, 48, 124)
        let navy = rgb(16, 20, 52)
        let starWhite = rgb(236, 240, 255)
        let starBlue = rgb(176, 196, 255)
        return sky(id: "midnight", name: "Midnight",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(236, 240, 250), secondary: rgb(210, 218, 236),
                                     accent: rgb(166, 188, 255), amber: rgb(255, 206, 120), red: rgb(255, 152, 160), green: rgb(120, 232, 170),
                                     mist: rgb(180, 196, 240),
                                     dots: [rgb(130, 160, 252), rgb(160, 150, 250), rgb(110, 190, 236), rgb(160, 176, 204)]),
                   panel: [sky(indigo, navy, surface),
                           SceneryLayer(.starfield(.init(count: 58, seed: 23, colors: [.same(starWhite), .same(starBlue)],
                                                         minSize: 0.9, maxSize: 2.3, twinkle: 0.7, twinkleSpeed: 0.18, brightness: 1,
                                                         twinkleDepth: 0.8)),
                                        region: .topBand(band)),
                           SceneryLayer(.shootingStars(.init(every: 24, seed: 9, color: .same(starWhite), length: 70, speed: 220, angle: 150, spread: 8,
                                                             width: 1.1, intensity: 0.5)),
                                        region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(navy, indigo)],
                   extremes: [.same(surface), .same(rgb(52, 52, 120))],
                   rippleColors: [.same(rgb(166, 188, 255))])
    }().inFamily(.spotlight)
}
