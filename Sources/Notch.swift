import AppKit
import SwiftUI

// A panel that grows out of the camera notch. On displays without one it comes down from the middle of the top edge.

/// Something short to show beside the notch.
enum Flash: Equatable { case level(String, Float), text(String, String, Color) }

final class NotchController: ObservableObject {
    static let shared = NotchController()
    struct Spot { let id: CGDirectDisplayID, frame: NSRect, notch: NSRect, real: Bool }
    @Published private(set) var open: CGDirectDisplayID?
    @Published var tab = "home"
    @Published private(set) var flash: Flash?
    @Published private(set) var dropping = false
    private(set) var spots: [Spot] = []
    private var panels: [CGDirectDisplayID: Panel] = [:]
    private var monitors: [Any] = [], watch: Timer?, dwell: DispatchWorkItem?, flashEnd: DispatchWorkItem?, shrink: [CGDirectDisplayID: DispatchWorkItem] = [:]
    private var entered = false, outside: Date?
    @Published var editing = false
    @Published private(set) var zone: String?
    var zones: [String: CGRect] = [:]            // drop targets on screen, top-left origin
    private var swipe: CGFloat = 0, swiped = false
    /// The widgets of a tab whose part of the app is switched on. "drop" stands in when files arrive and no tab has a shelf.
    func widgets(_ id: String) -> [String] {
        let c = Store.shared.c
        return (id == "drop" ? ["shelf"] : c.notchPages.first { $0.id == id }?.widgets ?? []).filter { WidgetKind.of($0) != nil && ($0 != "shelf" || c.shelf) && ($0 != "items" || c.menuBar) }
    }
    var shownPages: [NotchPage] { Store.shared.c.notchPages.filter { editing || !widgets($0.id).isEmpty } }
    private var dropPage: String { shownPages.first { $0.widgets.contains("shelf") }?.id ?? "drop" }
    private func valid() { if tab != "drop" && !shownPages.contains(where: { $0.id == tab }) || tab == "drop" && !dropping && open == nil { tab = shownPages.first?.id ?? "" } }
    func go(_ id: String) {
        withAnimation(Theme.still ? nil : .easeOut(duration: 0.12)) { tab = id }
    }
    private func step(_ d: Int) { let p = shownPages.map(\.id); if let i = p.firstIndex(of: tab), p.indices.contains(i + d) { go(p[i + d]); Theme.tap() } }

    // MARK: Setup

