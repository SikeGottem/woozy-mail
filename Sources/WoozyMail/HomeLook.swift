// Home's colours with no views: one flat, deep colour per theme (or the picked accent taken deep) that white words clear 4.5:1 on, the darkening and flat veil laid over the owner's own picture, the see-through cards, and the picture store that copies his Home picture into the app's folder and samples its light and dark.
import AppKit
import CoreGraphics
import ImageIO
import SwiftUI

/// Every colour Home lays down, as plain RGBA so tests can hold each word to its floor.
struct HomeLook: Equatable {
    typealias RGBA = Contrast.RGBA

    /// The panel's colour at its lightest, the top leading corner. Over a picture it is the veil's colour too.
    var ground: RGBA
    /// The same colour taken deeper, at the bottom trailing corner: the panel fades from `ground` to this. One hue, no second colour.
    var deep: RGBA
    /// How far the picture is darkened (multiplied) before the veil, and how strong the veil is. Both unused with no picture.
    var darken: Double
    var veilOpacity: Double
    /// The lightest and darkest the panel gets: the flat colour itself, or the darkened, veiled picture.
    var brightest: RGBA
    var darkest: RGBA
    /// A card's fill, slightly see-through.
    var card: RGBA
    /// The words' colour on the panel: white on the deep panel; the theme's ink on a panel of its own ground.
    var words = RGBA(1, 1, 1)
    /// What a picture is veiled with: black under white words; the ground's colour under ink words.
    var veil = RGBA(0, 0, 0)

    /// Words on the panel: full white for the date, titles and figures; quiet white for labels and meta.
    static let loud = 1.0
    static let quiet = 0.8
    /// The hairlines between columns and between list items.
    static let hairline = 0.2
    /// The words floor, with a little room so rounding never tips one under.
    static let floor = 4.6
    /// A picture is multiplied by this grey first, so the veil over it can stay light and more of the picture shows.
    static let pictureDarken = 0.6
    /// The veil laid over a picture: black, never the theme's colour, so the picture is not tinted.
    static let pictureVeil = RGBA(0, 0, 0)

    private struct CacheKey: Equatable {
        var ink: MailInk
        var picked: RGBA?
        var bright: RGBA?
        var dark: RGBA?
    }

    private nonisolated(unsafe) static var lookCache: [(key: CacheKey, look: HomeLook)] = []
    private static let lookCacheLock = NSLock()

    /// The look for one ink. `picked` is the accent he picked, if any; `picture` his Home picture's lightest and darkest samples.
    /// Memoized so repeated SwiftUI renders never rerun the WCAG contrast solver loops.
    static func make(ink: MailInk, picked: RGBA? = nil, picture: (bright: RGBA, dark: RGBA)? = nil) -> HomeLook {
        let key = CacheKey(ink: ink, picked: picked, bright: picture?.bright, dark: picture?.dark)
        lookCacheLock.lock()
        if let hit = lookCache.first(where: { $0.key == key }) {
            lookCacheLock.unlock()
            return hit.look
        }
        lookCacheLock.unlock()

        let computed: HomeLook
        if ink.style.homePanel == .ground {
            computed = onGround(ink: ink, picture: picture)
        } else {
            // The colour goes deeper still, hue kept, until every word Home draws (on the cards too) clears 4.5:1.
            var ground = Self.ground(ink: ink, picked: picked)
            var look = build(ink: ink, ground: ground, picture: picture)
            let (h, s, l) = hsl(ground)
            var lightness = l
            while pairs(ink: ink, look: look).contains(where: { $0.ratio < 4.5 }), lightness > 0 {
                lightness = max(0, lightness - 0.01)
                ground = fromHSL(h, s, lightness)
                look = build(ink: ink, ground: ground, picture: picture)
            }
            computed = look
        }

        lookCacheLock.lock()
        if lookCache.count >= 24 { lookCache.removeFirst() }
        lookCache.append((key, computed))
        lookCacheLock.unlock()
        return computed
    }

    private static func build(ink: MailInk, ground: RGBA, picture: (bright: RGBA, dark: RGBA)?) -> HomeLook {
        var bright = ground, low = ground, opacity = 0.0
        if let picture {
            let lit = scale(picture.bright, pictureDarken), dim = scale(picture.dark, pictureDarken)
            // Over a picture the veil is plain black, so the picture keeps its own colours and is only made darker.
            opacity = veilOpacity(veil: Self.pictureVeil, over: lit)
            bright = Self.pictureVeil.with(alpha: opacity).over(lit)
            low = Self.pictureVeil.with(alpha: opacity).over(dim)
        }
        // Light: the theme's raised fill, nearly solid. Dark: plain white at a tenth, so a card still reads as a card on a dark
        // panel, with the theme's own light words on it.
        let card = ink.isDark ? RGBA(1, 1, 1, 0.1) : RGBA(ink.raised).with(alpha: 0.88)
        let deep = ink.style.homeSpot ? ground : Self.deeper(ground)
        // With no picture the panel runs from the ground to its deeper end, so that is the darkest a word or card sits on.
        if picture == nil { low = deep }
        return HomeLook(ground: ground, deep: deep, darken: picture == nil ? 1 : pictureDarken, veilOpacity: opacity,
                        brightest: bright, darkest: low, card: card)
    }

