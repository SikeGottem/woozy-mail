// Sakura: a light spring-blossom theme in the Scenes family, a blue-to-blush sky with cherry petals blowing diagonally across the band above the list in two layers, soft cloud and a slow sheen of sun.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let sakura: Theme = {
        let surface = rgb(252, 249, 250)
        let skyBlue = rgb(176, 208, 240)
        let blush = rgb(250, 222, 230)
        let band = Theme.sceneBand
        let petalFar = rgb(238, 152, 180)
        let petalNear = rgb(232, 132, 164)
        let petalDeep = rgb(222, 116, 152)
        let base = Theme.sky(id: "sakura", name: "Sakura",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(40, 28, 38), secondary: rgb(56, 42, 52),
                                     accent: rgb(150, 60, 110), amber: rgb(150, 92, 0), red: rgb(186, 44, 62), green: rgb(22, 120, 78),
                                     mist: rgb(110, 90, 130),
                                     dots: [rgb(90, 110, 190), rgb(110, 100, 180), rgb(70, 130, 170), rgb(120, 120, 150)]),
                   panel: [
                       Theme.sky(skyBlue, blush, surface, band: band),
                       SceneryLayer(.fog(.init(colors: [.same(.white)], bands: 2, puffs: 5, speed: 9, centerY: 0.35, spread: 0.5, thickness: 0.22, intensity: 1.4)),
                                    opacity: 0.7, region: .topBand(band)),
                       SceneryLayer(.sheen(.init(color: .same(rgb(255, 244, 220)), period: 9, sweep: 2, width: 0.35, angle: 25, intensity: 1.4)),
                                    opacity: 0.8, region: .topBand(band), blend: .screen),
                       // Far petals: small, slow, soft.
                       SceneryLayer(.particles(.init(style: .petals, count: 44, seed: 7, colors: [.same(petalFar), .same(rgb(244, 168, 192))],
                                                     speed: 16, direction: 25, drift: 8, minSize: 4, maxSize: 7, speedSpread: 0.4, intensity: 1.3)),
                                    opacity: 0.95, region: .topBand(band), parallax: 4),
                       // Near petals: fewer, larger, faster, deeper pink.
                       SceneryLayer(.particles(.init(style: .petals, count: 20, seed: 31, colors: [.same(petalNear), .same(petalDeep)],
                                                     speed: 34, direction: 30, drift: 12, minSize: 6, maxSize: 9, speedSpread: 0.5, intensity: 1.4)),
                                    opacity: 1, region: .topBand(band), parallax: 9),
                       Theme.fade(surface, band: band),
                   ],
                   pill: [Theme.pillSky(skyBlue, blush)],
                   extremes: [.same(surface), .same(rgb(222, 128, 158))],
                   rippleColors: [.same(rgb(150, 60, 110))])
        return base
    }().inFamily(.scenes)
}
