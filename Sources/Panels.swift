import AppKit
import SwiftUI

extension NSColor {
    convenience init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: String(hex.drop { $0 == "#" })).scanHexInt64(&v)
        if hex.drop(while: { $0 == "#" }).count <= 6 { v = v << 8 | 0xFF }
        self.init(srgbRed: CGFloat(v >> 24 & 255) / 255, green: CGFloat(v >> 16 & 255) / 255, blue: CGFloat(v >> 8 & 255) / 255, alpha: CGFloat(v & 255) / 255)
    }
    var hex: String {
        guard let c = usingColorSpace(.sRGB) else { return "#000000FF" }
        return String(format: "#%02X%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)), Int(round(c.alphaComponent * 255)))
    }
}
extension Color { init(hex: String) { self.init(nsColor: NSColor(hex: hex)) } }

/// Borderless floating panel that never activates Stow, so the app you are in keeps focus.
final class Panel: NSPanel {
    var wantsKey = false
    var onEscape: () -> Void = {}
    var onKey: (NSEvent) -> Bool = { _ in false }
    init(level: NSWindow.Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        isOpaque = false; backgroundColor = .clear; hasShadow = false; hidesOnDeactivate = false; isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        animationBehavior = .none
    }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }   // AppKit keeps windows out of the menu bar otherwise
    override var canBecomeKey: Bool { wantsKey }
    var onScroll: (NSEvent) -> Bool = { _ in false }
    override func sendEvent(_ e: NSEvent) {
        if e.type == .leftMouseDown, becomesKeyOnlyIfNeeded, !isKeyWindow { makeKey(); makeFirstResponder(nil) }      // a click anywhere on a shelf gives it the keys
        if e.type == .keyDown && onKey(e) || e.type == .scrollWheel && onScroll(e) { return }
        super.sendEvent(e)
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { onKey(e) || super.performKeyEquivalent(with: e) }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

struct Backdrop: ViewModifier {
    let fill: String, c1: String, c2: String, radius: CGFloat
    var bar: [NSColor] = []        // sampled menu bar colors; empty without Screen Recording
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        switch fill {
        case "menubar" where !bar.isEmpty:
            let light = bar.map { 0.299 * $0.redComponent + 0.587 * $0.greenComponent + 0.114 * $0.blueComponent }.reduce(0, +) / CGFloat(bar.count) > 0.6
            content.background(LinearGradient(colors: bar.map { Color(nsColor: $0) }, startPoint: .leading, endPoint: .trailing), in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 1)
                .environment(\.colorScheme, light ? .light : .dark)      // icons stay readable on any color
        case "solid": content.background(Color(hex: c1), in: shape)
        case "gradient": content.background(LinearGradient(colors: [Color(hex: c1), Color(hex: c2)], startPoint: .leading, endPoint: .trailing), in: shape)
        default: content.glassEffect(.regular, in: shape)
        }
    }
}

// MARK: Stow Bar

