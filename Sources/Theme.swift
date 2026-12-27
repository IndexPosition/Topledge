import AppKit
import SwiftUI

/// The name people see. Change CFBundleDisplayName in Resources/Info.plist (tools/rename.sh does) and it changes everywhere.
let appName = Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String ?? "Stow"

/// One look for the notch, shelves, the bar of hidden items and the Command Bar.
enum Theme {
    static var accent: Color { let h = Store.shared.c.accent; return h.isEmpty ? .accentColor : Color(hex: h) }
    static var nsAccent: NSColor { let h = Store.shared.c.accent; return h.isEmpty ? .controlAccentColor : NSColor(hex: h) }
    static let shelfColors = ["", "#FF453A", "#FF9F0A", "#FFD60A", "#30D158", "#64D2FF", "#0A84FF", "#BF5AF2", "#FF375F"]
    static let shelfColorNames = ["None", "Red", "Orange", "Yellow", "Green", "Cyan", "Blue", "Purple", "Pink"]
    static func tap(_ on: Bool = true) { if on, Store.shared.c.notchHaptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// Filled button used in the notch and on shelves: lights up under the pointer, sinks when pressed.
struct PressStyle: ButtonStyle {
    var on = false, radius: CGFloat = 10
    func makeBody(configuration c: Configuration) -> some View { Inner(c: c, on: on, radius: radius) }
    private struct Inner: View {
        let c: Configuration, on: Bool, radius: CGFloat
        @State private var over = false
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            c.label.background(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary.opacity(over ? 0.18 : 0.09)), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous)).scaleEffect(c.isPressed ? 0.95 : 1).opacity(enabled ? 1 : 0.4)
                .animation(.easeOut(duration: 0.08), value: c.isPressed).onHover { over = $0 }
        }
    }
}
struct IconButton: View {
    let symbol: String, label: String
    var size: CGFloat = 22, on = false
    let run: () -> Void
    init(_ symbol: String, _ label: String, size: CGFloat = 22, on: Bool = false, _ run: @escaping () -> Void) { self.symbol = symbol; self.label = label; self.size = size; self.on = on; self.run = run }
    var body: some View {
        Button(action: run) { Image(systemName: symbol).font(.system(size: size * 0.46, weight: .bold)).frame(width: size, height: size) }.buttonStyle(PressStyle(on: on, radius: size / 2)).help(label).accessibilityLabel(label)
    }
}

extension NSImage {
    /// One bitmap for a 2x display. App icons and artwork hold many large ones, which cost time at every draw.
    func scaled(_ side: CGFloat) -> NSImage {
        let k = min(1, side / max(size.width, size.height, 1)), z = NSSize(width: max(1, size.width * k), height: max(1, size.height * k))
        guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(z.width * 2), pixelsHigh: Int(z.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return self }
        r.size = z          // before the context is made: it takes its scale from this
        guard let g = NSGraphicsContext(bitmapImageRep: r) else { return self }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = g; g.imageInterpolation = .high; draw(in: NSRect(origin: .zero, size: z))
        let i = NSImage(size: z); i.addRepresentation(r); return i
    }
}