    /// A panel of the theme's own ground with its ink, ruled like the rest: no tinted colour, no card fills. A picture lies
    /// under a veil of the ground's colour (darkened first on a dark ground), as strong as the words need.
    static func onGround(ink: MailInk, picture: (bright: RGBA, dark: RGBA)?) -> HomeLook {
        let ground = RGBA(ink.paper).over(RGBA(ink.isDark ? 0 : 1, ink.isDark ? 0 : 1, ink.isDark ? 0 : 1))
        let words = RGBA(ink.primary)
        // A style of blocks keeps its solid in-flow card fill, so the outlined cards stand on their hard shadows.
        let card = ink.style.outline == nil ? RGBA(0, 0, 0, 0) : RGBA(ink.card)
        var look = HomeLook(ground: ground, deep: ground, darken: 1, veilOpacity: 0, brightest: ground, darkest: ground,
                            card: card, words: words, veil: ground)
        guard let picture else { return look }
        look.darken = ink.isDark ? pictureDarken : 1
        let lit = scale(picture.bright, look.darken), dim = scale(picture.dark, look.darken)
        let quietWords = words.with(alpha: words.a * quiet)
        var opacity = 0.0
        while opacity < 1 {
            let a = ground.with(alpha: opacity).over(lit), b = ground.with(alpha: opacity).over(dim)
            if Contrast.ratio(quietWords, on: a) >= floor && Contrast.ratio(quietWords, on: b) >= floor { break }
            opacity += 0.01
        }
        look.veilOpacity = min(1, opacity)
        look.brightest = ground.with(alpha: look.veilOpacity).over(lit)
        look.darkest = ground.with(alpha: look.veilOpacity).over(dim)
        return look
    }

    /// The panel's flat colour: the theme's own deep tone, or a picked accent with its lightness taken down, hue and saturation
    /// kept, until quiet white words clear the floor on it. No gradient, no second colour.
    static func ground(ink: MailInk, picked: RGBA?) -> RGBA {
        let light = !ink.isDark
        if let picked { return deepened(picked) }
        if ink.style.homeSpot { return deepened(RGBA(ink.accent)) }
        let tone: RGBA
        switch ink.themeID {
        case Theme.bento.id:
            // Bento's slate-violet ink.
            tone = light ? hex(0x3A3150) : hex(0x2A2338)
        case Theme.graphite.id:
            // Its charcoal panel, a step lighter than the window.
            tone = hex(0x2C2C31)
        case Theme.amberGlass.id:
            // A warm umber.
            tone = light ? hex(0x5A3A24) : hex(0x3E2818)
        case Theme.matcha.id:
            // Deep forest matcha.
            tone = light ? hex(0x234430) : hex(0x183022)
        case Theme.nordic.id:
            // Deep arctic fjord slate.
            tone = light ? hex(0x213954) : hex(0x16273B)
        case Theme.sakura.id:
            // Velvety plum-berry.
            tone = light ? hex(0x522139) : hex(0x381628)
        case Theme.dusk.id:
            // Rich twilight indigo.
            tone = light ? hex(0x342554) : hex(0x23193B)
        case Theme.parchment.id:
            // Deep inkwell teal.
            tone = light ? hex(0x163B42) : hex(0x102C33)
        case Theme.midnight.id:
            // Pitch obsidian-cobalt.
            tone = hex(0x142038)
        case Theme.synthwave.id:
            // Deep ultraviolet-magenta twilight.
            tone = hex(0x2D1242)
        default:
            // Classic: a deep ink navy from its accent's hue.
            let (h, s, _) = hsl(RGBA(ink.accent))
            tone = fromHSL(h, min(s, 0.55), light ? 0.22 : 0.16)
        }
        return deepened(tone)
    }

    /// The far end of the panel's fade: the same hue, a little richer, at about half the lightness. Darker than `ground`, so
    /// every word that reads on the ground reads here too.
    static func deeper(_ colour: RGBA) -> RGBA {
        let (h, s, l) = hsl(colour)
        return fromHSL(h, min(1, s * 1.08), l * 0.48)
    }

