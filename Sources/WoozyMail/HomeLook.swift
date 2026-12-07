// Home's backdrop maths with no views: the soft colour fields drawn from the theme, the theme-tinted veil and how strong it must be so white words clear 4.5:1 over the brightest point (of the fields or of his own picture), the frosted cards, and the picture store that copies his Home picture into the app's folder and samples its light and dark.
import AppKit
import CoreGraphics
import ImageIO
import SwiftUI

/// Every colour Home lays down, as plain RGBA so tests can hold each word to its floor.
struct HomeLook: Equatable {
    typealias RGBA = Contrast.RGBA

    /// The backdrop's base, under the colour fields.
    var base: RGBA
    /// Large soft fields of colour, from the theme's accent and dots.
    var fields: [RGBA]
    /// The veil laid over the backdrop (or his picture): the theme's accent, muted and darkened.
    var veil: RGBA
    var veilOpacity: Double
    /// The lightest and darkest the backdrop gets under the veil.
    var brightest: RGBA
    var darkest: RGBA
    /// A frosted card's fill, see-through.
    var card: RGBA

    /// Words straight on the veil: full white for the date, titles and figures; quiet white for labels and meta.
    static let loud = 1.0
    static let quiet = 0.8
    /// The hairlines between columns and between list items.
    static let hairline = 0.2
    /// The see-through pill the count sits in, and the white pill under the next event's title.
    static let countPill = 0.16
    static let whitePill = 0.92
    /// The words floor, with a little room so rounding never tips one under.
    static let floor = 4.6

    /// The look for one ink. `picture` is his Home picture's lightest and darkest samples, when one is set.
    static func make(ink: MailInk, picture: (bright: RGBA, dark: RGBA)? = nil) -> HomeLook {
        let accent = RGBA(ink.accent)
        let dark = ink.isDark
        let white = RGBA(1, 1, 1), black = RGBA(0, 0, 0)
        let dots = ink.dots.map { RGBA($0) }
        // Fields: the accent and three of the theme's own dots, washed pale in light and kept deep in dark.
        let picks = [accent, dots[1 % dots.count], dots[2 % dots.count], dots[6 % dots.count]]
        let fields = picks.map { dark ? mix($0, black, 0.2) : mix($0, white, 0.18) }
        let base = dark ? mix(accent, black, 0.6) : mix(accent, white, 0.5)
        // The veil: the accent muted towards a cool grey, then darkened, like a violet dusk over a photograph.
        let muted = mix(accent, RGBA(0.36, 0.33, 0.42), 0.5)
        let veil = mix(muted, black, dark ? 0.62 : 0.42)
        let bright = picture?.bright ?? ([base] + fields).max { $0.luminance < $1.luminance }!
        let low = picture?.dark ?? ([base] + fields).min { $0.luminance < $1.luminance }!
        let opacity = veilOpacity(veil: veil, over: bright, minimum: dark ? 0.55 : 0.45)
        let laidBright = veil.with(alpha: opacity).over(bright)
        let laidDark = veil.with(alpha: opacity).over(low)
        let card = RGBA(ink.raised).with(alpha: dark ? 0.84 : 0.8)
        return HomeLook(base: base, fields: fields, veil: veil, veilOpacity: opacity, brightest: laidBright, darkest: laidDark, card: card)
    }

    /// The weakest veil, from `minimum`, under which quiet white words, and white words in the see-through count pill, clear
    /// the floor over `ground`.
    static func veilOpacity(veil: RGBA, over ground: RGBA, minimum: Double) -> Double {
        var opacity = minimum
        while opacity < 0.98 {
            let laid = veil.with(alpha: opacity).over(ground)
            if Contrast.ratio(RGBA(1, 1, 1, quiet), on: laid) >= floor,
               Contrast.ratio(RGBA(1, 1, 1), on: RGBA(1, 1, 1, countPill).over(laid)) >= floor { return opacity }
            opacity += 0.01
        }
        return 0.98
    }

    /// A card laid over the lightest and the darkest of the veiled backdrop.
    var cardOnBright: RGBA { card.over(brightest) }
    var cardOnDark: RGBA { card.over(darkest) }

