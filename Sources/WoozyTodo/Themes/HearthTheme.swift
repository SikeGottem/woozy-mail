// Hearth: the glow of a low fire in a dark room, a warm charcoal-brown surface with a soft ember light breathing slowly across the top. Dark.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    static let hearth: Theme = {
        let surface = rgb(24, 19, 17)
        let ember = rgb(112, 56, 32)
        let coal = rgb(50, 29, 22)
        return sky(id: "hearth", name: "Hearth",
                   colors: SkyColors(isDark: true, surface: surface, primary: rgb(246, 238, 230), secondary: rgb(226, 214, 204),
                                     accent: rgb(244, 214, 196), amber: rgb(255, 204, 120), red: rgb(255, 150, 160), green: rgb(126, 226, 164),
                                     mist: rgb(236, 210, 190),
                                     dots: [rgb(150, 170, 250), rgb(190, 160, 250), rgb(120, 190, 230), rgb(170, 175, 195)]),
                   panel: [sky(ember, coal, surface), drift(rgb(220, 110, 60), centerY: 0.25, opacity: 0.28, blend: .screen, speed: 0.035), fade(surface)],
                   pill: [pillSky(coal, ember)],
                   extremes: [.same(surface), .same(rgb(112, 60, 38))],
                   rippleColors: [.same(rgb(244, 214, 196))])
    }().inFamily(.shelves)
}