final class BarController {
    static let shared = BarController()
    private let panel = Panel(level: .popUpMenu)
    private var includeAlways = false
    private var run = 0
    private(set) var closedAt = Date.distantPast
    var isOpen: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    func toggle(always: Bool = false) { isOpen && includeAlways == always ? close() : show(always: always) }
    /// Reads the menu bar's color first (a few hundredths of a second), then shows the bar.
    func show(always: Bool = false) {
        run += 1
        let r = run, screen = screenUnderMouse()
        guard Store.shared.c.barFill == "menubar", CGPreflightScreenCaptureAccess() else { return present(always, screen, []) }
        let f = place(content(always, []), screen)
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let d = CGRect(x: screen.frame.minX, y: top - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
        Task { @MainActor in
            let c = await barColors(display: d, from: f.minX - screen.frame.minX, to: f.maxX - screen.frame.minX)
            if self.run == r { self.present(always, screen, c) }
        }
    }
    private func content(_ always: Bool, _ colors: [NSColor]) -> NSHostingView<BarView> {
        let v = NSHostingView(rootView: BarView(tiles: Engine.shared.tiles { $0 == .hidden || always && $0 == .always }, c: Store.shared.c, colors: colors))
        v.sizingOptions = [.intrinsicContentSize]
        return v
    }
    private func place(_ view: NSView, _ screen: NSScreen) -> NSRect {
        let vis = screen.frame
        var size = view.fittingSize
        size.width = min(size.width, vis.width - 16)
        let barBottom = min(screen.visibleFrame.maxY, vis.maxY - max(24, screen.safeAreaInsets.top))
        var x: CGFloat
        switch Store.shared.c.barPosition {
        case "mouse": x = NSEvent.mouseLocation.x - size.width / 2
        case "center": x = vis.midX - size.width / 2
        case "right": x = vis.maxX - size.width - 8
        default: x = (AppDelegate.shared.iconFrame(on: screen)?.midX ?? vis.maxX - size.width / 2) - size.width / 2
        }
        x = min(max(x, vis.minX + 8), vis.maxX - size.width - 8)
        return NSRect(x: x, y: barBottom - size.height - 2, width: size.width, height: size.height)
    }
    private func present(_ always: Bool, _ screen: NSScreen, _ colors: [NSColor]) {
        includeAlways = always
        let view = content(always, colors)
        panel.contentView = view
        panel.onEscape = { [weak self] in self?.close() }
        let f = place(view, screen), fresh = !isOpen
        panel.setFrame(f, display: true)
        if fresh, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 0; panel.setFrameOrigin(NSPoint(x: f.minX, y: f.minY + 6))
            NSAnimationContext.runAnimationGroup { $0.duration = 0.14; $0.timingFunction = .init(name: .easeOut); panel.animator().alphaValue = 1; panel.animator().setFrameOrigin(f.origin) }
        }
        panel.orderFrontRegardless()
        AppDelegate.shared.updateIcon()
    }
    func close() {
        run += 1                    // also cancels a bar that is still reading colors
        guard isOpen else { return }
        panel.orderOut(nil); closedAt = Date()
        AppDelegate.shared.updateIcon()
    }
    func reload() { if isOpen { show(always: includeAlways) } }
}