    func configure() {
        let c = Store.shared.c
        NowPlaying.shared.configure(c.notch && (c.notchMedia || c.notchPages.contains { $0.widgets.contains("media") || $0.widgets.contains("lyrics") }))
        MediaKeys.shared.configure(c.notch && c.notchKeys)
        Watcher.shared.start()
        let new = !c.notch ? [] : NSScreen.screens.compactMap { s -> Spot? in
            let real = s.safeAreaInsets.top > 0 && s.auxiliaryTopLeftArea != nil && s.auxiliaryTopRightArea != nil
            guard real || c.notchDisplays == "all" else { return nil }
            let l = s.auxiliaryTopLeftArea?.width ?? 0, r = s.auxiliaryTopRightArea?.width ?? 0
            let w = real ? s.frame.width - l - r : 190, h = real ? s.safeAreaInsets.top : max(24, s.frame.maxY - s.visibleFrame.maxY - 1)
            return Spot(id: s.displayID, frame: s.frame, notch: NSRect(x: real ? s.frame.minX + l : s.frame.midX - w / 2, y: s.frame.maxY - h, width: w, height: h), real: real)
        }
        let same = new.count == spots.count && zip(new, spots).allSatisfy { $0.id == $1.id && $0.frame == $1.frame && $0.notch == $1.notch }
        if !same {
            spots = new; open = nil; watch?.invalidate(); watch = nil
            shrink.values.forEach { $0.cancel() }; shrink = [:]
            panels.values.forEach { $0.orderOut(nil) }; panels = [:]
            for s in new { panels[s.id] = make(s) }
        }
        valid()
        if spots.isEmpty { monitors.forEach(NSEvent.removeMonitor); monitors = [] } else if monitors.isEmpty {
            monitors = [NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.moved() },
                        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() },
                        NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.pulled(e) }].compactMap { $0 }
        }
        refresh()
    }
    private func make(_ s: Spot) -> Panel {
        let p = Panel(level: NSWindow.Level(Int(CGWindowLevelForKey(.mainMenuWindow)) + 3))
        let host = DropHost(NotchView(n: self, spot: s))
        host.accepts = { Store.shared.c.shelf }
        host.zone = { [weak self] p in self?.zones.first { $0.value.contains(p) }?.key }
        host.onHover = { [weak self] on, z in
            guard let self, Store.shared.c.shelf else { return }
            if self.dropping != on { self.dropping = on; if on, !self.widgets(self.tab).contains("shelf") { self.tab = self.dropPage } }
            if self.zone != z { self.zone = z; if z != nil { Theme.tap() } }
        }
        host.onDrop = { [weak host] i, z in
            guard Store.shared.c.shelf else { return }
            let s = Shelves.shared.notch; s.add(i)
            if let z, let a = ShelfActions.of(z) { ShelfActions.perform(a, s, i, host) }
        }
        p.onScroll = { [weak self] in self?.swiped($0) ?? false }
        p.contentView = host; p.onEscape = { [weak self] in self?.close() }; p.wantsKey = true
        return p
    }

    // MARK: Sizes

    static var body: NSSize { let k = min(1.4, max(0.85, Store.shared.c.notchSize)); return NSSize(width: (660 * k).rounded(), height: (190 * k).rounded()) }
    /// Music and the timer stay beside a real notch all the time. Elsewhere they would cover menus, so only short notices show.
    private var lasting: Bool { Tools.shared.ends != nil || Store.shared.c.notchMedia && NowPlaying.shared.playing }
    func wing(_ s: Spot) -> CGFloat {
        if let flash { if case .text(_, let t, _) = flash { return min(170, max(64, CGFloat(t.count) * 7.5 + 24)) }; return 96 }
        return s.real && lasting ? (Tools.shared.ends != nil ? 62 : 40) : 0
    }
    func size(_ s: Spot, grown: Bool = true) -> NSSize {
        if open == s.id, grown { return NSSize(width: Self.body.width, height: s.notch.height + Self.body.height) }
        let w = wing(s)
        return w > 0 ? NSSize(width: s.notch.width + 2 * w, height: s.notch.height) : s.notch.size
    }
    func visible(_ s: Spot) -> Bool { open == s.id || wing(s) > 0 }

    /// The window is only as big as what it shows, so it never blocks clicks. It grows at once and shrinks after the animation.
    func refresh() {
        objectWillChange.send()
        for s in spots {
            guard let p = panels[s.id] else { continue }
            shrink[s.id]?.cancel(); shrink[s.id] = nil
            let z = size(s), pad: CGFloat = 20, on = visible(s)
            let f = NSRect(x: s.notch.midX - z.width / 2 - pad, y: s.frame.maxY - z.height - pad, width: z.width + 2 * pad, height: z.height + pad)
            p.ignoresMouseEvents = open != s.id
            p.collectionBehavior = flash != nil || open == s.id ? [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary] : [.canJoinAllSpaces, .ignoresCycle, .stationary]
            if on { p.setFrame(p.isVisible ? p.frame.union(f) : f, display: false); p.orderFrontRegardless() }
            guard p.isVisible, !on || p.frame != f else { continue }
            let w = DispatchWorkItem { on ? p.setFrame(f, display: true) : p.orderOut(nil) }
            shrink[s.id] = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
        }
    }

    // MARK: Opening and closing

    private func spot(_ p: NSPoint) -> Spot? {
        spots.first { s in
            let zone = s.real ? s.notch : NSRect(x: s.notch.minX, y: s.frame.maxY - 3, width: s.notch.width, height: 3)
            return p.x >= zone.minX && p.x <= zone.maxX && p.y >= zone.minY && p.y <= s.frame.maxY + 1
        }
    }
    private func moved() {
        guard Store.shared.c.notchHover, open == nil else { return }
        guard let s = spot(NSEvent.mouseLocation) else { dwell?.cancel(); dwell = nil; return }
        guard dwell == nil else { return }
        let w = DispatchWorkItem { [weak self] in self?.dwell = nil; if self?.spot(NSEvent.mouseLocation)?.id == s.id { self?.show(s.id) } }
        dwell = w; DispatchQueue.main.asyncAfter(deadline: .now() + Store.shared.c.notchDelay, execute: w)
    }
    /// Something is being dragged: open early, so there is a target to drop on.
    func dragged(_ p: NSPoint) {
        guard Store.shared.c.shelf, open == nil, let s = spots.first(where: { abs(p.x - $0.notch.midX) < $0.notch.width / 2 + 60 && p.y > $0.notch.minY - 70 && p.y <= $0.frame.maxY + 1 }) else { return }
        tab = dropPage; show(s.id); entered = true       // closes by itself if the drag goes past
    }
    func toggle() { if open != nil { close() } else if let s = spots.first(where: { $0.id == screenUnderMouse().displayID }) ?? spots.first { show(s.id) } }
    func show(_ id: CGDirectDisplayID) {
        BarController.shared.close()
        flash = nil; entered = false; outside = nil; open = id
        valid(); Theme.tap(); refresh()
        watch?.invalidate()
        watch = .scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.check() }
    }
    /// Opened with a key, it waits for the pointer to come in first.
    private func check() {
        guard let id = open, let s = spots.first(where: { $0.id == id }) else { return }
        let z = size(s), p = NSEvent.mouseLocation
        let area = NSRect(x: s.notch.midX - z.width / 2, y: s.frame.maxY - z.height, width: z.width, height: z.height + 2).insetBy(dx: -14, dy: -14)
        if area.contains(p) { entered = true; outside = nil; return }
        guard entered, !editing, NSEvent.pressedMouseButtons == 0, !Engine.menuOpen() else { return }
        let since = outside ?? Date(); outside = since
        if Date().timeIntervalSince(since) > 0.35 { close() }
    }
    func close() {
        guard open != nil else { return }
        watch?.invalidate(); watch = nil; open = nil; dropping = false; editing = false; zone = nil; valid()
        refresh()
    }
    func flash(_ f: Flash, seconds: Double = 1.8) {
        guard Store.shared.c.notch, open == nil, !spots.isEmpty else { return }
        flash = f; refresh(); flashEnd?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.flash = nil; self?.refresh() }
        flashEnd = w; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
    /// Two fingers sideways in the open panel: next or previous tab.
    private func swiped(_ e: NSEvent) -> Bool {
        guard Store.shared.c.notchSwipe, e.hasPreciseScrollingDeltas else { return false }
        if e.phase == .began { swipe = 0; swiped = false }
        guard e.momentumPhase == [], abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || swiped else { return false }
        swipe += e.scrollingDeltaX
        if !swiped, abs(swipe) > 45 { swiped = true; step(swipe < 0 ? 1 : -1) }
        return true
    }
    /// Two fingers down on the closed notch open it.
    private func pulled(_ e: NSEvent) {
        guard Store.shared.c.notchSwipe, open == nil, e.phase == .changed, abs(e.scrollingDeltaY) > 4, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX), let s = spot(NSEvent.mouseLocation) else { return }
        show(s.id)
    }
    /// Opens on a certain tab: Command Bar, scripts.
    func show(page: String) { tab = page; if open == nil { toggle() } }
    /// Only the notes field takes the keyboard, and only once it is clicked.
    func takeKeyboard() { if let id = open { panels[id]?.makeKey() } }
}

