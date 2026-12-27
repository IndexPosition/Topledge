import AppKit
import CoreAudio
import IOKit.ps
import IOKit.pwr_mgt
import SwiftUI

// MARK: Now playing, from any app (Resources/media.m)

final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()
    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var app = ""
    @Published private(set) var playing = false
    @Published private(set) var duration = 0.0
    @Published private(set) var art: NSImage? { didSet { tint = art.flatMap(Self.color) ?? .white } }
    @Published private(set) var tint = Color.white       // from the artwork, light enough for black
    @Published private(set) var problem = false
    private var elapsed = 0.0, at = Date(), artID = ""
    private var process: Process?, input: FileHandle?, buffer = Data(), retries = 0
    static let library = Bundle.main.bundlePath + "/Contents/Frameworks/media.dylib"
    private static let loader = """
    require DynaLoader; my $l = DynaLoader::dl_load_file($ARGV[0], 0) or exit 3; my $s = DynaLoader::dl_find_symbol($l, "stow_media") or exit 3; \
    DynaLoader::dl_install_xsub("main::go", $s); main::go();
    """
    var position: Double { min(duration > 0 ? duration : .infinity, max(0, elapsed + (playing ? Date().timeIntervalSince(at) : 0))) }

    func configure(_ on: Bool) { on ? start() : stop() }
    private func start() {
        guard process == nil else { return }
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl"); p.arguments = ["-e", Self.loader, Self.library]
        p.standardOutput = out; p.standardInput = inp; p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { DispatchQueue.main.async { if self.process === p { self.received(d) } } }
        }
        p.terminationHandler = { [weak self] q in DispatchQueue.main.async { self?.ended(q) } }
        do { try p.run(); process = p; input = inp.fileHandleForWriting; buffer = Data() } catch { problem = true; log("media helper: \(error.localizedDescription)") }
    }
    func stop() {
        guard let p = process else { return }
        process = nil; try? input?.close(); input = nil; p.terminate()
        title = ""; artist = ""; playing = false; art = nil; artID = ""
    }
    private func ended(_ p: Process) {
        guard process === p else { return }
        process = nil; input = nil; playing = false; retries += 1
        log("media helper ended: \(p.terminationStatus)")
        if retries < 4 { DispatchQueue.main.asyncAfter(deadline: .now() + 5) { NotchController.shared.configure() } } else { problem = true }
    }
    private func received(_ d: Data) {
        buffer.append(d)
        while let i = buffer.firstIndex(of: 10) {
            let line = buffer[buffer.startIndex..<i]
            if let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(o) }
            buffer = Data(buffer[(i + 1)...])
        }
        if buffer.count > 30_000_000 { buffer = Data() }
    }
    private func apply(_ o: [String: Any]) {
        if o["error"] != nil { problem = true; return }
        problem = false; retries = 0
        func set<T: Equatable>(_ k: ReferenceWritableKeyPath<NowPlaying, T>, _ v: T) { if self[keyPath: k] != v { self[keyPath: k] = v } }
        set(\.title, o["title"] as? String ?? ""); set(\.artist, o["artist"] as? String ?? ""); set(\.app, o["app"] as? String ?? "")
        set(\.duration, o["duration"] as? Double ?? 0)
        elapsed = o["elapsedtime"] as? Double ?? 0; at = (o["at"] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
        set(\.playing, o["playing"] as? Bool ?? false)
        let id = o["artID"] as? String ?? ""
        if id != artID { artID = id; art = (o["art"] as? String).flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:))?.scaled(200) }
        NotchController.shared.refresh()
    }
    private static func color(_ i: NSImage) -> Color? {
        guard let t = i.tiffRepresentation, let ci = CIImage(data: t), let o = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: ci, kCIInputExtentKey: CIVector(cgRect: ci.extent)])?.outputImage else { return nil }
        var p = [UInt8](repeating: 0, count: 4)
        CIContext(options: [.workingColorSpace: NSNull()]).render(o, toBitmap: &p, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
        let c = NSColor(srgbRed: CGFloat(p[0]) / 255, green: CGFloat(p[1]) / 255, blue: CGFloat(p[2]) / 255, alpha: 1)
        return Color(nsColor: NSColor(hue: c.hueComponent, saturation: min(0.7, c.saturationComponent * 1.5), brightness: 0.95, alpha: 1))
    }
    #if STOW_TEST
    /// A made-up song for pictures: no real playback in them. Turns the helper off.
    func demo(_ t: String, _ a: String, _ i: NSImage?) { stop(); process = Process(); title = t; artist = a; duration = 214; elapsed = 71; at = Date(); playing = true; art = i; NotchController.shared.refresh() }
    #endif
    enum Key: String { case toggle = "2", next = "4", previous = "5" }
    func send(_ k: Key) { write(k.rawValue) }
    func seek(_ s: Double) { elapsed = s; at = Date(); objectWillChange.send(); write("seek \(s)") }
    private func write(_ s: String) { try? input?.write(contentsOf: Data((s + "\n").utf8)) }
    func openApp() { if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) { NSWorkspace.shared.openApplication(at: u, configuration: .init()) } }
}

