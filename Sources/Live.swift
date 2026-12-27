import AppKit
import Carbon.HIToolbox
import CoreAudio
import CoreLocation
import CoreMediaIO
import CoreWLAN
import EventKit
import IOKit.ps
import SwiftUI

// MARK: Shell

/// Runs off the main thread with a time limit; answers on main with (exit code, trimmed output).
func shell(_ cmd: String, arguments: [String] = [], timeout: Double = 15, _ done: @escaping (Int32, String) -> Void = { _, _ in }) {
    DispatchQueue.global(qos: .utility).async {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", cmd, "stow"] + arguments
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return DispatchQueue.main.async { done(-1, "") } }
        let kill = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit(); kill.cancel()
        let s = String(decoding: d.prefix(20_000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.main.async { done(p.terminationStatus, s) }
    }
}

// MARK: Readings

func batteryFacts() -> (percent: Int, onBattery: Bool, charging: Bool)? {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for s in list {
        guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              let cur = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
        return (cur * 100 / max, d[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue, d[kIOPSIsChargingKey] as? Bool ?? false)
    }
    return nil
}

func micInUse() -> Bool {
    func get(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ v: inout UInt32) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), n = UInt32(4)
        return AudioObjectGetPropertyData(id, &a, 0, nil, &n, &v) == noErr
    }
    var dev = AudioObjectID(0), on: UInt32 = 0
    return get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice, &dev) && get(dev, kAudioDevicePropertyDeviceIsRunningSomewhere, &on) && on != 0
}

func cameraInUse() -> Bool {
    var a = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    var n: UInt32 = 0, used: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, &n) == 0, n > 0 else { return false }
    var ids = [CMIOObjectID](repeating: 0, count: Int(n) / MemoryLayout<CMIOObjectID>.size)
    guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &a, 0, nil, n, &used, &ids) == 0 else { return false }
    a.mSelector = CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
    return ids.contains { id in
        var on: UInt32 = 0
        return CMIOObjectGetPropertyData(id, &a, 0, nil, 4, &used, &on) == 0 && on != 0
    }
}

func vpnActive() -> Bool {
    // Interfaces with their own proxy scope are the ones carrying traffic; idle utun devices do not show up here.
    let d = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
    return hasTunnel((d?["__SCOPED__"] as? [String: Any] ?? [:]).keys.map { $0 })
}

final class Meters {
    static let shared = Meters()
    private var cpuLast: (UInt64, UInt64)?, netLast: (Date, UInt64, UInt64)?
    private var cpuVal = 0, net = (0.0, 0.0), cpuAt = Date.distantPast

    func cpu() -> Int {   // shared by all widgets: sampled at most once a second
        guard Date().timeIntervalSince(cpuAt) > 0.9 else { return cpuVal }
        cpuAt = Date()
        var i = host_cpu_load_info(), n = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        let r = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &n) } }
        guard r == KERN_SUCCESS else { return cpuVal }
        let t = i.cpu_ticks, busy = UInt64(t.0) + UInt64(t.1) + UInt64(t.3), all = busy + UInt64(t.2)
        if let l = cpuLast, all > l.1, busy >= l.0 { cpuVal = Int((busy - l.0) * 100 / (all - l.1)) }
        cpuLast = (busy, all)
        return cpuVal
    }
    func ram() -> Int {
        var v = vm_statistics64(), n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        let r = withUnsafeMutablePointer(to: &v) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &n) } }
        guard r == KERN_SUCCESS else { return 0 }
        // Activity Monitor's "Memory Used": app memory + wired + compressed
        let app = UInt64(v.internal_page_count) - min(UInt64(v.internal_page_count), UInt64(v.purgeable_count))
        return Int((app + UInt64(v.wire_count) + UInt64(v.compressor_page_count)) * UInt64(getpagesize()) * 100 / ProcessInfo.processInfo.physicalMemory)
    }
    /// What macOS itself thinks: 1 fine, 2 tight, 4 short of memory.
    func pressure() -> Int32 { var v: Int32 = 1, n = MemoryLayout<Int32>.size; sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &n, nil, 0); return v }
    func gpu() -> Int? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            if let d = IORegistryEntryCreateCFProperty(s, "PerformanceStatistics" as CFString, nil, 0)?.takeRetainedValue() as? [String: Any], let u = d["Device Utilization %"] as? Int { return u }
        }
        return nil
    }
    func network() -> (Double, Double) {
        if let l = netLast, Date().timeIntervalSince(l.0) < 0.9 { return net }
        var p: UnsafeMutablePointer<ifaddrs>?, rx: UInt64 = 0, tx: UInt64 = 0
        guard getifaddrs(&p) == 0 else { return net }
        defer { freeifaddrs(p) }
        var c = p
        while let i = c {
            if i.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), String(cString: i.pointee.ifa_name).hasPrefix("en"), let d = i.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                rx += UInt64(d.pointee.ifi_ibytes); tx += UInt64(d.pointee.ifi_obytes)
            }
            c = i.pointee.ifa_next
        }
        let now = Date()
        // the kernel counters are 32 bit: a smaller value means a wrap, skip that sample
        if let l = netLast, rx >= l.1, tx >= l.2 { let s = now.timeIntervalSince(l.0); net = (Double(rx - l.1) / s, Double(tx - l.2) / s) }
        netLast = (now, rx, tx)
        return net
    }
}
func rate(_ b: Double) -> String { b < 1e6 ? "\(Int(b / 1e3)) KB/s" : String(format: "%.1f MB/s", b / 1e6) }