// MARK: Shape

/// Flat on top with small outward curves, like the real notch.
struct NotchShape: Shape {
    var radius: CGFloat, ear: CGFloat = 6
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX - ear, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY + ear), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - radius))
        p.addQuadCurve(to: CGPoint(x: r.minX + radius, y: r.maxY), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - radius, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY - radius), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + ear))
        p.addQuadCurve(to: CGPoint(x: r.maxX + ear, y: r.minY), control: CGPoint(x: r.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

struct NotchView: View {
    @ObservedObject var n: NotchController
    let spot: NotchController.Spot
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var grown = false        // the panel is built first and grows after that, so nothing heavy happens while it moves
    var body: some View {
        let mounted = n.open == spot.id, open = mounted && grown, z = n.size(spot, grown: grown), on = n.visible(spot)
        ZStack(alignment: .top) {
            NotchShape(radius: open ? 28 : 10).fill(open && Store.shared.c.notchGlass ? AnyShapeStyle(LinearGradient(colors: [.black, .black.opacity(0.62)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(.black))
                .background { if open, Store.shared.c.notchGlass { Color.clear.glassEffect(.regular, in: NotchShape(radius: 28)) } }.shadow(color: .black.opacity(open ? 0.4 : 0), radius: 8, y: 3)
            if mounted {
                // laid out once at its final size; only the shape around it grows
                let full = n.size(spot)
                NotchBody(n: n, spot: spot).frame(width: full.width, height: full.height).frame(width: z.width, height: z.height, alignment: .top).clipShape(NotchShape(radius: 28))
                    .opacity(open ? 1 : 0).animation(.easeOut(duration: 0.16), value: open).onAppear { DispatchQueue.main.async { grown = true } }.onDisappear { grown = false }
                    .transition(.opacity.animation(.easeOut(duration: 0.1)))
            } else if on { wings.transition(.opacity) }
        }
        .frame(width: z.width, height: z.height, alignment: .top)
        .opacity(on || spot.real ? 1 : 0)
        .animation(still ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: z)
        .animation(.easeOut(duration: 0.2), value: on)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }
    private var wings: some View {
        HStack(spacing: 0) {
            left.frame(maxWidth: .infinity, alignment: .leading)
            Color.clear.frame(width: spot.real ? spot.notch.width : 20)
            right.frame(maxWidth: .infinity, alignment: .trailing)
        }.padding(.horizontal, 12).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
    }
    @ViewBuilder private var left: some View {
        switch n.flash {
        case .level(let s, _): Image(systemName: s).contentTransition(.symbolEffect(.replace))
        case .text(let s, _, let c): Image(systemName: s).foregroundStyle(c)
        case nil: if Tools.shared.ends != nil { Image(systemName: Tools.shared.phase == .focus ? "brain.head.profile" : Tools.shared.phase == .rest ? "cup.and.saucer.fill" : "timer").foregroundStyle(Tools.shared.color) } else { Art(size: 20) }
        }
    }
    @ViewBuilder private var right: some View {
        switch n.flash {
        case .level(_, let v): Capsule().fill(.white.opacity(0.25)).frame(height: 5).overlay(alignment: .leading) { GeometryReader { g in Capsule().fill(.white).frame(width: g.size.width * CGFloat(v)) } }.accessibilityLabel("\(Int(v * 100)) percent")
        case .text(_, let t, let c): Text(t).foregroundStyle(c)
        case nil: if Tools.shared.ends != nil { TimelineView(.periodic(from: .now, by: 1)) { _ in Text(clockTime(Tools.shared.left.rounded(.up))).monospacedDigit().foregroundStyle(Tools.shared.color) } } else { Bars().frame(width: 16, height: 12) }
        }
    }
}

/// Moving bars while music plays. Core Animation runs them, so Stow itself does no work.
struct Bars: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView(); v.wantsLayer = true
        for i in 0..<4 {
            let l = CALayer(); l.backgroundColor = NSColor.white.cgColor; l.cornerRadius = 1; l.frame = CGRect(x: CGFloat(i) * 4.3, y: 0, width: 2.6, height: 12)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let a = CABasicAnimation(keyPath: "transform.scale.y"); a.fromValue = 0.25; a.toValue = 1; a.duration = [0.42, 0.31, 0.5, 0.37][i]; a.autoreverses = true; a.repeatCount = .infinity; a.isRemovedOnCompletion = false; a.preferredFrameRateRange = .init(minimum: 10, maximum: 30, preferred: 24)
                l.add(a, forKey: "b")
            }
            v.layer?.addSublayer(l)
        }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}

// MARK: Open panel

struct NotchBody: View {
    @ObservedObject var n: NotchController
    @ObservedObject var store = Store.shared
    let spot: NotchController.Spot
    @State private var battery = ""
    @State private var charging = false
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(n.shownPages) { p in
                            let on = n.tab == p.id
                            Button { n.go(p.id) } label: {
                                HStack(spacing: 5) { Image(systemName: p.symbol).font(.system(size: 12, weight: .medium)); if on, !spot.real { Text(p.name).font(.system(size: 11, weight: .semibold)).lineLimit(1) } }.padding(.horizontal, 9).frame(minWidth: 32).frame(height: 22).background(.white.opacity(on ? 0.18 : 0), in: Capsule()).contentShape(Capsule())
                            }.buttonStyle(.plain).foregroundStyle(on ? .white : .white.opacity(0.55)).help(p.name).accessibilityLabel(p.name).accessibilityAddTraits(on ? .isSelected : [])
                        }
                        if n.editing { small("plus", "New tab") { let p = NotchPage(widgets: ["launcher"]); store.c.notchPages.append(p); n.tab = p.id } }
                    }.padding(3)
                }.scrollBounceBehavior(.basedOnSize).frame(maxWidth: .infinity, alignment: .leading)
                if spot.real { Color.clear.frame(width: spot.notch.width) }
                HStack(spacing: 2) {
                    Spacer(minLength: 0)
                    if !battery.isEmpty, !n.editing { Text(battery).font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(charging ? .green : .white.opacity(0.7)).padding(.trailing, 4) }
                    if n.editing { Button { n.editing = false } label: { Text("Done").font(.system(size: 11, weight: .bold)).padding(.horizontal, 12).frame(height: 22) }.buttonStyle(PressStyle(on: true, radius: 11)) } else {
                        small("magnifyingglass", "Command Bar") { n.close(); CommandBar.shared.show() }
                        small("slider.horizontal.3", "Edit this tab") { n.editing = true }
                        small("gearshape.fill", "Settings") { n.close(); SettingsWindow.show("notch") }
                    }
                }.frame(maxWidth: spot.real ? .infinity : 150)
            }.padding(.horizontal, 14).frame(height: spot.notch.height)
            content.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16).frame(maxWidth: .infinity, maxHeight: .infinity).id(n.tab).transition(.asymmetric(insertion: .opacity, removal: .identity))
        }.onAppear { if let b = batteryFacts() { battery = "\(b.percent)%"; charging = b.charging } }.foregroundStyle(.white).tint(Theme.accent).focusEffectDisabled(!NSApp.isFullKeyboardAccessEnabled)
    }
    private func small(_ s: String, _ t: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Image(systemName: s).font(.system(size: 12)).frame(width: 26, height: 22).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).help(t).accessibilityLabel(t) }

    private var content: some View {
        let ids = n.widgets(n.tab)
        return GeometryReader { g in
            let gap: CGFloat = 10, more = n.editing ? 54 + gap : 0
            let room = g.size.width - gap * CGFloat(max(0, ids.count - 1)) - more, total = CGFloat(max(1, WidgetKind.weight(ids)))
            HStack(spacing: gap) {
                ForEach(ids, id: \.self) { id in
                    NotchWidget(id: id, n: n).allowsHitTesting(!n.editing).opacity(n.editing ? 0.25 : 1).overlay { if n.editing { editor(id, ids) } }
                        .frame(width: max(0, room * CGFloat(WidgetKind.of(id)?.weight ?? 1) / total)).clipped()
                }
                if n.editing { adder.frame(width: 54) }
            }
        }.animation(Theme.still ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: ids)
    }
    private func change(_ f: (inout NotchPage) -> Void) { if let i = store.c.notchPages.firstIndex(where: { $0.id == n.tab }) { f(&store.c.notchPages[i]); Theme.tap() } }
    private func editor(_ id: String, _ ids: [String]) -> some View {
        let k = WidgetKind.of(id), i = ids.firstIndex(of: id) ?? 0
        func swap(_ d: Int) { change { p in if let a = p.widgets.firstIndex(of: id), p.widgets.indices.contains(a + d) { p.widgets.swapAt(a, a + d) } } }
        return VStack(spacing: 8) {
            Label(k?.name ?? id, systemImage: k?.symbol ?? "square").font(.system(size: 12, weight: .semibold)).lineLimit(1)
            HStack(spacing: 6) {
                IconButton("chevron.left", "Move left", size: 26) { swap(-1) }.disabled(i == 0)
                IconButton("minus", "Remove \(k?.name ?? id)", size: 26) { change { $0.widgets.removeAll { $0 == id } } }
                IconButton("chevron.right", "Move right", size: 26) { swap(1) }.disabled(i == ids.count - 1)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5])))
    }
    private var adder: some View {
        let page = store.c.notchPages.first { $0.id == n.tab }, free = page.map(WidgetKind.fitting) ?? []
        return Menu {
            if free.isEmpty { Text("This tab is full. Remove something or add a tab.") }
            ForEach(free) { k in Button { change { $0.widgets.append(k.id) } } label: { Label(k.name, systemImage: k.symbol) } }
            Divider()
            if store.c.notchPages.count > 1 { Button("Delete This Tab", role: .destructive) { store.c.notchPages.removeAll { $0.id == n.tab }; n.tab = n.shownPages.first?.id ?? "" } }
        } label: { Image(systemName: "plus").font(.system(size: 18, weight: .semibold)).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Add a widget")
    }
}
