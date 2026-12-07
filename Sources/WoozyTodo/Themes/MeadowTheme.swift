// Meadow: morning light over a soft green field, pale sage rising into a hazy warm-white sky with a slow drift of light. Light.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let meadow: Theme = {
        let surface = rgb(249, 250, 245)
        let sage = rgb(196, 216, 190)
        let haze = rgb(246, 242, 222)
        return sky(id: "meadow", name: "Meadow",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(34, 44, 36), secondary: rgb(68, 82, 72),
                                     accent: rgb(30, 98, 106), amber: rgb(150, 92, 0), red: rgb(186, 44, 58), green: rgb(22, 120, 78),
                                     mist: rgb(70, 104, 96),
                                     dots: [rgb(80, 108, 160), rgb(110, 110, 160), rgb(70, 130, 160), rgb(116, 124, 140)]),
                   panel: [sky(sage, haze, surface), drift(rgb(255, 236, 170), centerY: 0.65, opacity: 0.8, blend: .multiply, speed: 0.04), fade(surface)],
                   pill: [pillSky(sage, haze)],
                   extremes: [.same(surface), .same(rgb(196, 214, 190))],
                   rippleColors: [.same(rgb(30, 98, 106))])
    }().inFamily(.shelves)
}