struct BarView: View {
    let tiles: [Tile], c: Config, colors: [NSColor]
    var body: some View {
        Group {
            if tiles.isEmpty {
                Button("No hidden items. Choose some…") { BarController.shared.close(); SettingsWindow.show("items") }.buttonStyle(.plain).padding(.horizontal, 8)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: c.barSpacing) { ForEach(tiles) { TileView(tile: $0, c: c) } }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .modifier(Backdrop(fill: c.barFill, c1: c.barColor1, c2: c.barColor2, radius: c.barRadius, bar: colors))
        .padding(6)
    }
}

struct TileView: View {
    let tile: Tile, c: Config
    @State private var over = false
    var body: some View {
        Button { press(false) } label: {
            VStack(spacing: 2) {
                IconView(image: tile.image, size: c.barIconSize)
                if c.barLabels { Text(tile.name).font(.system(size: 9)).lineLimit(1).frame(maxWidth: 70) }
            }
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(.primary.opacity(over ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(over ? 1.06 : 1).animation(.easeOut(duration: 0.12), value: over)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(tile.name).accessibilityLabel(tile.name)
        .contextMenu {
            Button("Open Secondary Menu") { press(true) }
            Divider()
            Button("Always Show") { Store.shared.c.profile.sections[tile.item] = .visible }
            Button("Always Hide") { Store.shared.c.profile.sections[tile.item] = .always }
        }
    }
    private func press(_ secondary: Bool) {
        BarController.shared.close()
        Engine.shared.open(tile.item, part: tile.part, secondary: secondary || NSEvent.modifierFlags.contains(.control))
    }
}

struct IconView: View {
    let image: NSImage, size: CGFloat
    var body: some View {
        let r = image.size.width / max(1, image.size.height)
        Image(nsImage: image).renderingMode(image.isTemplate ? .template : .original)
            .resizable().aspectRatio(contentMode: .fit)
            .frame(width: min(size * max(r, 1), 160), height: image.isTemplate || r > 1.3 ? size * 0.8 : size).frame(height: size)
    }
}

// MARK: Clipboard

struct Clip: Identifiable, Equatable { let id = UUID(); let text: String?; let image: NSImage?; let date: Date }

/// Text and images copied while Stow runs. Memory only: nothing is written to disk.
final class Clipboard: ObservableObject {
    static let shared = Clipboard()
    @Published private(set) var clips: [Clip] = []
    private var timer: Timer?, count = NSPasteboard.general.changeCount
    func configure() {
        let on = Store.shared.c.clipboard
        if !on { timer?.invalidate(); timer = nil; clips = []; return }
        guard timer == nil else { return }
        count = NSPasteboard.general.changeCount
        timer = .scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] _ in self?.poll() }
    }
    func clear() { clips = [] }
    func remove(_ c: Clip) { clips.removeAll { $0.id == c.id } }
    private func poll() {
        let p = NSPasteboard.general
        guard p.changeCount != count else { return }
        count = p.changeCount
        // Password managers mark secrets with these types (nspasteboard.org).
        let skip = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"]
        guard !(p.types ?? []).contains(where: { skip.contains($0.rawValue) }) else { return }
        if let s = p.string(forType: .string), !s.isEmpty, s.utf8.count < 1_000_000 {
            clips.removeAll { $0.text == s }
            clips.insert(Clip(text: s, image: nil, date: Date()), at: 0)
        } else if let i = NSImage(pasteboard: p) { clips.insert(Clip(text: nil, image: i, date: Date()), at: 0) }
        clips = Array(clips.prefix(Store.shared.c.clipboardLimit))
    }
    func copy(_ c: Clip) {
        let p = NSPasteboard.general
        p.clearContents()
        if let t = c.text { p.setString(t, forType: .string) } else if let i = c.image { p.writeObjects([i]) }
    }
}

// MARK: Command Bar

struct Command: Identifiable { let id: String, title: String, subtitle: String, group: String, image: NSImage, run: () -> Void }

final class CommandModel: ObservableObject {
    @Published var query = "" { didSet { selected = 0 } }
    @Published var selected = 0
    var all: [Command] = []
    var results: [Command] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let groups = ["Tools", "Menu Bar Items", "Shelf", "Notch", "Actions", "Profiles", "Clipboard"]
        // best match first inside a group; groups keep a fixed order
        // "12" or "12 min": a timer of that length
        let n = Double(q.prefix { $0.isNumber }) ?? 0, timer = n >= 1 && n <= 1440 && fuzzy(q.drop { $0.isNumber }.trimmingCharacters(in: .whitespaces), "minutes") == 0
            ? [Command(id: "timer", title: "Start a \(Int(n))-minute timer", subtitle: "Timer", group: "Tools", image: NSImage(systemSymbolName: "timer", accessibilityDescription: nil)!) { Tools.shared.countdown(n) }] : []
        return groups.reduce(into: timer) { out, g in
            var hits: [(score: Int, at: Int, c: Command)] = []
            for (i, c) in all.enumerated() where c.group == g { if let f = fuzzy(q, c.title), g != "Clipboard" || f < 3 { hits.append((f, i, c)) } }
            hits.sort { ($0.score, $0.at) < ($1.score, $1.at) }
            let limit = !q.isEmpty || g == "Menu Bar Items" ? 40 : g == "Clipboard" ? 8 : 5
            out += hits.prefix(limit).map(\.c)
        }
    }
}

final class CommandBar {
    static let shared = CommandBar()
    private let panel = Panel(level: .popUpMenu)
    let model = CommandModel()
    var isOpen: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    func toggle() { isOpen ? close() : show() }
    func show(_ query: String = "") {
        BarController.shared.close()
        let e = Engine.shared
        func s(_ n: String) -> NSImage { NSImage(systemSymbolName: n, accessibilityDescription: nil) ?? NSImage() }
        var all = e.tiles { _ in true }.map { t in
            Command(id: t.id, title: t.name, subtitle: Store.shared.c.section(t.item).title, group: "Menu Bar Items", image: t.image) { e.open(t.item, part: t.part) }
        }
        let d = AppDelegate.shared!
        let c = Store.shared.c, t = Tools.shared
        func add(_ g: String, _ id: String, _ title: String, _ sub: String, _ i: String, _ f: @escaping () -> Void) { all.append(Command(id: g + id, title: title, subtitle: sub, group: g, image: s(i), run: f)) }
        if t.ends != nil { add("Tools", "stop", "Stop Timer", clockTime(t.left), "stop.circle") { t.cancel() } }
        add("Tools", "focus", "Start Focus", "\(Int(c.focusMinutes)) min", "brain.head.profile") { t.focus() }
        for x in Switch.all where x.id != "bar" && (x.id != "shelf" || c.shelf) { add("Tools", x.id, x.name, x.on() ? "On" : "", x.symbol, x.run) }
        if c.shelf {
            let sh = Shelves.shared, now = sh.current, items = now.target
            add("Shelf", "clip", "New Shelf from Clipboard", "", "clipboard") { sh.fromClipboard() }
            if !items.isEmpty { for a in ShelfActions.all + ShelfActions.own where a.sub == nil && ShelfActions.fits(a, items) { add("Shelf", a.id, a.name, "Shelf: \(now.s.title)", a.symbol) { ShelfActions.perform(a, now, items, nil) } } }
            for r in sh.recent { add("Shelf", r.id.uuidString, r.title, "Recent shelf", "clock.arrow.circlepath") { sh.reopen(r) } }
        }
        if c.notch { for p in NotchController.shared.shownPages { add("Notch", p.id, p.name, "Notch tab", p.symbol) { NotchController.shared.show(page: p.id) } } }
        if c.menuBar { add("Actions", "show", "Show Hidden Items", "", "eye") { d.reveal(.hidden) }; add("Actions", "all", "Show All Items", "", "eye.circle") { d.reveal(.all) }; add("Actions", "hide", "Hide Items", "", "eye.slash") { d.hide() }; add("Actions", "icons", "Refresh Icons", "", "arrow.clockwise") { e.refreshIcons() } }
        for p in SettingsWindow.panes { add("Actions", p.id, "Settings: \(p.title)", "", p.symbol) { SettingsWindow.show(p.id) } }
        all += Store.shared.c.profiles.map { p in Command(id: p.id, title: p.name, subtitle: "Switch profile", group: "Profiles", image: s("rectangle.stack")) { d.useProfile(p.id) } }
        all += Clipboard.shared.clips.map { c in
            Command(id: c.id.uuidString, title: c.text?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ") ?? "Image",
                    subtitle: "Copied \(c.date.formatted(date: .omitted, time: .shortened))", group: "Clipboard", image: c.image ?? s("doc.on.clipboard")) { Clipboard.shared.copy(c) }
        }
        model.all = all; model.query = query; model.selected = 0
        let v = NSHostingView(rootView: CommandView(m: model))
        panel.contentView = v
        panel.wantsKey = true
        panel.onEscape = { [weak self] in self?.close() }
        let f = screenUnderMouse().visibleFrame
        panel.setFrame(NSRect(x: f.midX - 310, y: f.maxY - 520, width: 620, height: 440), display: true)
        panel.makeKeyAndOrderFront(nil)
    }
    func close() { panel.orderOut(nil) }
    func run(_ c: Command) { close(); c.run() }
}

struct CommandView: View {
    @ObservedObject var m: CommandModel
    @FocusState private var focus: Bool
    var body: some View {
        let r = m.results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search items, shelves, tools…", text: $m.query).textFieldStyle(.plain).font(.system(size: 20)).focused($focus)
                    .onSubmit { if r.indices.contains(m.selected) { CommandBar.shared.run(r[m.selected]) } }
                    .onKeyPress(.downArrow) { m.selected = min(m.selected + 1, max(0, r.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { m.selected = max(m.selected - 1, 0); return .handled }
                    .onKeyPress(.escape) { CommandBar.shared.close(); return .handled }
            }.padding(16)
            Divider()
            if r.isEmpty { Text("No matches").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(r.enumerated()), id: \.element.id) { i, c in
                                if i == 0 || r[i - 1].group != c.group {
                                    Text(c.group).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 8)
                                }
                                Button { CommandBar.shared.run(c) } label: {
                                    HStack(spacing: 10) {
                                        IconView(image: c.image, size: 20).frame(width: 40)
                                        Text(c.title).lineLimit(1)
                                        Spacer()
                                        Text(c.subtitle).font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(i == m.selected ? Theme.accent.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(c.id)
                            }
                        }.padding(8)
                    }
                    .onChange(of: m.selected) { _, n in if r.indices.contains(n) { proxy.scrollTo(r[n].id) } }
                }
            }
        }
        .frame(width: 600, height: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(10)
        .onAppear { focus = true }
    }
}

// MARK: Menu bar styling: a window right below the (transparent) menu bar on every display

final class Styler {
    static let shared = Styler()
    static var covered: Bool { UserDefaults.standard.bool(forKey: "SLSMenuBarUseBlurredAppearance") }   // "Show menu bar background"
    private var panels: [Panel] = []
    private var menusEnd: CGFloat = 0       // right edge of the front app's menus
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "stow.styler")