// MARK: Sound output and brightness

enum Sound {
    private static func address(_ s: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress { .init(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain) }
    private static let mainVolume = AudioObjectPropertySelector(0x766D7663)   // 'vmvc', the slider in Control Center
    static var device: AudioObjectID {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice), id = AudioObjectID(0), n = UInt32(4)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &id); return id
    }
    static var name: String {
        var a = address(kAudioObjectPropertyName), s: Unmanaged<CFString>?, n = UInt32(MemoryLayout<CFString?>.size)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &n, &s) == noErr ? s?.takeRetainedValue() as String? ?? "" : ""
    }
    /// nil: this output has no volume of its own (many monitors).
    static var volume: Float? {
        get { var a = address(mainVolume, kAudioObjectPropertyScopeOutput), v = Float(0), n = UInt32(4); return AudioObjectGetPropertyData(device, &a, 0, nil, &n, &v) == noErr ? v : nil }
        set { var a = address(mainVolume, kAudioObjectPropertyScopeOutput), v = newValue ?? 0; AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v) }
    }
    static var settable: Bool {
        var a = address(mainVolume, kAudioObjectPropertyScopeOutput), y = DarwinBoolean(false)
        return AudioObjectHasProperty(device, &a) && AudioObjectIsPropertySettable(device, &a, &y) == noErr && y.boolValue
    }
    static var muted: Bool {
        get { var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), v = UInt32(0), n = UInt32(4); return AudioObjectGetPropertyData(device, &a, 0, nil, &n, &v) == noErr && v != 0 }
        set { var a = address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput), v = UInt32(newValue ? 1 : 0); AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v) }
    }
    /// The microphone macOS uses now, for every app. Falls back to input volume 0 where there is no mute.
    static var micMuted: Bool {
        get { guard let (d, sel) = mic else { return false }; var a = address(sel, kAudioObjectPropertyScopeInput), n = UInt32(4); if sel == mainVolume { var v = Float(1); return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr && v == 0 }; var v = UInt32(0); return AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr && v != 0 }
        set {
            guard let (d, sel) = mic else { return NSSound.beep() }
            var a = address(sel, kAudioObjectPropertyScopeInput)
            if sel == mainVolume { var v = Float(1), n = UInt32(4); if newValue { if AudioObjectGetPropertyData(d, &a, 0, nil, &n, &v) == noErr, v > 0 { micLevel = v }; v = 0 } else { v = micLevel }; AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) } else { var v = UInt32(newValue ? 1 : 0); AudioObjectSetPropertyData(d, &a, 0, nil, 4, &v) }
        }
    }
    private static var micLevel = Float(0.7)
    private static var mic: (AudioObjectID, AudioObjectPropertySelector)? {
        var a = address(kAudioHardwarePropertyDefaultInputDevice), id = AudioObjectID(0), n = UInt32(4)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &n, &id) == noErr, id != 0 else { return nil }
        return [kAudioDevicePropertyMute, mainVolume].first { var p = address($0, kAudioObjectPropertyScopeInput), y = DarwinBoolean(false); return AudioObjectHasProperty(id, &p) && AudioObjectIsPropertySettable(id, &p, &y) == noErr && y.boolValue }.map { (id, $0) }
    }
    static func onDeviceChange(_ f: @escaping () -> Void) {
        var a = address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { _, _ in f() }
    }
    static func symbol(_ name: String) -> String {
        let n = name.lowercased()
        return n.contains("airpods max") ? "airpods.max" : n.contains("airpods pro") ? "airpods.pro" : n.contains("airpods") ? "airpods" : n.contains("macbook") ? "laptopcomputer"
            : ["headphone", "buds", "wh-", "wf-", "beats"].contains { n.contains($0) } ? "headphones" : n.contains("display") || n.contains("dell") ? "display" : "hifispeaker.fill"
    }
}

