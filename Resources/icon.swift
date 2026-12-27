// Draws the app icon: swift icon.swift out.iconset
import AppKit
let dir = CommandLine.arguments[1]
try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
for (pt, k) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let s = CGFloat(pt * k)
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s), pixelsHigh: Int(s), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r)
    let box = NSRect(x: s * 0.1, y: s * 0.1, width: s * 0.8, height: s * 0.8)
    NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.45, blue: 0.55, alpha: 1), ending: NSColor(srgbRed: 0.05, green: 0.16, blue: 0.27, alpha: 1))!.draw(in: NSBezierPath(roundedRect: box, xRadius: s * 0.18, yRadius: s * 0.18), angle: -90)
    NSColor.white.setFill()
    NSBezierPath(roundedRect: NSRect(x: s * 0.2, y: s * 0.62, width: s * 0.6, height: s * 0.13), xRadius: s * 0.065, yRadius: s * 0.065).fill()
    for (i, a) in [0.95, 0.65, 0.35].enumerated() { NSColor.white.withAlphaComponent(a).setFill(); NSBezierPath(ovalIn: NSRect(x: s * (0.24 + 0.2 * CGFloat(i)), y: s * 0.32, width: s * 0.12, height: s * 0.12)).fill() }
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(pt)x\(pt)\(k == 2 ? "@2x" : "").png"))
}
