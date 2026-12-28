// Draws the app icon and writes an .iconset folder: swift Tools/make-icon.swift <folder>
import AppKit

let folder = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform()
    t.scale(by: CGFloat(px) / 1024)
    t.concat()

    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    body.addClip()
    NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.62, blue: 0.60, alpha: 1), NSColor(srgbRed: 0.16, green: 0.24, blue: 0.55, alpha: 1)])!
        .draw(in: body, angle: -65)

    // The notch, hanging from the top edge.
    let notch = NSBezierPath(roundedRect: NSRect(x: 262, y: 560, width: 500, height: 480), xRadius: 96, yRadius: 96)
    NSColor.black.setFill()
    notch.fill()

    // Sound bars that spill out of the notch.
    let heights: [CGFloat] = [170, 330, 460, 270, 380, 150]
    for (i, h) in heights.enumerated() {
        let bar = NSRect(x: 287 + CGFloat(i) * 80, y: 520 - h / 2, width: 50, height: h)
        NSGradient(colors: [NSColor(srgbRed: 1, green: 0.80, blue: 0.42, alpha: 1), NSColor(srgbRed: 1, green: 0.49, blue: 0.42, alpha: 1)])!
            .draw(in: NSBezierPath(roundedRect: bar, xRadius: 25, yRadius: 25), angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}
