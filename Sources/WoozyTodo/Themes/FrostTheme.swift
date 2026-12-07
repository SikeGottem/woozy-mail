// Frost: a cold clear winter morning, icy blue fading to near white with faint points of light twinkling in the band behind the heading.
import SwiftUI

private func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }

extension Theme {
    /// A bright icy blue band that glitters slowly. Light.
    static let frost: Theme = {
        let surface = rgb(248, 251, 254)
        let ice = rgb(164, 210, 243)
        let pale = rgb(214, 234, 250)
        return sky(id: "frost", name: "Frost",
                   colors: SkyColors(isDark: false, surface: surface, primary: rgb(20, 38, 60), secondary: rgb(50, 72, 96),
                                     accent: rgb(20, 104, 176), amber: rgb(146, 92, 0), red: rgb(182, 48, 60), green: rgb(22, 118, 84),
                                     mist: rgb(54, 110, 164),
                                     dots: [rgb(40, 110, 190), rgb(90, 110, 190), rgb(40, 140, 180), rgb(110, 130, 160)]),
                   panel: [sky(ice, pale, surface),
                           SceneryLayer(.starfield(.init(count: 56, seed: 7, colors: [.same(.white), .same(rgb(240, 250, 255))],
                                                         minSize: 1.6, maxSize: 3.6, twinkle: 0.7, twinkleSpeed: 0.3,
                                                         brightness: 1, twinkleDepth: 0.9, twinkleFlare: 0.5)),
                                        region: .topBand(band)),
                           fade(surface)],
                   pill: [pillSky(ice, rgb(232, 243, 252))],
                   extremes: [.same(surface), .same(ice)],
                   rippleColors: [.same(rgb(20, 104, 176))])
    }().inFamily(.shelves)
}