    var look: Look {
        let p = Store.shared.c.profile
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return p.separateDark && dark ? p.darkLook : p.look
    }
    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.measure() }
        }
        measure()
    }
    func measure() {
        guard look.shape == "split", let pid = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier, pid != getpid() else { return update() }
        queue.async {
            let end = axElement(ax(AXUIElementCreateApplication(pid), kAXMenuBarAttribute)).map { axKids($0).map { axFrame($0).maxX }.max() ?? 0 } ?? 0
            DispatchQueue.main.async { self.menusEnd = end; self.update() }
        }
    }
    func update() {
        let l = look
        // With macOS's own background on, only a stray edge of ours would show.
        guard l.fill != "none" || l.borderWidth > 0, !Self.covered else { panels.forEach { $0.orderOut(nil) }; panels = []; return }
        let screens = NSScreen.screens, infos = ScreenInfo.all
        while panels.count < screens.count {
            let p = Panel(level: NSWindow.Level(Int(CGWindowLevelForKey(.mainMenuWindow)) - 1))
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panels.append(p)
        }
        while panels.count > screens.count { panels.removeLast().orderOut(nil) }
        for (i, s) in screens.enumerated() {
            let info = infos[i], h = info.barHeight, extra: CGFloat = l.shadow ? 10 : 0
            let boxes = Engine.shared.items.filter { !Engine.shared.denied.contains($0.id) }.flatMap(\.parts).map(\.frame) + [Engine.shared.ownFrame] + Widgets.shared.boxes
            let starts = boxes.filter { onBar($0, [info]) }.map(\.minX)
            let gap: (CGFloat, CGFloat)? = l.shape == "split" && menusEnd > info.frame.minX && !starts.isEmpty
                ? (min(menusEnd - info.frame.minX + 8, info.notch.map { $0.lowerBound - info.frame.minX } ?? .infinity), starts.min()! - info.frame.minX - 8) : nil
            panels[i].contentView = NSHostingView(rootView: LookView(l: l, gap: gap, height: h))
            panels[i].setFrame(NSRect(x: s.frame.minX, y: s.frame.maxY - h - extra, width: s.frame.width, height: h + extra), display: true)
            panels[i].orderFrontRegardless()
        }
    }
}