enum Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private typealias Can = @convention(c) (CGDirectDisplayID) -> Bool
    private static let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static func f<T>(_ n: String) -> T? { dlsym(lib, n).map { unsafeBitCast($0, to: T.self) } }
    private static let read: Get? = f("DisplayServicesGetBrightness"), put: Set? = f("DisplayServicesSetBrightness"), can: Can? = f("DisplayServicesCanChangeBrightness")
    static var available: Bool { read != nil && put != nil && can != nil }
    /// The display under the pointer if macOS can dim it, else any that it can. Most third-party monitors cannot be dimmed this way.
    static var display: CGDirectDisplayID? {
        guard let can else { return nil }
        let ids = ([screenUnderMouse()] + NSScreen.screens).map(\.displayID)
        return ids.first { can($0) }
    }
    static func change(_ by: Float) -> Float? {
        guard let d = display, let read, let put else { return nil }
        var v: Float = 0
        guard read(d, &v) == 0 else { return nil }
        v = min(1, max(0, v + by))
        return put(d, v) == 0 ? v : nil
    }
}
extension NSScreen { var displayID: CGDirectDisplayID { deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? 0 } }

/// Takes over the volume and brightness keys so the notch can show the level instead of macOS. Anything Stow cannot
/// change itself is passed on, so the keys never go dead.
final class MediaKeys {
    static let shared = MediaKeys()
    private var tap: CFMachPort?, source: CFRunLoopSource?
    func configure(_ on: Bool) {
        if !on || !AXIsProcessTrusted() {
            if let t = tap { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
            if let s = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
            tap = nil; source = nil; return
        }
        guard tap == nil else { return }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: 1 << 14, callback: { _, type, e, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let t = MediaKeys.shared.tap { CGEvent.tapEnable(tap: t, enable: true) }; return Unmanaged.passUnretained(e) }
            return MediaKeys.shared.handle(e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: nil)
        guard let tap else { return log("media keys: no event tap") }
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }
    private func handle(_ e: CGEvent) -> Bool {
        guard let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
        let key = (n.data1 & 0xFFFF0000) >> 16, down = (n.data1 & 0xFF00) >> 8 == 0xA
        let step: Float = n.modifierFlags.isSuperset(of: [.shift, .option]) ? 1 / 64 : 1 / 16
        if n.modifierFlags.contains(.option), !n.modifierFlags.contains(.shift) { return false }   // ⌥ opens System Settings
        switch key {
        case 0, 1:
            guard Sound.settable, let v = Sound.volume else { return false }
            if down {
                let new = min(1, max(0, v + (key == 0 ? step : -step)))
                Sound.volume = new
                if Sound.muted == (new > 0) { Sound.muted = new == 0 }
                volume()
            }
        case 7:
            guard Sound.settable else { return false }
            if down { Sound.muted.toggle(); volume() }
        case 2, 3:
            guard Brightness.display != nil else { return false }
            if down, let v = Brightness.change(key == 2 ? step : -step) { NotchController.shared.flash(.level("sun.max.fill", v)) }
        default: return false
        }
        return true
    }
    private func volume() {
        let v = Sound.muted ? 0 : Sound.volume ?? 0
        NotchController.shared.flash(.level(v == 0 ? "speaker.slash.fill" : v < 0.34 ? "speaker.wave.1.fill" : v < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill", v))
    }
}

/// Charger and sound output changes.
final class Watcher {
    static let shared = Watcher()
    private var started = false, onBattery: Bool?, warned = false, device = ""
    func start() {
        guard !started else { return }
        started = true; device = Sound.name; onBattery = batteryFacts()?.onBattery
        if let s = IOPSNotificationCreateRunLoopSource({ _ in Watcher.shared.power() }, nil)?.takeRetainedValue() { CFRunLoopAddSource(CFRunLoopGetMain(), s, .defaultMode) }
        meetings = .scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.meeting() }; meetings?.tolerance = 10
        Sound.onDeviceChange { [weak self] in DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.sound() } }
    }
    /// A minute before a meeting its name shows beside the notch. Only looks if calendar access was given for the widget.
    private var meetings: Timer?, told: Set<String> = []
    private func meeting() {
        guard Store.shared.c.notch, Store.shared.c.notchMeetings, let e = Events.next(0.2, 5).first(where: { let s = $0.startDate.timeIntervalSinceNow; return s > 0 && s < 90 && !told.contains(($0.eventIdentifier ?? "") + "\($0.startDate!)") }) else { return }
        told.insert((e.eventIdentifier ?? "") + "\(e.startDate!)")
        NotchController.shared.flash(.text("calendar", String((e.title ?? "Event").prefix(22)), Color(cgColor: e.calendar.cgColor)), seconds: 8)
    }
    private func power() {
        guard let b = batteryFacts() else { return }
        let c = Store.shared.c, changed = onBattery != nil && onBattery != b.onBattery
        onBattery = b.onBattery
        guard c.notchPower else { return }
        if changed { NotchController.shared.flash(.text(b.onBattery ? "battery.75percent" : "bolt.fill", "\(b.percent)%", b.onBattery ? .secondary : .green)) }
        if !b.onBattery || b.percent > 20 { warned = false } else if !warned, b.percent <= 15 { warned = true; NotchController.shared.flash(.text("battery.25percent", "\(b.percent)%", .red)) }
    }
    private func sound() {
        let n = Sound.name
        guard n != device else { return }
        device = n
        if Store.shared.c.notchDevices, !n.isEmpty { NotchController.shared.flash(.text(Sound.symbol(n), n, .primary)) }
    }
}

// MARK: Tools

final class Tools: ObservableObject {
    enum Phase { case timer, focus, rest }
    static let shared = Tools()
    @Published private(set) var ends: Date?
    @Published private(set) var phase = Phase.timer
    private(set) var total = 0.0, round = 1
    @Published private(set) var awake = false
    private var timer: Timer?, assertion: IOPMAssertionID = 0
    var left: Double { ends.map { max(0, $0.timeIntervalSinceNow) } ?? 0 }
    var color: Color { phase == .rest ? .mint : phase == .focus ? .pink : .orange }
    func touch() { objectWillChange.send() }
    func countdown(_ minutes: Double) { phase = .timer; run(minutes) }
    /// Focus, break, focus… until stopped.
    func focus() { phase = .focus; round = 1; run(Store.shared.c.focusMinutes) }
    func next() { if phase == .focus { phase = .rest; run(Store.shared.c.breakMinutes) } else { phase = .focus; round += 1; run(Store.shared.c.focusMinutes) } }
    func extend(_ minutes: Double) { guard let e = ends else { return }; total += minutes * 60; ends = e + minutes * 60; arm() }
    private func run(_ minutes: Double) { total = minutes * 60; ends = Date() + total; arm(); NotchController.shared.refresh() }
    private func arm() { timer?.invalidate(); timer = .scheduledTimer(withTimeInterval: max(0.1, left), repeats: false) { [weak self] _ in self?.done() } }
    private func done() {
        NSSound(named: "Glass")?.play()
        let was = phase; was == .timer ? cancel() : next()
        NotchController.shared.flash(.text(was == .timer ? "timer" : was == .focus ? "cup.and.saucer.fill" : "brain.head.profile", was == .timer ? "Time is up" : was == .focus ? "Take a break" : "Back to focus", was == .focus ? .mint : .orange), seconds: 8)
    }
    func cancel() { timer?.invalidate(); timer = nil; ends = nil; phase = .timer; NotchController.shared.refresh() }
    func toggleAwake() {
        if awake { IOPMAssertionRelease(assertion); awake = false; return }
        awake = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "\(appName): Keep Awake" as CFString, &assertion) == kIOReturnSuccess
    }
}

