import AppKit
import Combine

func log(_ s: String) {
    let line = "\(Date().formatted(.iso8601)) \(s)\n"
    let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/Stow.log")
    if let h = try? FileHandle(forWritingTo: url) {
        // ponytail: truncate at 1 MB instead of rotating
        if (try? h.seekToEnd()) ?? 0 > 1_000_000 { try? h.truncate(atOffset: 0) }
        try? h.write(contentsOf: Data(line.utf8)); try? h.close()
    } else { try? Data(line.utf8).write(to: url) }
}

// MARK: Settings storage

final class Store: ObservableObject {
    static let shared = Store()
    static let folder: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stow")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }()
    let url = folder.appendingPathComponent("config.json")
    @Published var c: Config { didSet { if c != oldValue { changed(oldValue) } } }
    private var pending: DispatchWorkItem?

    init() {
        guard let d = try? Data(contentsOf: url) else { c = Config(); return }
        do { c = try decodeConfig(d) } catch {
            log("config unreadable, kept as config.broken.json: \(error)")
            try? d.write(to: Self.folder.appendingPathComponent("config.broken.json"))
            c = Config()
        }
    }
    private func changed(_ old: Config) {
        pending?.cancel()
        let w = DispatchWorkItem { [self] in save() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
        DispatchQueue.main.async { AppDelegate.shared.configChanged(from: old) }
    }
    func save() {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try e.encode(c).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { log("config not saved: \(error)") }
    }
}

// MARK: Items

struct BarItem: Identifiable, Equatable {
    let id: String            // bundle id or "sys:N"
    let name: String
    let pid: pid_t
    var parts: [Part]
    let manageable: Bool      // macOS only keeps apps from /Applications visible while anything is hidden
}

/// One clickable icon. An app with several menu bar items gives several tiles.
struct Tile: Identifiable { let id: String, item: String, part: Int, name: String, image: NSImage }

private let sym = (alloc: NSSelectorFromString("alloc"), initCfg: NSSelectorFromString("initWithAllowedSystemItems:allowedBundleIdentifiers:"),
                   activate: NSSelectorFromString("activateWithConfiguration:completionHandler:"), invalidate: NSSelectorFromString("invalidate"))

final class Engine: ObservableObject {
    static let shared = Engine()
    @Published private(set) var items: [BarItem] = []
    @Published private(set) var state = RevealState()
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var problem: String?
    @Published private(set) var icons: [String: NSImage] = [:]
    var titleChanged: [String: Date] = [:]
    private(set) var ownFrame = CGRect.zero

    private var held: (NSObject, Restriction)?
    private var inFlight: Int?, token = 0, dirty = false, renew = false
    private var paused = 0              // >0: show everything (clock click, icon refresh)
    private var known: Set<String> = [], savedKnown = 0
    private var appIcons: [String: NSImage] = [:]
    private var agentPid: pid_t?
    private var seenPids: Set<pid_t> = [], placed: Set<String> = []   // apps whose items macOS has put on the bar
    private var reading = false, readAgain = false
    private var kvo: NSKeyValueObservation?
    private let queue = DispatchQueue(label: "stow.ax", qos: .userInitiated)
    private var timer: Timer?

