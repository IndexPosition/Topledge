import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate!
    private var status: NSStatusItem!
    private var rehideAt: Date?, hoverSince: Date?, scrollAt = Date.distantPast
    private var previousApp: NSRunningApplication?
    private var screenNames: Set<String> = [], layout = ""
    private var beforeDisplay: String?
    private var loop: Timer?
    private let probe = DispatchQueue(label: "stow.probe")

    func applicationDidFinishLaunching(_ n: Notification) {
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            let a = NSAlert(); a.messageText = "Move \(appName) to Applications"
            a.informativeText = "macOS 27 only keeps menu bar apps visible if they run from the Applications folder. Move \(appName) there and open it again."
            a.runModal(); return NSApp.terminate(nil)
        }
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier!).count > 1 { return NSApp.terminate(nil) }
        mainMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.autosaveName = "stow.main"
        status.button?.target = self; status.button?.action = #selector(iconClicked)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()
        Engine.shared.start(); Styler.shared.start(); Widgets.shared.configure(); Hotkeys.shared.configure(); Clipboard.shared.configure(); Triggers.shared.configure()
        screenNames = Set(NSScreen.screens.map(\.localizedName)); layout = Self.layoutKey
        NSApp.servicesProvider = self
        signal(SIGPIPE, SIG_IGN)            // a helper that went away must not take Stow with it
        NotchController.shared.configure(); Shelves.shared.start(); Compat.start()
        monitors()
        ready = true; if !early.isEmpty { application(NSApp, open: early); early = [] }
        loop = .scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        #if STOW_TEST
        Harness.start()
        #endif
        if !Store.shared.c.welcomed { Store.shared.c.welcomed = true; SettingsWindow.show("home") }
    }
    func applicationWillTerminate(_ n: Notification) { NowPlaying.shared.stop(); Shelves.shared.save(); Store.shared.save() }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { SettingsWindow.show(); return false }
    static func restart() {
        Store.shared.save()
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; open -b \(Bundle.main.bundleIdentifier!)"]
        try? p.run(); NSApp.terminate(nil)
    }
    private func mainMenu() {
        let m = NSMenu(), app = NSMenuItem(), edit = NSMenuItem(), win = NSMenuItem()
        app.submenu = NSMenu(); app.submenu!.addItem(withTitle: "Quit \(appName)", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        edit.submenu = NSMenu(title: "Edit")
        for (t, s, k) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"), ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] { edit.submenu!.addItem(withTitle: t, action: Selector(s), keyEquivalent: k) }
        win.submenu = NSMenu(title: "Window"); win.submenu!.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
        [app, edit, win].forEach(m.addItem); NSApp.mainMenu = m
    }

    // MARK: Reactions

    func configChanged(from old: Config) {
        let c = Store.shared.c
        // sliders change the settings many times a second, so each part only hears about what it uses
        if c.profiles != old.profiles || c.active != old.active || c.menuBar != old.menuBar || c.newItemSection != old.newItemSection || c.swap != old.swap { Engine.shared.apply() }
        if c.icon != old.icon { updateIcon() }
        if c.widgets != old.widgets { Widgets.shared.configure() }
        if c.hotkeys != old.hotkeys { Hotkeys.shared.configure() }
        if c.clipboard != old.clipboard { Clipboard.shared.configure() }
        if c.shelfFolders != old.shelfFolders || c.shelf != old.shelf { Shelves.shared.watch() }
        if c.notch != old.notch || c.notchDisplays != old.notchDisplays || c.notchMedia != old.notchMedia || c.notchKeys != old.notchKeys || c.notchPages != old.notchPages || c.notchSize != old.notchSize || c.shelf != old.shelf || c.menuBar != old.menuBar { NotchController.shared.configure() }
        if c.triggers != old.triggers { Triggers.shared.configure() }
        if c.profile != old.profile { Styler.shared.measure() }
        BarController.shared.reload()
    }
    private var lastBoxes: [CGFloat] = []
    func inventoryChanged() {
        let boxes = Engine.shared.items.flatMap(\.parts).map(\.frame.minX) + [Engine.shared.ownFrame.minX] + Widgets.shared.boxes.map(\.minX)
        if boxes != lastBoxes { lastBoxes = boxes; if Styler.shared.look.shape == "split" { Styler.shared.measure() } }
    }

    // MARK: Showing and hiding

    var revealed: Bool { Engine.shared.state.reveal != .none || BarController.shared.isOpen }
    private var usesBar: Bool {
        switch Store.shared.c.revealIn { case "bar": true; case "menubar": false; default: screenUnderMouse().safeAreaInsets.top > 0 }
    }
    func toggle(_ r: Reveal = .hidden) { revealed ? hide() : reveal(r) }
    func reveal(_ r: Reveal) {
        if usesBar { return BarController.shared.show(always: r == .all) }
        if Store.shared.c.hideAppMenus, let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != getpid() { previousApp = f; NSApp.activate() }
        Engine.shared.update { $0.reveal = r; $0.inline = true }
        rehideAt = Store.shared.c.rehide == "timed" ? Date() + Store.shared.c.rehideAfter : nil
        updateIcon(); settle()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { Task { await Engine.shared.captureIcons() } }
    }
    func hide() {
        BarController.shared.close()
        rehideAt = nil; hoverBlocked = true
        if Engine.shared.state.reveal != .none { Engine.shared.update { $0.reveal = .none; $0.inline = false }; settle() }
        if let p = previousApp { previousApp = nil; if NSApp.isActive { p.activate() } }
        updateIcon()
    }
    private func settle() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { Engine.shared.refresh() } }

    @discardableResult func useProfile(_ id: String) -> Bool {
        guard Store.shared.c.profiles.contains(where: { $0.id == id }) else { return false }
        if Store.shared.c.profile.id != id { Store.shared.c.active = id }
        return true
    }
    @discardableResult func useProfile(named n: String) -> Bool {
        Store.shared.c.profiles.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }.map { useProfile($0.id) } ?? false
    }
    @discardableResult func open(item n: String) -> Bool {
        guard let i = Engine.shared.items.first(where: { $0.id == n || $0.name.caseInsensitiveCompare(n) == .orderedSame }) else { return false }
        Engine.shared.open(i.id); return true
    }
    func perform(_ a: String) {
        switch a {
        case "toggle": toggle()
        case "toggleAll": toggle(.all)
        case "bar": BarController.shared.toggle()
        case "command": CommandBar.shared.toggle()
        case "settings": SettingsWindow.show()
        case "notch": NotchController.shared.toggle()
        case "shelf": Shelves.shared.new()
        case "shelfClipboard": Shelves.shared.fromClipboard()
        case "shelfScreenshot": Shelves.shared.screenshot()
        default:
            if a.hasPrefix("switch:") { Switch.of(String(a.dropFirst(7)))?.run() }
            if a.hasPrefix("profile:") { useProfile(String(a.dropFirst(8))) }
            if a.hasPrefix("item:") { Engine.shared.open(String(a.dropFirst(5))) }
        }
    }
    /// Any web page can open these links, so they only reach harmless actions. Pressing an item is not one of them (some
    /// act on a plain click): that takes AppleScript, where macOS asks the user first.
    private var ready = false, early: [URL] = []
    func application(_ a: NSApplication, open urls: [URL]) {
        guard ready else { early += urls; return }         // macOS delivers these before the launch is finished
        let files = urls.filter(\.isFileURL)            // opened with this app, or dropped on its icon
        if !files.isEmpty { Shelves.shared.receive(files.map { ShelfItem(file: $0) }) }
        for u in urls where !u.isFileURL {
            let arg = u.path.removingPercentEncoding.map { String($0.dropFirst()) } ?? ""
            switch u.host() {
            case "toggle": toggle()
            case "show": reveal(.hidden)
            case "show-all": reveal(.all)
            case "hide": hide()
            case "bar": BarController.shared.toggle()
            case "search": CommandBar.shared.show()       // no text from outside: Return runs the first result
            case "settings": SettingsWindow.show(arg.isEmpty ? nil : arg)
            case "profile": useProfile(named: arg)
            case "notch": NotchController.shared.toggle()
            case "shelf": if !Shelves.shared.hasEmptyOpen { Shelves.shared.new() }
            default: log("unknown link \(u.host() ?? "")")
            }
        }
    }

    /// Right-click › Services › Add to Shelf, in any app.
    @objc func addToShelf(_ p: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) { Drops.read(p) { Shelves.shared.receive($0) } }

    // MARK: Icon

    func updateIcon() {
        guard let b = status?.button else { return }
        let base = Store.shared.c.icon
        let name = revealed && NSImage(systemSymbolName: base + ".fill", accessibilityDescription: nil) != nil ? base + ".fill" : base
        b.image = NSImage(systemSymbolName: name, accessibilityDescription: "\(appName)")
        b.toolTip = "\(appName): click to show hidden items, ⌥-click for all, right-click for options"
    }
    /// The status item's place, in AppKit coordinates. Without Accessibility the proxy window still reports it.
    func iconFrame(on s: NSScreen) -> NSRect? {
        guard let f = status?.button?.window?.frame, f.width > 1 else { return nil }
        if s.frame.intersects(f) { return f }
        // every display shows the same items, right aligned
        guard let own = NSScreen.screens.first(where: { $0.frame.intersects(f) }) else { return nil }
        return NSRect(x: s.frame.maxX - (own.frame.maxX - f.minX), y: s.frame.maxY - f.height, width: f.width, height: f.height)
    }
    /// The same in Accessibility coordinates. (Our own AX frame is wrong on macOS 27: it reports the item as parked.)
    var ownBox: CGRect { box(status) }
    func box(_ i: NSStatusItem) -> CGRect {
        guard let f = i.button?.window?.frame, f.width > 1 else { return .zero }
        return CGRect(x: f.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - f.maxY, width: f.width, height: f.height)
    }
    @objc private func iconClicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { return showMenu() }
        // The global monitor sees this click first and may just have closed the bar.
        if Date().timeIntervalSince(BarController.shared.closedAt) < 0.5 { return }
        guard Store.shared.c.menuBar else { return Store.shared.c.notch ? NotchController.shared.toggle() : showMenu() }
        toggle(e?.modifierFlags.contains(.option) == true ? .all : .hidden)
    }
    private func showMenu() {
        let m = NSMenu()
        func add(_ t: String, _ f: @escaping () -> Void, on: Bool = false) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: #selector(runBlock(_:)), keyEquivalent: ""); i.target = self; i.representedObject = f; i.state = on ? .on : .off; return i
        }
        if Store.shared.c.menuBar { m.addItem(add(revealed ? "Hide Items" : "Show Hidden Items") { self.toggle() }); m.addItem(add("Show All Items") { self.reveal(.all) }) }
        m.addItem(add("Command Bar…") { CommandBar.shared.show() })
        m.addItem(.separator())
        if Store.shared.c.shelf {
            m.addItem(add("New Shelf") { Shelves.shared.new() })
            m.addItem(add("New Shelf from Clipboard") { Shelves.shared.fromClipboard() })
            m.addItem(add("Screenshot to Shelf") { Shelves.shared.screenshot() })
            if !Shelves.shared.recent.isEmpty {
                let r = NSMenuItem(title: "Recent Shelves", action: nil, keyEquivalent: ""); r.submenu = NSMenu()
                Shelves.shared.recent.forEach { s in r.submenu!.addItem(add(s.title) { Shelves.shared.reopen(s) }) }
                m.addItem(r)
            }
        }
        if Store.shared.c.notch { m.addItem(add("Open Notch") { NotchController.shared.toggle() }) }
        m.addItem(.separator())
        let c = Store.shared.c
        if c.profiles.count > 1 {
            let p = NSMenuItem(title: "Profile", action: nil, keyEquivalent: ""); p.submenu = NSMenu()
            c.profiles.forEach { x in p.submenu!.addItem(add(x.name, { self.useProfile(x.id) }, on: x.id == c.profile.id)) }
            m.addItem(p)
        }
        m.addItem(add("Settings…") { SettingsWindow.show() })
        m.addItem(.separator())
        m.addItem(add("Quit \(appName)") { NSApp.terminate(nil) })
        status.menu = m; status.button?.performClick(nil); status.menu = nil
    }
    @objc private func runBlock(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }

    // MARK: Mouse

    private func monitors() {
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in self?.clicked(e) }
        NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            if CommandBar.shared.isOpen, !NSMouseInRect(NSEvent.mouseLocation, CommandBar.shared.frame, false) { CommandBar.shared.close() }
            return e
        }
        NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] e in self?.scrolled(e) }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if Store.shared.c.rehide == "focus", a?.processIdentifier != getpid(), Engine.shared.state.reveal != .none { self?.hide() }
            Triggers.shared.check()
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in Engine.shared.reset() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.screensChanged() }
        DistributedNotificationCenter.default().addObserver(forName: .init("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { Styler.shared.measure() }
        }
    }
    private static var layoutKey: String { NSScreen.screens.map { "\($0.localizedName) \($0.frame) \($0.backingScaleFactor) \($0.safeAreaInsets.top)" }.joined(separator: "|") }
    private var settleRun: DispatchWorkItem?
    /// Plugging in one display sends several of these within a few seconds, and moving the Dock sends one too.
    private func screensChanged() {
        guard Self.layoutKey != layout else { return }
        layout = Self.layoutKey
        BarController.shared.close(); Engine.shared.unsteady(); NotchController.shared.configure()
        settleRun?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.screensSettled() }
        settleRun = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: w)
    }
    private func screensSettled() {
        log("displays: \(layout)")
        let now = Set(NSScreen.screens.map(\.localizedName)), new = now.subtracting(screenNames), c = Store.shared.c
        screenNames = now
        if let p = c.profiles.first(where: { new.contains($0.display) }) {
            if p.id != c.profile.id { beforeDisplay = c.profile.id; useProfile(p.id) }
        } else if let b = beforeDisplay, !c.profile.display.isEmpty, !now.contains(c.profile.display) {
            beforeDisplay = nil; useProfile(b)      // its display is gone: back to the profile from before
        }
        NotchController.shared.configure(); Shelves.shared.keepOnScreen()
        Engine.shared.reset(); Styler.shared.measure(); Triggers.shared.check()
    }

    private func inBar(_ p: CGPoint) -> Bool { ScreenInfo.all.contains { $0.barContains(p) } }
    /// Is this spot free of menus and items? Answered off the main thread by Accessibility; false when unknown.
    private func ifEmpty(_ p: CGPoint, _ then: @escaping () -> Void) {
        guard Engine.shared.trusted else { return }
        if let own = status.button?.window?.frame, own.minX - 4 <= p.x, p.x <= own.maxX + 4 { return }
        let notches = ScreenInfo.all.filter { $0.barContains(p) }.compactMap(\.notch)
        if notchTakes(p, notches) { return }
        probe.async {
            // small gaps between icons also report the bar itself, so look at both sides too
            let empty = notches.contains { $0.contains(p.x) } || [0.0, -20, 20].allSatisfy { dx in
                axHit(CGPoint(x: p.x + dx, y: p.y)).map { ["AXMenuBar", "AXWindow", "AXApplication"].contains(axText($0, kAXRoleAttribute)) } ?? true
            }
            if empty { DispatchQueue.main.async(execute: then) }
        }
    }
    /// The space behind the camera belongs to the notch panel while that is on.
    private func notchTakes(_ p: CGPoint, _ notches: [ClosedRange<CGFloat>]) -> Bool { Store.shared.c.notch && Store.shared.c.notchHover && notches.contains { $0.contains(p.x) } }
    private func clicked(_ e: NSEvent) {
        let p = mousePoint(), bar = inBar(p)
        if CommandBar.shared.isOpen { CommandBar.shared.close() }
        let wasOpen = BarController.shared.isOpen
        if wasOpen, !NSMouseInRect(NSEvent.mouseLocation, BarController.shared.frame, false) { BarController.shared.close() }
        let eng = Engine.shared
        guard bar else {
            if Store.shared.c.rehide == "smart", eng.state.reveal != .none {
                // a click inside the menu of a shown item is not "elsewhere"
                if !Engine.menuOpen() { hide() } else { rehideAt = Date() + 1 }
            }
            return
        }
        guard e.type == .leftMouseDown, !e.modifierFlags.contains(.command) else { return }
        if let clock = eng.items.first(where: { $0.id == systemID(2) })?.parts.first?.frame, clock.insetBy(dx: -4, dy: -10).contains(p) { return eng.clockClicked() }
        if Store.shared.c.menuBar, Store.shared.c.clickEmpty, !wasOpen { ifEmpty(p) { self.toggle(e.modifierFlags.contains(.option) ? .all : .hidden) } }
    }
    private func scrolled(_ e: NSEvent) {
        guard Store.shared.c.menuBar, Store.shared.c.scroll, inBar(mousePoint()), Date().timeIntervalSince(scrollAt) > 0.6 else { return }
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        guard abs(d) > 3 else { return }
        scrollAt = Date()
        d > 0 ? (revealed ? () : reveal(.hidden)) : hide()
    }
    private var hoverOpened = false
    private var hoverBlocked = false       // hidden on purpose: wait until the pointer has left the bar
    private func tick() {
        let c = Store.shared.c
        guard c.menuBar && c.hover || rehideAt != nil else { return }
        let p = mousePoint(), bar = inBar(p)
        if let r = rehideAt, Date() > r {
            // never pull items away under the pointer or while a menu is open
            if bar || Engine.menuOpen() { rehideAt = Date() + 1 } else { hide() }
        }
        guard c.menuBar, c.hover else { return }
        let overBar = BarController.shared.isOpen && NSMouseInRect(NSEvent.mouseLocation, BarController.shared.frame.insetBy(dx: -12, dy: -12), false)
        if !bar { hoverBlocked = false }
        if bar, !revealed, !hoverBlocked {
            let since = hoverSince ?? Date(); hoverSince = since
            if Date().timeIntervalSince(since) >= c.hoverDelay { hoverSince = .distantFuture; ifEmpty(p) { if !self.revealed { self.hoverOpened = true; self.reveal(.hidden) } } }
            if since == .distantFuture, Int(p.x) != lastHoverX { hoverSince = nil }   // moved to another spot: try again
            lastHoverX = Int(p.x)
        } else if !bar { hoverSince = nil }
        if hoverOpened, revealed, !bar, !overBar, !Engine.menuOpen() {
            leftAt = leftAt ?? Date()
            if Date().timeIntervalSince(leftAt!) > 0.6, c.rehide != "never" { hoverOpened = false; leftAt = nil; hide() }
        } else { leftAt = nil; if !revealed { hoverOpened = false } }
    }
    private var lastHoverX = 0, leftAt: Date?
}