// MARK: Widgets

final class Widgets {
    static let shared = Widgets()
    private(set) var live: [String: (item: NSStatusItem, w: Widget, timer: Timer?)] = [:]
    private let events = EKEventStore()
    var boxes: [CGRect] { live.values.map { AppDelegate.shared.box($0.item) } }

    func configure() {
        let want = Store.shared.c.widgets.filter(\.enabled)
        for (id, l) in live where !want.contains(where: { $0.id == id }) { l.timer?.invalidate(); NSStatusBar.system.removeStatusItem(l.item); live[id] = nil }
        for w in want {
            if live[w.id]?.w == w { continue }
            live[w.id]?.timer?.invalidate()
            let item = live[w.id]?.item ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "stow.widget.\(w.id)"
            item.length = w.source == "spacer" ? max(1, w.width) : NSStatusItem.variableLength
            item.button?.target = self; item.button?.action = #selector(clicked(_:)); item.button?.identifier = .init(w.id)
            item.button?.toolTip = w.name; item.button?.setAccessibilityLabel(w.name)
            item.button?.image = w.symbol.isEmpty || w.source == "spacer" ? nil : NSImage(systemSymbolName: w.symbol, accessibilityDescription: w.name)
            item.button?.imagePosition = w.source == "symbol" ? .imageOnly : .imageLeading
            let still = ["text", "symbol", "spacer"].contains(w.source)
            let t = still ? nil : Timer.scheduledTimer(withTimeInterval: max(1, w.interval), repeats: true) { [weak self] _ in self?.tick(w) }
            live[w.id] = (item, w, t)
            tick(w)
        }
    }
    private func set(_ w: Widget, _ s: String) {
        guard let b = live[w.id]?.item.button else { return }
        let t = [w.source == "text" || w.source == "date" ? "" : w.text, s].filter { !$0.isEmpty }.joined(separator: " ")
        let title = t.count > 60 ? t.prefix(59) + "…" : t
        // never leave an invisible item: it could not be clicked or found
        b.attributedTitle = NSAttributedString(string: title.isEmpty && b.image == nil && w.source != "spacer" ? "–" : String(title),
                                               attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)])
    }
    private func tick(_ w: Widget) {
        let m = Meters.shared
        switch w.source {
        case "text": set(w, w.text)
        case "cpu": set(w, "\(m.cpu())%")
        case "ram": set(w, "\(m.ram())%")
        case "gpu": set(w, m.gpu().map { "\($0)%" } ?? "n/a")
        case "netDown": set(w, rate(m.network().0))
        case "netUp": set(w, rate(m.network().1))
        case "battery": set(w, batteryFacts().map { "\($0.percent)%" } ?? "n/a")
        case "disk":
            let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
            set(w, v.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "n/a")
        case "date":
            let f = DateFormatter(); f.dateFormat = w.text.isEmpty ? "EEE d MMM HH:mm" : w.text
            set(w, f.string(from: Date()))
        case "uptime":
            let s = Int(ProcessInfo.processInfo.systemUptime)
            set(w, s >= 86400 ? "\(s / 86400)d \(s % 86400 / 3600)h" : "\(s / 3600)h \(s % 3600 / 60)m")
        case "script": shell(w.script, timeout: max(5, w.interval)) { [weak self] code, out in self?.set(w, code == 0 ? out.components(separatedBy: .newlines)[0] : "error") }
        case "nowPlaying": nowPlaying(w)
        case "calendar": calendar(w)
        default: set(w, "")
        }
    }
    private func nowPlaying(_ w: Widget) {
        let run = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        guard let app = [("com.spotify.client", "Spotify"), ("com.apple.Music", "Music")].first(where: { run.contains($0.0) })?.1 else { return set(w, "") }
        shell("osascript -e 'tell application \"\(app)\" to if player state is playing then return (name of current track) & \" – \" & (artist of current track)'") { [weak self] code, o in self?.set(w, code == 0 ? o : "No access") }   // refused in Privacy & Security › Automation
    }
    private func calendar(_ w: Widget) {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            events.requestFullAccessToEvents { [weak self] ok, _ in DispatchQueue.main.async { ok ? self?.calendar(w) : self?.set(w, "No calendar access") } }
            return
        }
        let now = Date()
        let next = events.events(matching: events.predicateForEvents(withStart: now, end: now + 86400, calendars: nil)).filter { !$0.isAllDay && $0.startDate > now }.min { $0.startDate < $1.startDate }
        guard let e = next else { return set(w, "No events") }
        let min = Int(e.startDate.timeIntervalSince(now) / 60) + 1
        set(w, "\((e.title ?? "Event").prefix(24)) in \(min < 60 ? "\(min)m" : "\(min / 60)h \(min % 60)m")")
    }
    @objc private func clicked(_ b: NSStatusBarButton) {
        guard let w = live[b.identifier?.rawValue ?? ""]?.w else { return }
        let v = w.actionValue
        switch w.action {
        case "open": if let u = URL(string: v), u.scheme != nil { NSWorkspace.shared.open(u) } else { NSWorkspace.shared.open(URL(fileURLWithPath: (v as NSString).expandingTildeInPath)) }
        case "script": shell(v, timeout: 60) { c, _ in if c != 0 { NSSound.beep(); log("widget \(w.name): script exited \(c)") } }
        case "shortcut":
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); p.arguments = ["run", v]
            do { try p.run() } catch { NSSound.beep() }
        case "toggle": AppDelegate.shared.toggle()
        case "command": CommandBar.shared.toggle()
        case "profile": if !AppDelegate.shared.useProfile(named: v) { NSSound.beep() }
        default: break
        }
    }
}

