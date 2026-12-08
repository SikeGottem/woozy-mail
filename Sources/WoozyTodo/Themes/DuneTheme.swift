// Dune: a quiet light theme, a cool off-white surface with a soft sand band behind the heading that a slow sheen of midday sun slides across; deep umber-blue accent.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// Sand at midday: sunlight sliding slowly across a pale dune. Light.
    static let dune: Theme = {
        let surface = rgb(247, 247, 248)
        let sand = rgb(223, 215, 200)
        let pale = rgb(236, 232, 223)
        let sun = rgb(255, 252, 240)
        return sky(id: "dune", name: "Dune",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(32, 36, 46), secondary: rgb(80, 84, 98),
                                     accent: rgb(48, 64, 98), amber: rgb(150, 92, 0), red: rgb(184, 46, 60), green: rgb(22, 120, 80),
                                     mist: rgb(70, 84, 112),
                                     dots: [rgb(72, 100, 150), rgb(100, 112, 150), rgb(64, 124, 148), rgb(120, 128, 146)]),
                   panel: [sky(sand, pale, surface),
                           SceneryLayer(.sheen(.init(color: .same(sun), period: 10, sweep: 2, width: 0.5, angle: 22, intensity: 1.6)),
                                        region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(sand, pale)],
                   extremes: [.same(surface), .same(sand)],
                   rippleColors: [.same(rgb(48, 64, 98))])
    }().inFamily(.shelves)
}
