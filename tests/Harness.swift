import AppKit
import CoreLocation
import CoreWLAN
import EventKit

// Only compiled by ./build.sh --test. Real clicks and state dumps for live tests, driven by distributed notifications.
enum Harness {
    static func start() {
        DistributedNotificationCenter.default().addObserver(forName: .init("stow.test"), object: nil, queue: .main) { n in
            let a = (n.object as? String ?? "").split(separator: " ").map(String.init)
            guard let out = a.first else { return }
            let r = run(Array(a.dropFirst()))
            try? r.write(toFile: out, atomically: true, encoding: .utf8)
        }
    }
    /// How long the main thread keeps a waiting block waiting: what a person feels as lag.
    static var lag = ""
    static var waits: [Double] = [], probing = false
    static func run(_ a: [String]) -> String {
        func pt() -> CGPoint { CGPoint(x: Double(a[1])!, y: Double(a[2])!) }
        func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left, _ f: CGEventFlags = []) { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b); e?.flags = f; e?.post(tap: .cghidEventTap) }
        switch a.first {
        case "move": post(.mouseMoved, pt())
        case "click", "optclick":
            let f: CGEventFlags = a[0] == "optclick" ? .maskAlternate : []
            post(.mouseMoved, pt()); usleep(50_000); post(.leftMouseDown, pt(), .left, f); usleep(60_000); post(.leftMouseUp, pt(), .left, f)
        case "right": post(.mouseMoved, pt()); usleep(50_000); post(.rightMouseDown, pt(), .right); usleep(60_000); post(.rightMouseUp, pt(), .right)
        case "scroll": post(.mouseMoved, pt()); usleep(50_000); CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(a[3])!, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        case "key":
            for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[1])!, keyDown: d); e?.flags = CGEventFlags(rawValue: a.count > 2 ? UInt64(a[2])! : 0); e?.post(tap: .cghidEventTap) }
        case "dump":
            let e = Engine.shared, s = ScreenInfo.all
            return "state \(e.state) denied \(e.denied.filter { i in e.items.contains { $0.id == i } }) own \(e.ownFrame) icon \(AppDelegate.shared.iconFrame(on: NSScreen.screens[0]) ?? .zero) bar \(BarController.shared.isOpen) \(BarController.shared.frame) cmd \(CommandBar.shared.isOpen) sel \(CommandBar.shared.model.results.prefix(3).map(\.title)) menu \(Engine.menuOpen()) clock \(e.clockOpen) screens \(s)\n"
                + e.items.flatMap { i in i.parts.map { "\(i.id) [\($0.title)|\($0.axID)] \(axFrame($0.element)) onBar \(onBar(axFrame($0.element), s))" } }.joined(separator: "\n") + "\nfront \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "") clips \(Clipboard.shared.clips.count)\nwindows \(Engine.windows().filter { ($0[kCGWindowLayer as String] as? Int ?? 0) != 0 }.map { "\($0[kCGWindowOwnerName as String] ?? "")@\($0[kCGWindowLayer as String] ?? 0)" })"
        case "dragged":   // a real drag of a file: x1 y1 x2 y2, with optional shake
            DispatchQueue.global().async {   // Stow has to stay awake to be a drop target
            post(.mouseMoved, pt()); usleep(80_000); post(.leftMouseDown, pt()); usleep(250_000)
            let to = CGPoint(x: Double(a[3])!, y: Double(a[4])!), from = pt()
            for i in 1...30 { let t = Double(i) / 30; post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)); usleep(12_000) }
            if a.count > 5 { for k in 0..<4 { for i in 0..<8 { post(.leftMouseDragged, CGPoint(x: to.x + (k % 2 == 0 ? 1 : -1) * (Double(i) * 12 - 42), y: to.y)); usleep(10_000) } } }
            usleep(700_000); post(.leftMouseDragged, to); usleep(200_000); post(.leftMouseUp, to)
            }
        case "sweep":   // sweep x0 y0 x1 y1 seconds: pointer zigzag at 120 Hz while the main thread is timed; read with "lag"
            let r = a.dropFirst().compactMap(Double.init)
            waits = []; probing = true
            let cpu0 = clock()
            DispatchQueue.global(qos: .userInteractive).async { while probing { let t = DispatchTime.now(), d = DispatchSemaphore(value: 0); DispatchQueue.main.async { waits.append(Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6); d.signal() }; d.wait(); usleep(4000) } }
            DispatchQueue.global(qos: .userInteractive).async {
                let n = Int(r[4] * 120)
                for i in 0..<n { let k = Double(i) / 120; post(.mouseMoved, CGPoint(x: r[0] + (r[2] - r[0]) * (0.5 + 0.5 * sin(k * 5)), y: r[1] + (r[3] - r[1]) * (0.5 + 0.5 * sin(k * 1.7)))); usleep(8333) }
                probing = false; usleep(20_000)
                DispatchQueue.main.async { let w = waits.sorted(); lag = String(format: "n %d  p50 %.1f  p95 %.1f  p99 %.1f  max %.0f ms  over16ms %d  cpu %.0f%%", w.count, w[w.count / 2], w[w.count * 95 / 100], w[w.count * 99 / 100], w.last!, w.filter { $0 > 16 }.count, Double(clock() - cpu0) / Double(CLOCKS_PER_SEC) / r[4] * 100) }
            }
        case "work":   // work what: times one kind of interaction, 60 steps a second for 3 seconds
            waits = []; probing = true
            let cpu0 = clock(), what = a[1]
            DispatchQueue.global(qos: .userInteractive).async { while probing { let t = DispatchTime.now(), d = DispatchSemaphore(value: 0); DispatchQueue.main.async { waits.append(Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6); d.signal() }; d.wait(); usleep(4000) } }
            let n = NotchController.shared, pages = ["home", "shelf", "items", "tools", "notes"], mouse = NSEvent.mouseLocation, y0 = NSScreen.screens[0].frame.maxY
            for i in 0..<180 { DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) / 60) {
                switch what {
                case "tabs": if i % 20 == 0 { n.go(pages[i / 20 % 5]) }
                case "open": if i % 45 == 0 { n.toggle() }
                case "slider": Store.shared.c.barSpacing = Double(i % 20)
                case "size": Store.shared.c.notchSize = 0.85 + Double(i % 50) / 100
                case "scroll": let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: i / 30 % 2 == 0 ? -30 : 30, wheel2: 0, wheel3: 0); e?.location = CGPoint(x: mouse.x, y: y0 - mouse.y); e?.post(tap: .cghidEventTap)
                default: break
                }
                if i == 179 { probing = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { let w = waits.sorted(); lag = String(format: "n %d  p50 %.1f  p95 %.1f  p99 %.1f  max %.0f ms  over16ms %d  cpu %.0f%%", w.count, w[w.count / 2], w[w.count * 95 / 100], w[w.count * 99 / 100], w.last!, w.filter { $0 > 16 }.count, Double(clock() - cpu0) / Double(CLOCKS_PER_SEC) / 3 * 100) } }
            } }
        case "lag": return lag
        case "shake":   // shake x y sx sy ex ey: picks up what is at x y, shakes it at sx sy, waits 1 s, lets go at ex ey ("shelf": on the new shelf)
            let n = a.dropFirst().compactMap(Double.init), p = CGPoint(x: n[0], y: n[1]), c = CGPoint(x: n[2], y: n[3])
            DispatchQueue.global().async {
                func go(_ f: CGPoint, _ t: CGPoint, _ k: Int) { for i in 1...k { let q = Double(i) / Double(k); post(.leftMouseDragged, CGPoint(x: f.x + (t.x - f.x) * q, y: f.y + (t.y - f.y) * q)); usleep(8000) } }
                post(.mouseMoved, p); usleep(80_000); post(.leftMouseDown, p); usleep(250_000); go(p, c, 25)
                for _ in 0..<4 { go(c, CGPoint(x: c.x + 110, y: c.y), 8); go(CGPoint(x: c.x + 110, y: c.y), c, 8) }
                usleep(1_000_000); let e = n.count > 5 ? CGPoint(x: n[4], y: n[5]) : CGPoint(x: c.x, y: c.y + 20)
                go(c, e, 30); usleep(300_000); post(.leftMouseUp, e)
            }
        case "stall":   // stall open|<page>: the longest main-thread gap in the half second after opening the notch on this page, or going to it
            let n = NotchController.shared; var worst = 0.0, last = DispatchTime.now().uptimeNanoseconds, run = true
            func beat() { let t = DispatchTime.now().uptimeNanoseconds; worst = max(worst, Double(t - last) / 1e6); last = t; if run { DispatchQueue.main.asyncAfter(deadline: .now() + 0.001) { beat() } } }
            beat(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { worst = 0; if a[1] == "open" { n.toggle(); if a.count > 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { worst = 0 } } } else { n.go(a[1]) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run = false; lag = String(format: "%.0f ms", worst) }
        case "path":   // path x y x y …: press at the first point, travel through the rest, let go at the last
            let n = a.dropFirst().compactMap(Double.init), ps = stride(from: 0, to: n.count - 1, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) }
            DispatchQueue.global().async {
                post(.mouseMoved, ps[0]); usleep(80_000); post(.leftMouseDown, ps[0]); usleep(250_000)
                for (f, t) in zip(ps, ps.dropFirst()) { for i in 1...30 { let k = Double(i) / 30; post(.leftMouseDragged, CGPoint(x: f.x + (t.x - f.x) * k, y: f.y + (t.y - f.y) * k)); usleep(12_000) }; usleep(700_000) }
                post(.leftMouseUp, ps.last!)
            }
        case "tiles": Shelves.shared.new(at: NSPoint(x: 1300, y: 700), tiles: true)
        case "notch": NotchController.shared.tab = a[1]; if NotchController.shared.open == nil { NotchController.shared.toggle() }
        case "edit": NotchController.shared.editing.toggle()
        case "pane": SettingsWindow.show(a[1])
        case "act":   // act <id> files…: runs an action on a new shelf
            guard let w = Shelves.shared.new(a.dropFirst(2).map { ShelfItem(file: URL(fileURLWithPath: $0)) }, at: NSPoint(x: 900, y: 900)), let x = ShelfActions.of(a[1]) else { return "no action" }
            ShelfActions.perform(x, w.shelf, w.shelf.s.items, nil)
        case "shelves": return Shelves.shared.all.map { "\($0.shelf.s.title) busy \($0.shelf.busy) msg '\($0.shelf.message)' picked \($0.shelf.picked.count) docked \($0.docked != nil) tucked \($0.ui.tucked) \($0.shelf.s.items.map { $0.file?.path ?? $0.name })" }.joined(separator: "\n") + "\nrecent \(Shelves.shared.recent.map(\.title))"
        case "dock": Shelves.shared.all.last?.toggleDock()
        case "grid": Shelves.shared.all.last?.setGrid(true)
        case "mixed": Shelves.shared.new([ShelfItem(file: URL(fileURLWithPath: a[1])), ShelfItem(text: "a note"), ShelfItem(link: URL(string: "https://example.com")!)], at: NSPoint(x: 1300, y: 900))
        case "closeshelves": Shelves.shared.all.forEach { $0.close() }
        case "menu":
            let sh = Shelves.shared.current, m = ShelfActions.menu(sh, sh.target, NSView())
            func d(_ m: NSMenu, _ p: String) -> String { m.items.map { i in i.isSeparatorItem ? p + "—" : p + i.title + (i.submenu.map { "\n" + d($0, p + "    ") } ?? "") }.joined(separator: "\n") }
            return d(m, "")
        case "cmd": CommandBar.shared.show(a.dropFirst().joined(separator: " ")); return CommandBar.shared.model.results.prefix(12).map { "\($0.group): \($0.title)" }.joined(separator: "\n")
        case "cmdclose": CommandBar.shared.close()
        case "config":   // config key json: for looks and limits
            var o = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(Store.shared.c)) as! [String: Any]
            o[a[1]] = try! JSONSerialization.jsonObject(with: Data(a.dropFirst(2).joined(separator: " ").utf8), options: .fragmentsAllowed)
            Store.shared.c = try! decodeConfig(JSONSerialization.data(withJSONObject: o))
        case "switch": Switch.of(a[1])?.run(); usleep(300_000); return "\(Switch.of(a[1])?.on() ?? false)"
        case "focus": Tools.shared.focus(); case "stop": Tools.shared.cancel()
        case "demo": NowPlaying.shared.demo("Low Tide", "The Harbour Lights", NSImage(contentsOfFile: a[1]))
        case "notchadd": Shelves.shared.notch.s.items = a.dropFirst().map { ShelfItem(file: URL(fileURLWithPath: $0)) }
        case "lyricsfor": Lyrics.allowed = true; Lyrics.shared.load("Bohemian Rhapsody", "Queen", 354)
        case "lyrics": return Lyrics.shared.state + " \(Lyrics.shared.lines.count)"
        case "flash": NotchController.shared.flash(.text("airpods.pro", "AirPods Pro", .primary), seconds: 4)
        case "level": NotchController.shared.flash(.level("speaker.wave.2.fill", 0.6), seconds: 4)
        case "np": let p = NowPlaying.shared; return "\(p.title) | \(p.artist) | \(p.app) | playing \(p.playing) | \(p.position)/\(p.duration) | art \(p.art?.size ?? .zero) | problem \(p.problem)"
        case "shelf": Shelves.shared.new(a.dropFirst().map { ShelfItem(file: URL(fileURLWithPath: $0)) }, at: NSPoint(x: 600, y: 900))
        case "actions":
            let f = a.dropFirst().map { URL(fileURLWithPath: $0) }
            func t(_ n: String, _ g: () throws -> [URL]) -> String { do { return "\(n): \(try g().map { "\($0.lastPathComponent) \((try? FileManager.default.attributesOfItem(atPath: $0.path)[.size]) ?? 0)" })" } catch { return "\(n) FAILED \(error)" } }
            return [t("zip") { try ShelfActions.zip(f) }, t("pdf") { try ShelfActions.pdf(f) }, t("jpeg50") { try f.map { try ShelfActions.render($0, .jpeg, 0.5) } }, t("heic") { try f.map { try ShelfActions.render($0, .heic, 1) } }, "ocr: \((try? ShelfActions.text(in: f[0])) ?? "FAILED")"].joined(separator: "\n")
        case "displays": Engine.shared.unsteady(); Engine.shared.reset()
        case "checks": return Compat.run().map { "\($0.name) \($0.ok)" }.joined(separator: "\n")
        case "icons": Engine.shared.refreshIcons()
        case "sound": return "\(Sound.name) volume \(Sound.volume.map { "\($0)" } ?? "nil") settable \(Sound.settable) muted \(Sound.muted) brightness \(Brightness.available) \(Brightness.display ?? 0)"
        case "notchstate": let n = NotchController.shared; return "open \(n.open.map(String.init) ?? "nil") tab \(n.tab) spots \(n.spots) shelf \(Shelves.shared.notch.s.items.map(\.name))"
        case "mediakey": for st in [0xA, 0xB] { NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: Int(a[1])! << 16 | st << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap) }
        case "set": Store.shared.c.notchKeys = a[1] == "1"; Store.shared.c.shelfFolders = a.count > 2 ? [a[2]] : []
        case "media": NowPlaying.shared.send(.init(rawValue: a[1])!)
        case "facts": return "mic \(micInUse()) camera \(cameraInUse()) vpn \(vpnActive()) wifi '\(CWWiFiClient.shared().interface()?.ssid() ?? "nil")' loc \(CLLocationManager().authorizationStatus.rawValue) cal \(EKEventStore.authorizationStatus(for: .event).rawValue) active \(Triggers.shared.active) profile \(Store.shared.c.profile.name) screens \(NSScreen.screens.map(\.localizedName)) widgets \(Widgets.shared.titles)"
        case "music": shell("osascript -e 'tell application \"Music\" to player state as text' 2>&1") { c, o in log("music: \(c) \(o)") }
        case "hit": return axHit(pt()).map { "\(axText($0, kAXRoleAttribute)) \(axText($0, kAXIdentifierAttribute)) \(axFrame($0))" } ?? "none"
        default: return "?"
        }
        return "ok"
    }
}

extension Widgets { var titles: [String] { live.values.map { "\($0.w.name)=\($0.item.button?.title ?? "")" } } }