// MARK: Triggers

final class Triggers: NSObject, CLLocationManagerDelegate {
    static let shared = Triggers()
    private var timer: Timer?, scripts: [String: Bool] = [:], scriptAt: [String: Date] = [:]
    private(set) var active: Set<String> = []
    private var before: String?             // profile to go back to
    private lazy var location: CLLocationManager = { let l = CLLocationManager(); l.delegate = self; return l }()

    func configure() {
        let on = Store.shared.c.triggers.filter(\.enabled)
        timer?.invalidate(); timer = nil
        if on.contains(where: { $0.conditions.contains { $0.kind == "wifi" } }), location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        if !on.isEmpty { timer = .scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() } }
        check()
    }
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) { check() }

    private func facts(_ kinds: Set<String>) -> Facts {
        var f = Facts()
        if let b = batteryFacts() { f.battery = b.percent; f.onBattery = b.onBattery; f.charging = b.charging }
        func names(_ a: NSRunningApplication) -> [String] { [a.bundleIdentifier, a.localizedName].compactMap { $0?.lowercased() } }
        f.running = Set(NSWorkspace.shared.runningApplications.flatMap(names))
        f.frontmost = Set(NSWorkspace.shared.frontmostApplication.map(names) ?? [])
        if kinds.contains("wifi") { f.wifi = CWWiFiClient.shared().interface()?.ssid() ?? "" }
        if kinds.contains("vpn") { f.vpn = vpnActive() }
        if kinds.contains("mic") { f.mic = micInUse() }
        if kinds.contains("camera") { f.camera = cameraInUse() }
        f.external = NSScreen.screens.contains { CGDisplayIsBuiltin($0.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? 0) == 0 }
        let d = Calendar.current.dateComponents([.hour, .minute, .weekday], from: Date())
        f.minutes = d.hour! * 60 + d.minute!
        f.weekday = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][d.weekday! - 1]
        f.changed = Set(Engine.shared.titleChanged.filter { Date().timeIntervalSince($0.value) < 30 }.keys)
        f.scripts = scripts
        return f
    }
    func check() {
        let c = Store.shared.c, on = c.triggers.filter(\.enabled)
        let conds = on.flatMap(\.conditions)
        for s in conds where s.kind == "script" && !s.value.isEmpty && Date().timeIntervalSince(scriptAt[s.value] ?? .distantPast) > 15 {
            scriptAt[s.value] = Date()
            shell(s.value, timeout: 10) { [weak self] code, _ in self?.scripts[s.value] = code == 0 }
        }
        let f = on.isEmpty ? Facts() : facts(Set(conds.map(\.kind)))
        let hit = on.filter { isActive($0, f) }, ids = Set(hit.map(\.id)), new = hit.filter { !active.contains($0.id) }
        let show = Set(hit.flatMap(\.showItems))
        if show != Engine.shared.state.forced { Engine.shared.update { $0.forced = show } }
        guard ids != active else { return }
        log("triggers active: \(hit.map(\.name))")
        active = ids
        if new.contains(where: \.reveal) { AppDelegate.shared.reveal(.hidden) }
        // Last active trigger with a profile wins; when none is left, go back.
        if let p = hit.last(where: { t in c.profiles.contains { $0.id == t.profile } })?.profile {
            if before == nil { before = c.profile.id }
            AppDelegate.shared.useProfile(p)
        } else if let b = before { before = nil; AppDelegate.shared.useProfile(b) }
    }
}

