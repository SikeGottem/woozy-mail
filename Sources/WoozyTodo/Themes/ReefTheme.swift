// Reef: clear tropical water, dark. Warm teal sky with slow rays slanting down from the surface, drifting caustics and small bubbles rising. A Scenes theme.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let reef: Theme = {
        let surface = rgb(6, 26, 34)
        let top = rgb(12, 92, 104)
        let mid = rgb(9, 56, 68)
        let foam = rgb(190, 250, 238)
        let lagoon = rgb(70, 214, 200)
        let band = Theme.sceneBand
        return sky(id: "reef", name: "Reef",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(236, 247, 248), secondary: rgb(210, 232, 236),
                                     accent: rgb(120, 232, 224), amber: rgb(255, 206, 120), red: rgb(255, 152, 160), green: rgb(120, 234, 170),
                                     mist: rgb(170, 232, 238),
                                     dots: [rgb(120, 170, 250), rgb(150, 160, 250), rgb(100, 200, 240), rgb(150, 180, 200)]),
                   panel: [
                       sky(top, mid, surface, band: band),
                       // Light rays hanging from the surface, off to the right so the date stays quiet.
                       SceneryLayer(.sunburst(.init(color: .same(foam), rays: 10, center: UnitPoint(x: 0.75, y: -0.25), spread: 0.45,
                                                    speed: 3, reach: 1.1, intensity: 1.4)),
                                    opacity: 0.2, region: .topBand(band), blend: .screen),
                       // A warm teal swell moving behind.
                       SceneryLayer(.aurora(.init(colors: [.same(lagoon)], centerY: 0.35, amplitude: 0.2, thickness: 0.5, blur: 16, speed: 0.07)),
                                    opacity: 0.16, region: .topBand(band), blend: .screen),
                       // Caustic net, brighter and faster than Tide's.
                       SceneryLayer(.caustics(.init(style: .web, color: .same(foam), scale: 50, speed: 0.22, lineWidth: 1, intensity: 0.7)),
                                    opacity: 0.2, region: .topBand(band), blend: .screen),
                       // Small bubbles rising.
                       SceneryLayer(.particles(.init(style: .bubbles, count: 30, seed: 7, colors: [.same(foam)], speed: 20, direction: -90,
                                                     drift: 7, minSize: 3, maxSize: 8, speedSpread: 0.6, intensity: 1.4)),
                                    region: .topBand(band - 20), clearOfWords: true),
                       fade(surface, band: band),
                   ],
                   pill: [pillSky(mid, top),
                          SceneryLayer(.caustics(.init(style: .web, color: .same(foam), scale: 30, speed: 0.2, lineWidth: 0.8, intensity: 0.6)),
                                       opacity: 0.18, blend: .screen)],
                   extremes: [.same(surface), .same(rgb(24, 112, 122))],
                   rippleColors: [.same(lagoon)]).inFamily(.scenes)
    }()
}