    func start() {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        let d = UserDefaults.standard.stringArray(forKey: "known") ?? []
        known = Set(d).union(installedApps())
        loadIcons()
        // An app launched while we hide is invisible until its bundle is on the allow-list.
        kvo = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            DispatchQueue.main.async { for d in [0, 0.7, 1.5, 3, 6] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { self?.refresh() } } }
        }
        timer = .scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.refresh() }
        // Only when a hidden item has no picture yet: show everything briefly to take it.
        let c = Store.shared.c, running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let missing = c.profile.sections.contains { $1 != .visible && icons["\($0)#0"] == nil && (systemCode($0) != nil || running.contains($0)) }
        if missing, c.barRealIcons, CGPreflightScreenCaptureAccess() { refreshIcons() }
        refresh()
    }

    private func installedApps() -> Set<String> {
        var out = Set<String>()
        for dir in ["/Applications", "/Applications/Utilities"] {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".app") {
                if let id = Bundle(path: "\(dir)/\(n)")?.bundleIdentifier { out.insert(id) }
            }
        }
        return out
    }

    // MARK: Inventory

    func refresh() {
        if reading { readAgain = true; return }
        reading = true
        let ok = AXIsProcessTrusted()
        if ok != trusted { trusted = ok; log("accessibility: \(ok)"); DispatchQueue.main.async { NotchController.shared.configure() } }
        let me = getpid(), screens = ScreenInfo.all
        queue.async { [self] in
            // each of these facts is a question to another process: 50 ms for all apps, so never on the main thread
            let apps = NSWorkspace.shared.runningApplications.compactMap { a in a.bundleIdentifier.map { App(id: $0, pid: a.processIdentifier, name: a.localizedName ?? $0, path: a.bundleURL?.path ?? "", background: a.activationPolicy == .prohibited) } }.filter { $0.pid != me }
            DispatchQueue.main.async { [self] in
                known.formUnion(apps.map(\.id))
                updatePlaced(apps)
                // MenuBarAgent forgets our list when it restarts.
                let agent = apps.first { $0.id == "com.apple.MenuBarAgent" }?.pid
                if let agent, let old = agentPid, agent != old {
                    log("MenuBarAgent restarted, hiding again")
                    held?.0.perform(sym.invalidate); held = nil; inFlight = nil
                }
                agentPid = agent ?? agentPid
                apply()
            }
            var parts = [[Part]](repeating: [], count: apps.count)
            if ok { parts.withUnsafeMutableBufferPointer { b in
                let p = UncheckedSendableBox(b)
                DispatchQueue.concurrentPerform(iterations: apps.count) { p.value[$0] = extras(pid: apps[$0].pid) }
            } }
            var out: [BarItem] = [], system: [Int: (pid_t, Part)] = [:]
            var seen: [String: Int] = [:]
            for (i, a) in apps.enumerated() {
                let id = a.id
                if id == "com.apple.controlcenter" || id == "com.apple.MenuBarAgent" {
                    for p in parts[i] { if let s = systemItems.first(where: { p.axID.lowercased().hasPrefix($0.axID) }), system[s.code] == nil || onBar(p.frame, screens) { system[s.code] = (a.pid, p) } }
                    continue
                }
                let path = a.path
                if ok ? parts[i].isEmpty : (id.hasPrefix("com.apple.") || a.background || path.contains(".appex") || path.contains(".xpc")) { continue }
                if let j = seen[id] { out[j].parts += parts[i]; continue }
                seen[id] = out.count
                out.append(BarItem(id: id, name: a.name, pid: a.pid, parts: parts[i],
                                   manageable: path.hasPrefix("/Applications/") || path.hasPrefix("/System/")))
            }
            out.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            out = systemItems.map { s in BarItem(id: systemID(s.code), name: s.name, pid: system[s.code]?.0 ?? 0, parts: system[s.code].map { [$0.1] } ?? [], manageable: true) } + out
            DispatchQueue.main.async { [self, parts] in
                let before = Dictionary(items.map { ($0.id, $0.parts.map(\.title)) }, uniquingKeysWith: { a, _ in a })
                for i in out { if let b = before[i.id], !b.isEmpty, b.count == i.parts.count, b != i.parts.map(\.title) { titleChanged[i.id] = Date() } }
                if items != out { items = out }        // every view that shows them is drawn again
                for (i, a) in apps.enumerated() where parts[i].contains(where: { $0.frame.width > 1 }) { seenPids.insert(a.pid) }
                updatePlaced(apps)
                ownFrame = AppDelegate.shared.ownBox
                if known.count != savedKnown { savedKnown = known.count; UserDefaults.standard.set(Array(known), forKey: "known") }
                reading = false
                apply()
                AppDelegate.shared.inventoryChanged()
                if readAgain { readAgain = false; refresh() }
            }
        }
    }

    private struct App { let id: String, pid: pid_t, name: String, path: String, background: Bool }
    private func updatePlaced(_ apps: [App]) {
        seenPids.formIntersection(apps.map(\.pid))
        placed = Set(apps.filter { seenPids.contains($0.pid) }.map(\.id))
    }

    /// An item created while its app is denied never reaches the bar or Accessibility, so it could not be opened from
    /// anywhere. Deny an app only once its running copy has been placed; that shows it for a moment after launch.
    var denied: Set<String> {
        guard paused == 0 else { return [] }
        let c = Store.shared.c
        let d = deniedItems(c, candidates: known.union(items.map(\.id)).union(c.profile.sections.keys), state)
        return trusted ? d.filter { systemCode($0) != nil || placed.contains($0) } : d
    }

    // MARK: Restriction (one activation at a time; overlapping ones can leave an assertion behind)

    func update(_ f: (inout RevealState) -> Void) { f(&state); apply() }

    func apply() {
        // With "new items: hidden" a mere installed app is denied too, which is harmless.
        let want = restriction(own: Bundle.main.bundleIdentifier!, known: known, denied: denied)
        guard inFlight == nil else { dirty = true; return }
        guard want != held?.1 || renew else { return }
        renew = false
        guard let want else {
            held?.0.perform(sym.invalidate); held = nil
            return log("released")
        }
        guard let (assertion, config) = make(want) else {
            problem = "This macOS version no longer has the menu bar interface \(appName) uses, so nothing can be hidden."
            return
        }
        token += 1
        let t = token
        inFlight = t
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject, @escaping @convention(block) (NSError?) -> Void) -> Void
        unsafeBitCast(assertion.method(for: sym.activate), to: Fn.self)(assertion, sym.activate, config) { err in
            DispatchQueue.main.async { [self] in
                guard inFlight == t else { assertion.perform(sym.invalidate); return }   // answered after the timeout
                inFlight = nil
                if let err { problem = "macOS refused to hide items: \(err.localizedDescription)"; log("activate failed: \(err)") } else {
                    let old = held
                    held = (assertion, want)          // new before old: no flash of the full bar
                    old?.0.perform(sym.invalidate)
                    problem = nil
                    log("active: \(want.bundles.count) apps allowed, denied \(items.map(\.id).filter(denied.contains))")
                }
                if dirty { dirty = false; apply() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [self] in
            guard inFlight == t else { return }
            inFlight = nil; log("activate timed out"); if dirty { dirty = false; apply() }
        }
    }

    private func make(_ r: Restriction) -> (NSObject, AnyObject)? {
        guard dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore", RTLD_NOW) != nil,
              let cfg = NSClassFromString("MBAssessmentModeConfiguration") as? NSObject.Type,
              let asr = NSClassFromString("MBAssessmentModeAssertion") as? NSObject.Type,
              cfg.instancesRespond(to: sym.initCfg), asr.instancesRespond(to: sym.activate), asr.instancesRespond(to: sym.invalidate),
              let raw = (cfg as AnyObject).perform(sym.alloc)?.takeUnretainedValue(),
              let c = raw.perform(sym.initCfg, with: r.system.map { NSNumber(value: $0) } as NSArray, with: r.bundles as NSArray)?.takeRetainedValue()
        else { log("MenuBarClientCore API missing"); return nil }
        return (asr.init(), c)
    }

    var canHide: Bool { make(Restriction(system: [], bundles: [])) != nil }

    /// Displays and wake can leave MenuBarAgent with a stale layout: hand it the same list again. The new one is active
    /// before the old one goes, so the full bar never shows.
    func reset() {
        renew = true; apply()
        for d in [1.0, 3] { DispatchQueue.main.asyncAfter(deadline: .now() + d) { self.refresh() } }
    }
    /// The bar is still moving after a display change: no pictures until it has come to rest.
    private var steadyAt = Date.distantPast
    func unsteady() { steadyAt = Date() + 4 }

    private(set) var clockOpen = false
    private var clockRun = 0
    /// Notification Center refuses to open while a restriction is active, so lift it, then press the clock for the user.
    func clockClicked() {
        guard held != nil, !clockOpen else { return }
        clockOpen = true; clockRun += 1; paused += 1; apply()
        let run = clockRun
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [self] in
            guard let p = items.first(where: { $0.id == systemID(2) })?.parts.first else { return }
            queue.async { AXUIElementPerformAction(p.element, kAXPressAction as CFString) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.watchClock(run, until: Date() + 120) }
    }
    /// Notification Center's panel sits at window layer 23 while open.
    private func watchClock(_ run: Int, until: Date) {
        guard clockOpen, clockRun == run else { return }
        let open = Self.windows().contains { ($0[kCGWindowOwnerName as String] as? String) == "Notification Center" && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
        guard open, Date() < until else { return clockClosed() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.watchClock(run, until: until) }
    }
    func clockClosed() {
        guard clockOpen else { return }
        clockOpen = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.paused -= 1; self.apply() }
    }

    // MARK: Icons

    private var iconFolder: URL { Store.folder.appendingPathComponent("icons-2") }   // "icons" of \(appName) 1.0 could hold a neighbour's picture
    private func loadIcons() {
        try? FileManager.default.removeItem(at: Store.folder.appendingPathComponent("icons"))
        for u in (try? FileManager.default.contentsOfDirectory(at: iconFolder, includingPropertiesForKeys: nil)) ?? [] {
            guard let key = u.deletingPathExtension().lastPathComponent.removingPercentEncoding, let i = NSImage(contentsOf: u) else { continue }
            i.isTemplate = key.hasSuffix("~t")
            icons[key.replacingOccurrences(of: "~t", with: "")] = i
        }
    }
    func captureIcons() async {
        guard Date() > steadyAt else { return }
        let (list, screens, own) = await MainActor.run { (items, ScreenInfo.all, [AppDelegate.shared.ownBox] + Widgets.shared.boxes) }
        let tight = Spacing.current >= 0 && Spacing.current < 4       // icons may touch the edge of their frame then
        func frames() -> [String: CGRect] {
            var o: [String: CGRect] = [:]
            for i in list { for (n, p) in i.parts.enumerated() { let f = axFrame(p.element); if onBar(f, screens) { o["\(i.id)#\(n)"] = f } } }
            return o
        }
        /// One bar per display and Space, all with the same frame. Bars of Spaces out of sight lag behind, so an icon has to
        /// sit fully inside its frame, and look the same in two rounds.
        func round() async -> [String: (image: NSImage, pixels: Data)] {
            let before = frames(), bars = await captureBars().filter { !isFaded($0.1) }
            var o: [String: (image: NSImage, pixels: Data)] = [:]
            for (k, f) in settled(before, frames(), others: own) { for (r, img) in bars { if let icon = cropIcon(f, bar: r, image: img, tight: tight) { o[k] = icon; break } } }
            return o
        }
        let first = await round()
        guard !first.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(300))
        let second = await round()
        guard Date() > steadyAt else { return }
        var found = second.filter { k, v in first[k]?.image.size == v.image.size }.mapValues(\.image)
        // two apps with one picture: at least one is wrong
        for (k, v) in second where second.contains(where: { $0.key != k && $0.key.split(separator: "#")[0] != k.split(separator: "#")[0] && $0.value.pixels == v.pixels }) { found[k] = nil }
        let result = found
        log("icons: \(found.count) taken")
        await MainActor.run { icons.merge(result) { $1 } }
        try? FileManager.default.createDirectory(at: iconFolder, withIntermediateDirectories: true)
        for (k, i) in found {
            let name = k.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-_")))!
            for suffix in ["", "~t"] { try? FileManager.default.removeItem(at: iconFolder.appendingPathComponent(name + suffix + ".png")) }
            if let t = i.tiffRepresentation, let b = NSBitmapImageRep(data: t) {
                b.size = i.size
                try? b.representation(using: .png, properties: [:])?.write(to: iconFolder.appendingPathComponent(name + (i.isTemplate ? "~t" : "") + ".png"))
            }
        }
    }
    func refreshIcons() {
        paused += 1; apply()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
            Task { await captureIcons(); await MainActor.run { self.paused -= 1; self.apply() } }
        }
    }

    func appIcon(_ id: String) -> NSImage {
        if let c = systemCode(id), let s = systemItems.first(where: { $0.code == c }), let i = NSImage(systemSymbolName: s.symbol, accessibilityDescription: s.name) {
            return i.withSymbolConfiguration(.init(pointSize: 14, weight: .medium)) ?? i
        }
        // ponytail: kept until the app quits, so an icon that changes with an update shows after a restart
        if let i = appIcons[id] { return i }
        if let i = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.icon ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map({ NSWorkspace.shared.icon(forFile: $0.path) }) { let s = i.scaled(96); appIcons[id] = s; return s }
        return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!
    }

    func tiles(_ filter: (Section) -> Bool) -> [Tile] {
        let c = Store.shared.c, real = c.barRealIcons
        let rank = Dictionary(c.profile.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return items.filter { filter(c.section($0.id)) }.enumerated()
            .sorted { (rank[$0.element.id] ?? 999, $0.offset) < (rank[$1.element.id] ?? 999, $1.offset) }
            .flatMap { _, i -> [Tile] in
                (i.parts.isEmpty ? [""] : i.parts.map(\.title)).enumerated().map { n, title in
                    let key = "\(i.id)#\(n)"
                    let name = title.isEmpty || title == i.name ? i.name : "\(i.name): \(title)"
                    return Tile(id: key, item: i.id, part: n, name: name, image: (real ? icons[key] : nil) ?? appIcon(i.id))
                }
            }
    }

    // MARK: Opening a hidden item

    private var opening = 0
    /// Put the item back on the bar, press it once it is placed, hide it again when its menu or window is gone.
    func open(_ id: String, part: Int = 0, secondary: Bool = false) {
        opening += 1
        let run = opening, wasHidden = denied.contains(id)
        update { $0.pinned = [id]; $0.solo = false }
        guard trusted else {   // cannot press for the user: leave it out for a while
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if self.opening == run { self.update { $0.pinned = [] } } }
            return
        }
        let screens = ScreenInfo.all
        let pid = items.first { $0.id == id }?.pid ?? 0, axID = systemCode(id).flatMap { c in systemItems.first { $0.code == c }?.axID }
        queue.async { [self] in
            func current() -> Part? {
                let p = axID == nil ? extras(pid: pid) : extras(pid: pid).filter { $0.axID.lowercased().hasPrefix(axID!) }
                return p.indices.contains(part) ? p[part] : p.first
            }
            func placed(_ timeout: Double) -> Part? {
                let end = Date() + timeout
                var last = CGRect.null
                while Date() < end {
                    if let p = current(), onBar(p.frame, screens), p.frame == last { return p } else { last = current()?.frame ?? .null }
                    usleep(60_000)
                }
                return nil
            }
            if wasHidden { usleep(350_000) }   // frames can still show the old spot right after the change
            var target = placed(1.2)
            if target == nil {                  // no room (notch): give it the bar to itself
                DispatchQueue.main.sync { if self.opening == run { self.update { $0.solo = true } } }
                usleep(350_000)
                target = placed(1.5)
            }
            guard let target = target ?? current() else {
                log("open \(id): not found"); return DispatchQueue.main.async { self.finish(run) }
            }
            AXUIElementSetMessagingTimeout(target.element, 0.2)      // the press blocks while a menu tracks
            let menuAction = secondary && axActions(target.element).contains(kAXShowMenuAction)
            let r = AXUIElementPerformAction(target.element, (menuAction ? kAXShowMenuAction : kAXPressAction) as CFString)
            AXUIElementSetMessagingTimeout(target.element, 0)
            log("open \(id)#\(part): placed \(onBar(target.frame, screens)), result \(r.rawValue)")
            guard wasHidden else { return DispatchQueue.main.async { self.finish(run) } }
            var quiet = 0
            let end = Date() + 120
            usleep(700_000)
            while quiet < 3, Date() < end, DispatchQueue.main.sync(execute: { self.opening == run }) {
                quiet = Self.busy(target.element, pid) ? 0 : quiet + 1
                usleep(200_000)
            }
            DispatchQueue.main.async { self.finish(run) }
        }
    }
    private func finish(_ run: Int) { if opening == run { update { $0.pinned = []; $0.solo = false } } }

    /// Its menu is open, or its process shows a floating window (popover, panel).
    static func busy(_ e: AXUIElement, _ pid: pid_t) -> Bool {
        if axKids(e).contains(where: { axText($0, kAXRoleAttribute) == kAXMenuRole && axFrame($0).width > 0 }) { return true }
        return windows().contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ((3..<1000).contains($0[kCGWindowLayer as String] as? Int ?? 0)) && ($0[kCGWindowLayer as String] as? Int) != 24 }
    }
    static func windows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }
    /// Any menu open anywhere (menus live at window layer 101).
    static func menuOpen() -> Bool { windows().contains { ($0[kCGWindowLayer as String] as? Int) == 101 } }
}

struct UncheckedSendableBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }
