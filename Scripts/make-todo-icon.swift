// Draws the Woozy Todo app icon into an .iconset folder for iconutil: a soft white tile with one blue checked ring. Usage: swift make-todo-icon.swift <out.iconset>.
import AppKit

guard CommandLine.arguments.count == 2 else {
    print("usage: make-todo-icon.swift <out.iconset>")
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

/// Drawn on Apple's 1024 grid: an 824 pt tile with 100 pt of air, so it sits level with other icons in Login Items.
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

    // The panel's own ring and check, in its light-mode accent.
    let accent = CGColor(srgbRed: 0, green: 88 / 255, blue: 208 / 255, alpha: 1)
    let ring = CGRect(x: 512 - 240, y: 512 - 240, width: 480, height: 480)
    context.setFillColor(accent)
    context.fillEllipse(in: ring)
    context.setStrokeColor(CGColor(gray: 1, alpha: 1))
    context.setLineWidth(62)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 400, y: 505))
    context.addLine(to: CGPoint(x: 484, y: 420))
    context.addLine(to: CGPoint(x: 630, y: 600))
    context.strokePath()
}

for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let pixels = points * scale
    guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
    draw(context, size: CGFloat(pixels))
    guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
    let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try png.write(to: folder.appendingPathComponent(name))
}