struct LookView: View {
    let l: Look, gap: (CGFloat, CGFloat)?, height: CGFloat
    var body: some View {
        GeometryReader { g in
            if let gap, gap.1 > gap.0 {
                piece(gap.0)
                piece(g.size.width - gap.1).offset(x: gap.1)
            } else { piece(g.size.width) }
        }
    }
    private func piece(_ w: CGFloat) -> some View {
        let h = max(4, height - l.inset * 2)
        let shape = RoundedRectangle(cornerRadius: l.shape == "full" ? 0 : h / 2, style: .continuous)
        return ZStack {
            switch l.fill {
            case "glass": Color.clear.glassEffect(.regular, in: shape)
            case "solid": shape.fill(Color(hex: l.color1))
            case "gradient": shape.fill(LinearGradient(colors: [Color(hex: l.color1), Color(hex: l.color2)], startPoint: .leading, endPoint: .trailing))
            default: Color.clear
            }
            if l.borderWidth > 0 { shape.strokeBorder(Color(hex: l.borderColor), lineWidth: l.borderWidth) }
        }
        .frame(width: max(0, w - l.inset * 2), height: h)
        .shadow(color: .black.opacity(l.shadow ? 0.45 : 0), radius: 4, y: 2)
        .padding(l.inset)
    }
}
