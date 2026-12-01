// Draws the Woozy Mail app icon (Woozy Todo's soft white tile with one unread inbox row: the blue dot, a sender line, a preview line) into an .iconset, and optionally a 1024 px master. Usage: swift make-icon.swift <out.iconset> [master.png]. Regenerate Assets/ with: swift Scripts/make-icon.swift /tmp/AppIcon.iconset Assets/AppIcon-1024.png && iconutil -c icns /tmp/AppIcon.iconset -o Assets/AppIcon.icns
import AppKit

guard (2...3).contains(CommandLine.arguments.count) else {
    print("usage: make-icon.swift <out.iconset> [master.png]")
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Drawn on Apple's 1024 grid: an 824 pt tile with 100 pt of air, the same tile, wash and shadow as Woozy Todo's so the two sit together.
/// macOS 26 re-masks it to its own continuous-corner shape, which the tile fully covers.
func draw(_ context: CGContext, size: CGFloat) {
    let unit = size / 1024
    context.scaleBy(x: unit, y: unit)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let outline = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.28))
    context.addPath(outline)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(outline)
    context.clip()
    let wash = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(wash, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    context.restoreGState()

    // One unread row as the inbox draws it: the Classic light accent dot level with the sender line, the preview a line below in secondary ink.
    // Lines are 68 pt thick to sit with Todo's 62 pt check; the group is lowered 34 pt so it centres optically under the dot's weight.
    let accent = CGColor(srgbRed: 0, green: 88 / 255, blue: 208 / 255, alpha: 1)
    let dot: CGFloat = 214, gap: CGFloat = 62, line: CGFloat = 68
    let sender: CGFloat = 330, preview: CGFloat = 244
    let left = 512 - (dot + gap + sender) / 2
    let senderY: CGFloat = 512 + 68 - 34, previewY: CGFloat = 512 - 68 - 34
    context.setFillColor(accent)
    context.fillEllipse(in: CGRect(x: left, y: senderY - dot / 2, width: dot, height: dot))
    func bar(y: CGFloat, width: CGFloat, color: CGColor) {
        let rect = CGRect(x: left + dot + gap, y: y - line / 2, width: width, height: line)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: line / 2, cornerHeight: line / 2, transform: nil))
        context.setFillColor(color)
        context.fillPath()
    }
    bar(y: senderY, width: sender, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.88))
    bar(y: previewY, width: preview, color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.40))
}

func png(pixels: Int) -> Data {
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    draw(context, size: CGFloat(pixels))
    guard let image = context.makeImage(), let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
    return data
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try png(pixels: points * scale).write(to: folder.appendingPathComponent(name))
}
if CommandLine.arguments.count == 3 {
    try png(pixels: 1024).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