/// One-press things for the Mac. The notch, the Command Bar and hotkeys share this list. `leaves`: closes the notch first.
struct Switch: Identifiable {
    let id: String, name: String, symbol: String
    var leaves = false, on: () -> Bool = { false }
    let run: () -> Void
    static let lockCall = dlsym(dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW), "SACLockScreenImmediate")
    static let darkCall = dlsym(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW), "SLSSetAppearanceThemeLegacy")
    static func of(_ id: String) -> Switch? { all.first { $0.id == id } }
    static let all: [Switch] = [
        .init(id: "awake", name: "Keep Awake", symbol: "cup.and.saucer.fill", on: { Tools.shared.awake }) { Tools.shared.toggleAwake() },
        .init(id: "dark", name: "Dark Mode", symbol: "circle.lefthalf.filled", on: { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }) { dark() },
        .init(id: "mic", name: "Mute Mic", symbol: "mic.slash.fill", on: { Sound.micMuted }) { Sound.micMuted.toggle() },
        .init(id: "mute", name: "Mute Sound", symbol: "speaker.slash.fill", on: { Sound.muted }) { Sound.muted.toggle() },
        .init(id: "screenshot", name: "Screenshot", symbol: "camera.viewfinder", leaves: true) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Shelves.shared.screenshot() } },
        .init(id: "color", name: "Pick Color", symbol: "eyedropper", leaves: true) { NSColorSampler().show { c in if let c { let h = String(c.hex.prefix(7)); ShelfActions.put(h); NotchController.shared.flash(.text("eyedropper", h, Color(nsColor: c)), seconds: 3) } } },
        .init(id: "lock", name: "Lock Screen", symbol: "lock.fill", leaves: true) { typealias F = @convention(c) () -> Int32; if let f = lockCall { _ = unsafeBitCast(f, to: F.self)() } else { NSSound.beep() } },
        .init(id: "displays", name: "Displays Off", symbol: "display", leaves: true) { shell("/usr/bin/pmset displaysleepnow") },
        .init(id: "saver", name: "Screen Saver", symbol: "sparkles.tv", leaves: true) { shell("/usr/bin/open -a ScreenSaverEngine") },
        .init(id: "shelf", name: "New Shelf", symbol: "tray.full.fill", leaves: true) { Shelves.shared.new() },
        .init(id: "bar", name: "Hidden Items", symbol: "menubar.rectangle", leaves: true) { AppDelegate.shared.toggle() },
    ]
    /// The call System Settings uses; without it, System Events (macOS asks for permission once).
    private static func dark() {
        typealias F = @convention(c) (Bool) -> Void
        let now = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        if let f = darkCall { unsafeBitCast(f, to: F.self)(!now) } else { shell("osascript -e 'tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode'") }
    }
}