    static func mix(_ a: RGBA, _ b: RGBA, _ t: Double) -> RGBA {
        RGBA(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
    }

    /// Every word Home draws and what it is drawn on, for the contrast test.
    static func pairs(ink: MailInk, look: HomeLook) -> [(name: String, ratio: Double)] {
        var out: [(String, Double)] = []
        for (where_, ground) in [("bright", look.brightest), ("dark", look.darkest)] {
            out.append(("white on veil over \(where_)", Contrast.ratio(RGBA(1, 1, 1, loud), on: ground)))
            out.append(("quiet white on veil over \(where_)", Contrast.ratio(RGBA(1, 1, 1, quiet), on: ground)))
            let card = look.card.over(ground)
            out.append(("title on a card over \(where_)", Contrast.ratio(RGBA(ink.primary), on: card)))
            out.append(("meta on a card over \(where_)", Contrast.ratio(RGBA(ink.secondary), on: card)))
            let pale = RGBA(ink.selection).over(card)
            out.append(("pale pill on a card over \(where_)", Contrast.ratio(RGBA(ink.primary), on: pale)))
            out.append(("count pill over \(where_)", Contrast.ratio(RGBA(1, 1, 1), on: RGBA(1, 1, 1, countPill).over(ground))))
            out.append(("white pill over \(where_)", Contrast.ratio(look.veil, on: RGBA(1, 1, 1, whitePill).over(ground))))
        }
        out.append(("filled pill", Contrast.ratio(RGBA(ink.onAccent), on: RGBA(ink.accent).over(look.cardOnBright))))
        return out
    }
}

extension Contrast.RGBA {
    func with(alpha: Double) -> Contrast.RGBA { Contrast.RGBA(r, g, b, alpha) }
}

// MARK: - His own picture

/// A Home picture as loaded: the image and its lightest and darkest samples, for the veil.
struct HomePicture: @unchecked Sendable {
    var url: URL
    var image: CGImage
    var bright: Contrast.RGBA
    var dark: Contrast.RGBA

    init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let (bright, dark) = Self.extremes(image)
        self.url = url; self.image = image; self.bright = bright; self.dark = dark
    }

    /// The picture shrunk to a 24 by 24 grid; the samples at the 97th and 3rd luminance percentile. Text sits over the bright
    /// patches too, so the veil is set from near the brightest, not the average; a lone speck doesn't decide it.
    static func extremes(_ image: CGImage) -> (bright: Contrast.RGBA, dark: Contrast.RGBA) {
        let side = 24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return (Contrast.RGBA(1, 1, 1), Contrast.RGBA(0, 0, 0)) }
        var samples: [Contrast.RGBA] = []
        for i in stride(from: 0, to: bytes.count, by: 4) {
            samples.append(Contrast.RGBA(Double(bytes[i]) / 255, Double(bytes[i + 1]) / 255, Double(bytes[i + 2]) / 255))
        }
        samples.sort { $0.luminance < $1.luminance }
        let high = samples[min(samples.count - 1, Int(Double(samples.count) * 0.97))]
        let low = samples[Int(Double(samples.count) * 0.03)]
        return (high, low)
    }
}

/// Keeps one Home picture in the app's own folder: a copy of the file he picked, so moving or deleting his original changes
/// nothing. Writes only on his pick or his Remove picture.
struct HomePictureStore: Sendable {
    enum Failure: Error, Equatable {
        case notAnImage
    }

    let folder: URL
    static let baseName = "home-picture"

    /// The kept picture, if there is one.
    var current: URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == Self.baseName }
    }

    /// Copies an image in, in place of any kept one. Anything that isn't an image is refused and the kept one stays.
    @discardableResult
    func set(from source: URL) throws -> URL {
        guard let image = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(image) > 0,
              CGImageSourceCreateImageAtIndex(image, 0, nil) != nil else { throw Failure.notAnImage }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let ext = source.pathExtension.isEmpty ? "img" : source.pathExtension.lowercased()
        let target = folder.appendingPathComponent("\(Self.baseName).\(ext)")
        let incoming = folder.appendingPathComponent(".\(Self.baseName)-incoming.\(ext)")
        try? FileManager.default.removeItem(at: incoming)
        try FileManager.default.copyItem(at: source, to: incoming)
        try remove()
        try FileManager.default.moveItem(at: incoming, to: target)
        return target
    }

    /// Takes the kept copy away. His original was never touched.
    func remove() throws {
        while let kept = current { try FileManager.default.removeItem(at: kept) }
    }
}
