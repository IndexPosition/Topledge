import AppKit
import ScreenCaptureKit

// Accessibility reads of other apps' menu bar items. Call off the main thread.

func ax(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
}
func axKids(_ e: AXUIElement) -> [AXUIElement] { ax(e, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
func axText(_ e: AXUIElement, _ attr: String) -> String { (ax(e, attr) as? String ?? "").components(separatedBy: .newlines)[0] }
func axActions(_ e: AXUIElement) -> [String] { var n: CFArray?; AXUIElementCopyActionNames(e, &n); return n as? [String] ?? [] }
func axElement(_ v: CFTypeRef?) -> AXUIElement? {
    guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
    return (v as! AXUIElement)
}
/// Top-left origin, primary screen based.
func axFrame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = ax(e, kAXPositionAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = ax(e, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func axHit(_ p: CGPoint) -> AXUIElement? {
    var e: AXUIElement?
    return AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &e) == .success ? e : nil
}

struct Part: Equatable { let element: AXUIElement, title: String, axID: String, frame: CGRect }

func extras(pid: pid_t) -> [Part] {
    guard let bar = axElement(ax(AXUIElementCreateApplication(pid), "AXExtrasMenuBar")) else { return [] }
    return axKids(bar).map { raw in
        let e = axActions(raw).isEmpty ? (axKids(raw).first ?? raw) : raw   // MenuBarAgent wraps items in an action-less group
        let title = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute].map { axText(e, $0) }.first { !$0.isEmpty } ?? ""
        return Part(element: e, title: title, axID: axText(e, kAXIdentifierAttribute), frame: axFrame(e))
    }
}

struct ScreenInfo {
    let frame: CGRect        // top-left origin, like AX
    let barHeight: CGFloat
    let notch: ClosedRange<CGFloat>?
    let name: String
    static var all: [ScreenInfo] {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return NSScreen.screens.map { s in
            let f = CGRect(x: s.frame.minX, y: top - s.frame.maxY, width: s.frame.width, height: s.frame.height)
            var notch: ClosedRange<CGFloat>?
            if s.safeAreaInsets.top > 0, let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
                notch = (f.minX + l.width)...max(f.minX + l.width, f.maxX - r.width)
            }
            return ScreenInfo(frame: f, barHeight: max(24, s.frame.maxY - s.visibleFrame.maxY, s.safeAreaInsets.top), notch: notch, name: s.localizedName)
        }
    }
    func barContains(_ p: CGPoint) -> Bool { p.x >= frame.minX && p.x < frame.maxX && p.y >= frame.minY - 1 && p.y < frame.minY + barHeight }
}

/// A frame that is really placed on some menu bar. Parked items sit at the screen bottom or have no size.
func onBar(_ f: CGRect, _ screens: [ScreenInfo]) -> Bool {
    f.width > 1 && screens.contains { s in
        s.barContains(CGPoint(x: f.midX, y: f.minY + 1)) && f.minX >= (s.notch?.upperBound ?? s.frame.minX) - 1
    }
}

func mousePoint() -> CGPoint {
    let p = NSEvent.mouseLocation
    return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
}
func screenUnderMouse() -> NSScreen {
    NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
}

// MARK: Real icons

/// Transparent picture of each display's menu bar (MenuBarAgent draws all items in one window per display and Space).
func captureBars() async -> [(CGRect, CGImage)] {
    guard CGPreflightScreenCaptureAccess(),
          let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false) else { return [] }
    var out: [(CGRect, CGImage)] = []
    for w in content.windows where w.owningApplication?.bundleIdentifier == "com.apple.MenuBarAgent" && w.windowLayer == 24 {
        guard w.frame.width > 100, w.frame.height < 80 else { continue }
        let c = SCStreamConfiguration()
        c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2)
        c.showsCursor = false; c.backgroundColor = .clear
        if let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: c) { out.append((w.frame, i)) }
    }
    return out
}

/// The bar of a display that is not in use is drawn faded and without most items: no source for icons.
func isFaded(_ i: CGImage) -> Bool {
    let w = i.width / 2, h = i.height
    guard let right = i.cropping(to: CGRect(x: i.width - w, y: 0, width: w, height: h)),
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
    ctx.draw(right, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return true }
    return !stride(from: 3, to: w * h * 4, by: 4).contains { px[$0] > 200 }
}

/// Crop `frame` out of a bar picture, trim empty edges, mark grey icons as template. nil = nothing drawn there, or the
/// drawing runs over the edge of the frame, which means picture and frame do not belong together.
func cropIcon(_ frame: CGRect, bar: CGRect, image: CGImage, tight: Bool) -> (image: NSImage, pixels: Data)? {
    let k = CGFloat(image.width) / bar.width
    let r = CGRect(x: (frame.minX - bar.minX) * k, y: 0, width: frame.width * k, height: CGFloat(image.height)).integral
    guard bar.contains(CGPoint(x: frame.midX, y: frame.midY)), let cut = image.cropping(to: r) else { return nil }
    let w = cut.width, h = cut.height
    guard w > 2, h > 2, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(cut, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: w * h * 4) else { return nil }
    var x0 = w, x1 = -1, y0 = h, y1 = -1, colored = 0, solid = 0
    for y in 0..<h { for x in 0..<w {
        let i = (y * w + x) * 4
        guard px[i + 3] > 24 else { continue }
        x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y); solid += 1
        if Int(max(px[i], px[i + 1], px[i + 2])) - Int(min(px[i], px[i + 1], px[i + 2])) > 30 { colored += 1 }
    } }
    guard tight || (x0 > 0 && x1 < w - 1) else { return nil }
    guard x1 > x0, y1 > y0, solid > 12, let full = ctx.makeImage(),
          let trimmed = full.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)) else { return nil }
    let img = NSImage(cgImage: trimmed, size: NSSize(width: CGFloat(trimmed.width) / k, height: CGFloat(trimmed.height) / k))
    img.isTemplate = colored * 20 < solid
    return (img, Data((y0...y1).flatMap { y in (x0...x1).map { px[(y * w + $0) * 4 + 3] & 0xF0 } }))
}

/// The menu bar's colors along `x` (points from the left edge of a display), read from the screen itself, so wallpaper,
/// tint and Stow's own style are all included. The row sampled is above every icon and title.
func barColors(display: CGRect, from x0: CGFloat, to x1: CGFloat, count: Int = 12) async -> [NSColor] {
    guard CGPreflightScreenCaptureAccess(), x1 > x0,
          let i = try? await SCScreenshotManager.captureImage(in: CGRect(x: display.minX + x0, y: display.minY + 2, width: x1 - x0, height: 1)),
          let ctx = CGContext(data: nil, width: count, height: 1, bitsPerComponent: 8, bytesPerRow: count * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
    ctx.interpolationQuality = .high
    ctx.draw(i, in: CGRect(x: 0, y: 0, width: count, height: 1))
    guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: count * 4) else { return [] }
    return (0..<count).map { NSColor(srgbRed: CGFloat(px[$0 * 4]) / 255, green: CGFloat(px[$0 * 4 + 1]) / 255, blue: CGFloat(px[$0 * 4 + 2]) / 255, alpha: 1) }
}