// MARK: AppleScript (Resources/Stow.sdef)

@objc(StowScriptCommand) final class StowScriptCommand: NSScriptCommand {
    override func performDefaultImplementation() -> Any? {
        let a = directParameter as? String ?? "", d = AppDelegate.shared!
        var ok = true
        switch commandDescription.commandName {
        case "show hidden items": d.reveal(.hidden)
        case "show all items": d.reveal(.all)
        case "hide items": d.hide()
        case "search items": CommandBar.shared.show(a)
        case "use profile": ok = d.useProfile(named: a)
        case "open item": ok = d.open(item: a)
        case "add to shelf":
            let l = directParameter as? [Any] ?? directParameter.map { [$0] } ?? []
            let items = l.compactMap { x -> ShelfItem? in if let u = x as? URL { return ShelfItem(file: u) }; guard let s = x as? String else { return nil }; return s.hasPrefix("/") && FileManager.default.fileExists(atPath: s) ? ShelfItem(file: URL(fileURLWithPath: s)) : ShelfItem(text: s) }
            ok = !items.isEmpty; if ok { Shelves.shared.receive(items) }
        case "start timer": if let m = Double(a), m > 0, m <= 1440 { Tools.shared.countdown(m) } else { ok = false }
        case "list items": return Engine.shared.items.map(\.name)
        case "list profiles": return Store.shared.c.profiles.map(\.name)
        default: ok = false
        }
        if !ok { scriptErrorNumber = -1728; scriptErrorString = "\(appName) has nothing named “\(a)”." }
        return nil
    }
}

@main enum Main {
    static func main() {
        let d = AppDelegate()
        AppDelegate.shared = d
        NSApplication.shared.delegate = d
        NSApp.setActivationPolicy(.accessory)
        NSApp.run()
    }
}