    /// The colour with its lightness stepped down until quiet white clears the floor on it; unchanged if it already does.
    static func deepened(_ colour: RGBA) -> RGBA {
        let (h, s, l) = hsl(colour)
        var lightness = l
        var out = RGBA(colour.r, colour.g, colour.b)
        while Contrast.ratio(RGBA(1, 1, 1, quiet), on: out) < floor, lightness > 0 {
            lightness = max(0, lightness - 0.01)
            out = fromHSL(h, s, lightness)
        }
        return out
    }

    /// The weakest veil of `veil` under which quiet white words clear the floor over `ground`.
    static func veilOpacity(veil: RGBA, over ground: RGBA) -> Double {
        var opacity = 0.0
        while opacity < 1 {
            if Contrast.ratio(RGBA(1, 1, 1, quiet), on: veil.with(alpha: opacity).over(ground)) >= floor { return opacity }
            opacity += 0.01
        }
        return 1
    }

    /// A card laid over the lightest and the darkest of the panel.
    var cardOnBright: RGBA { card.over(brightest) }
    var cardOnDark: RGBA { card.over(darkest) }

    static func scale(_ c: RGBA, _ k: Double) -> RGBA { RGBA(c.r * k, c.g * k, c.b * k, 1) }
    static func hex(_ value: UInt32) -> RGBA {
        RGBA(Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    static func hsl(_ c: RGBA) -> (Double, Double, Double) {
        let maxV = max(c.r, c.g, c.b), minV = min(c.r, c.g, c.b)
        let l = (maxV + minV) / 2
        guard maxV != minV else { return (0, 0, l) }
        let d = maxV - minV
        let s = l > 0.5 ? d / (2 - maxV - minV) : d / (maxV + minV)
        var h: Double
        if maxV == c.r { h = (c.g - c.b) / d + (c.g < c.b ? 6 : 0) } else if maxV == c.g { h = (c.b - c.r) / d + 2 } else { h = (c.r - c.g) / d + 4 }
        h /= 6
        return (h, s, l)
    }

    static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGBA {
        guard s > 0 else { return RGBA(l, l, l) }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s
        let p = 2 * l - q
        func channel(_ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        return RGBA(channel(h + 1.0 / 3), channel(h), channel(h - 1.0 / 3))
    }

    /// Every word Home draws and what it is drawn on, for the contrast test.
    static func pairs(ink: MailInk, look: HomeLook) -> [(name: String, ratio: Double)] {
        var out: [(String, Double)] = []
        for (where_, ground) in [("bright", look.brightest), ("dark", look.darkest)] {
            out.append(("words on the panel, \(where_)", Contrast.ratio(look.words.with(alpha: look.words.a * loud), on: ground)))
            out.append(("quiet words on the panel, \(where_)", Contrast.ratio(look.words.with(alpha: look.words.a * quiet), on: ground)))
            let card = look.card.over(ground)
            out.append(("title on a card, \(where_)", Contrast.ratio(RGBA(ink.primary), on: card)))
            out.append(("meta on a card, \(where_)", Contrast.ratio(RGBA(ink.secondary), on: card)))
            let pale = RGBA(ink.selection).over(card)
            out.append(("pale pill on a card, \(where_)", Contrast.ratio(RGBA(ink.primary), on: pale)))
            out.append(("filled pill on a card, \(where_)", Contrast.ratio(RGBA(ink.onAccent), on: RGBA(ink.accent).over(card))))
        }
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

    /// `half` takes one side of a picture that shows two looks side by side (an Aerial's still: light on the left, dark on
    /// the right).
    enum Half { case leading, trailing }

    /// Maximum pixel dimension for decoded Home pictures and wallpapers (~8 MB instead of 80-120 MB for 5K/6K files).
    static let maxDecodePixels = 1920

    init?(url: URL, half: Half? = nil) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let maxDim = half == nil ? Self.maxDecodePixels : Self.maxDecodePixels * 2
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDim,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if let half {
            let width = image.width / 2
            let side = CGRect(x: half == .leading ? 0 : image.width - width, y: 0, width: width, height: image.height)
            guard width > 0, let cut = image.cropping(to: side) else { return nil }
            image = cut
        }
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

extension HomeLook {
    /// Full-strength words on the panel (the date, titles, figures).
    var loudWords: Color { words.with(alpha: words.a * Self.loud).color }
    /// Quiet words (labels, meta).
    var quietWords: Color { words.with(alpha: words.a * Self.quiet).color }
    /// The hairlines between columns and list items.
    var hairlineColour: Color { words.with(alpha: words.a * Self.hairline).color }
}
