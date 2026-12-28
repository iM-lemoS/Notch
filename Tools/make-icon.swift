// Cuts the square artwork into the macOS icon shape and writes an .iconset folder:
//   swift Tools/make-icon.swift Tools/icon-art.png AppIcon.iconset
//   iconutil -c icns AppIcon.iconset -o Resources/AppIcon.icns
import AppKit

let art = NSImage(contentsOfFile: CommandLine.arguments[1])!, folder = CommandLine.arguments[2]
try! FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!, cg = context.cgContext, scale = CGFloat(px) / 1024
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    cg.scaleBy(x: scale, y: scale)

    let rect = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: rect, xRadius: 186, yRadius: 186)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 22 * scale, color: CGColor(gray: 0, alpha: 0.32))
    NSColor.black.setFill()
    shape.fill()
    cg.restoreGState()
    shape.addClip()
    art.draw(in: rect)
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try! draw(size).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size).png"))
    try! draw(size * 2).write(to: URL(fileURLWithPath: "\(folder)/icon_\(size)x\(size)@2x.png"))
}