// MARK: Global hotkeys

final class Hotkeys {
    static let shared = Hotkeys()
    private var refs: [EventHotKeyRef] = [], actions: [UInt32: String] = [:], installed = false
    private(set) var failed: Set<String> = []

    func configure(paused: Bool = false) {
        refs.forEach { UnregisterEventHotKey($0) }
        refs = []; actions = [:]; failed = []
        guard !paused else { return }
        if !installed {
            installed = true
            var t = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                DispatchQueue.main.async { if let a = Hotkeys.shared.actions[id.id] { AppDelegate.shared.perform(a) } }
                return noErr
            }, 1, &t, nil, nil)
        }
        for (n, (action, k)) in Store.shared.c.hotkeys.sorted(by: { $0.key < $1.key }).enumerated() {
            var r: EventHotKeyRef?
            let s = RegisterEventHotKey(k.code, k.mods, EventHotKeyID(signature: 0x53544F57, id: UInt32(n + 1)), GetApplicationEventTarget(), 0, &r)
            if s == noErr, let r { refs.append(r); actions[UInt32(n + 1)] = action } else { failed.insert(action); log("hotkey \(k.label) for \(action) refused: \(s)") }
        }
    }
}

struct HotkeyField: View {
    let action: String
    @ObservedObject var store = Store.shared
    @State private var monitor: Any?
    var body: some View {
        HStack(spacing: 4) {
            Button(monitor != nil ? "Type shortcut…" : store.c.hotkeys[action]?.label ?? "Record") { monitor == nil ? start() : stop() }.frame(minWidth: 110)
            if store.c.hotkeys[action] != nil {
                Button { store.c.hotkeys[action] = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear shortcut")
            }
            if Hotkeys.shared.failed.contains(action) { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("Another app already uses this shortcut") }
        }.onDisappear(perform: stop)
    }
    private func start() {
        Hotkeys.shared.configure(paused: true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }
            let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
            let fkey = (96...122).contains(e.keyCode)
            guard fkey || !f.isDisjoint(with: [.command, .option, .control]) else { NSSound.beep(); return nil }
            var m: UInt32 = 0, l = ""
            for (flag, bit, s) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where f.contains(flag) { m |= UInt32(bit); l += s }
            let names: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
            store.c.hotkeys[action] = KeyCombo(code: UInt32(e.keyCode), mods: m, label: l + (names[e.keyCode] ?? e.charactersIgnoringModifiers?.uppercased() ?? "?"))
            stop(); return nil
        }
    }
    private func stop() {
        guard let m = monitor else { return }
        NSEvent.removeMonitor(m); monitor = nil
        DispatchQueue.main.async { Hotkeys.shared.configure() }
    }
}
