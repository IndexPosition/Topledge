import CoreGraphics
import Foundation

// Pure data + decision logic. No AppKit.

enum Section: String, Codable, CaseIterable, Identifiable {
    case visible, hidden, always
    var id: String { rawValue }
    var title: String { ["visible": "Visible", "hidden": "Hidden", "always": "Always Hidden"][rawValue]! }
}

enum Reveal: Int { case none, hidden, all }

/// System items MenuBarAgent lets us restrict one by one. Codes probed on macOS 27.3.1.
struct SystemItem { let code: Int, name: String, symbol: String, axID: String }
let systemItems = [
    SystemItem(code: 0, name: "Battery", symbol: "battery.100percent", axID: "com.apple.menuextra.battery"),
    SystemItem(code: 2, name: "Clock", symbol: "clock", axID: "com.apple.menuextra.clock"),
    SystemItem(code: 5, name: "Sound", symbol: "speaker.wave.2.fill", axID: "com.apple.menuextra.sound"),
    SystemItem(code: 6, name: "Wi-Fi", symbol: "wifi", axID: "com.apple.menuextra.wifi"),
    SystemItem(code: 8, name: "Control Center", symbol: "switch.2", axID: "com.apple.menuextra.controlcenter"),
]
func systemID(_ code: Int) -> String { "sys:\(code)" }
func systemCode(_ id: String) -> Int? { id.hasPrefix("sys:") ? Int(id.dropFirst(4)) : nil }

/// Apple's own items stay on the bar unless hidden by name: denying the Control Center host would take system items with it.
func isApple(_ id: String) -> Bool { systemCode(id) != nil || id.hasPrefix("com.apple.") }

struct KeyCombo: Codable, Equatable { var code: UInt32, mods: UInt32, label: String }

struct Look: Codable, Equatable {
    var fill = "none"            // none, glass, solid, gradient
    var shape = "full"           // full, rounded, split
    var color1 = "#1B1B3AFF", color2 = "#5A2A83FF"
    var borderWidth = 0.0, borderColor = "#FFFFFF55"
    var shadow = false
    var inset = 0.0
}

struct Profile: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = "Default"
    var sections: [String: Section] = [:]   // missing = newItemSection
    var order: [String] = []                // order inside the Stow Bar
    var look = Look(), darkLook = Look()
    var separateDark = false
    var display = ""                        // activate when a display with this name connects
}

struct Condition: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var kind = "onBattery"
    var value = ""
    var negate = false
    static let kinds: [(String, String, String)] = [   // key, title, value hint ("" = takes no value)
        ("onBattery", "Running on battery", ""), ("charging", "Battery is charging", ""),
        ("batteryBelow", "Battery below", "Percent, e.g. 20"), ("appRunning", "App is running", "Bundle ID or name"),
        ("appFrontmost", "App is frontmost", "Bundle ID or name"), ("wifi", "Wi-Fi network is", "Network name"),
        ("vpn", "VPN is connected", ""), ("mic", "Microphone in use", ""), ("camera", "Camera in use", ""),
        ("externalDisplay", "External display connected", ""), ("time", "Time is between", "09:00-17:00"),
        ("weekday", "Day is one of", "Mon,Tue,Wed"), ("itemChanged", "Item title changed", "Bundle ID"),
        ("script", "Script succeeds", "Shell command, exit code 0"),
    ]
}

struct Trigger: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = "New Trigger"
    var enabled = true
    var matchAll = true
    var conditions = [Condition()]
    var showItems: [String] = []
    var profile = ""
    var reveal = false
}

struct Widget: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var name = "New Item"
    var enabled = true
    var source = "text"
    var symbol = "", text = "", script = ""
    var interval = 5.0
    var width = 12.0
    var action = "none", actionValue = ""
    static let sources: [(String, String)] = [
        ("text", "Label / emoji"), ("symbol", "Symbol only"), ("spacer", "Spacer"), ("cpu", "CPU usage"), ("gpu", "GPU usage"),
        ("ram", "Memory used"), ("disk", "Disk free"), ("netDown", "Download speed"), ("netUp", "Upload speed"),
        ("battery", "Battery level"), ("nowPlaying", "Now playing (Music / Spotify)"), ("calendar", "Next calendar event"),
        ("date", "Date / time format"), ("uptime", "Uptime"), ("script", "Script output"),
    ]
    static let actions: [(String, String, String)] = [
        ("none", "Nothing", ""), ("open", "Open app, file or URL", "Path or URL"), ("script", "Run shell script", "Command"),
        ("shortcut", "Run Shortcut", "Shortcut name"), ("toggle", "Toggle hidden items", ""), ("command", "Open Command Bar", ""),
        ("profile", "Switch profile", "Profile name"),
    ]
}

/// A shell command run on the files of a shelf ("$@"). Paths it prints are added to the shelf.
struct ShelfAction: Codable, Equatable, Identifiable { var id = UUID().uuidString, name = "New Action", script = "" }

/// A tab of the notch: widgets side by side, in this order.
struct NotchPage: Codable, Equatable, Identifiable {
    var id = UUID().uuidString, name = "New Tab", symbol = "square.grid.2x2.fill", widgets: [String] = []
    static let defaults = [
        NotchPage(id: "home", name: "Home", symbol: "house.fill", widgets: ["media", "agenda"]),
        NotchPage(id: "shelf", name: "Shelf", symbol: "tray.full.fill", widgets: ["shelf"]),
        NotchPage(id: "items", name: "Menu Bar", symbol: "menubar.rectangle", widgets: ["items", "controls"]),
        NotchPage(id: "tools", name: "Tools", symbol: "wrench.and.screwdriver.fill", widgets: ["timer", "stats", "launcher"]),
        NotchPage(id: "notes", name: "Notes", symbol: "note.text", widgets: ["notes", "todo"]),
    ]
}
/// `weight`: share of the width. A page holds up to 6.
struct WidgetKind: Identifiable {
    let id: String, name: String, symbol: String, weight: Int, about: String
    static let all = [
        WidgetKind(id: "media", name: "Now Playing", symbol: "music.note", weight: 3, about: "Song, artwork and controls from any app"),
        WidgetKind(id: "lyrics", name: "Lyrics", symbol: "quote.bubble", weight: 3, about: "Lines in time with the song. Looks titles up on lrclib.net"),
        WidgetKind(id: "agenda", name: "Calendar", symbol: "calendar", weight: 2, about: "Next events, with a button to join video calls"),
        WidgetKind(id: "shelf", name: "Shelf", symbol: "tray.full", weight: 4, about: "Files, links and text you put down"),
        WidgetKind(id: "clipboard", name: "Clipboard", symbol: "doc.on.clipboard", weight: 3, about: "What you copied. Click to copy again, drag to use"),
        WidgetKind(id: "items", name: "Hidden Items", symbol: "menubar.rectangle", weight: 3, about: "Menu bar items you put away"),
        WidgetKind(id: "launcher", name: "Launcher", symbol: "square.grid.3x3", weight: 2, about: "Your apps, files and folders"),
        WidgetKind(id: "controls", name: "Switches", symbol: "switch.2", weight: 2, about: "Keep awake, dark mode, microphone, lock and more"),
        WidgetKind(id: "timer", name: "Timer", symbol: "timer", weight: 2, about: "Countdown and focus rounds"),
        WidgetKind(id: "stats", name: "System", symbol: "cpu", weight: 2, about: "Processor, memory, network"),
        WidgetKind(id: "notes", name: "Notes", symbol: "note.text", weight: 3, about: "A quick note that stays"),
        WidgetKind(id: "todo", name: "To-dos", symbol: "checklist", weight: 2, about: "A short list"),
        WidgetKind(id: "mirror", name: "Mirror", symbol: "web.camera", weight: 2, about: "Your camera, before a call"),
        WidgetKind(id: "clocks", name: "World Clock", symbol: "globe", weight: 2, about: "Other cities"),
    ]
    static func of(_ id: String) -> WidgetKind? { all.first { $0.id == id } }
    static func weight(_ ids: [String]) -> Int { ids.compactMap { of($0)?.weight }.reduce(0, +) }
    static func fitting(_ page: NotchPage) -> [WidgetKind] { all.filter { !page.widgets.contains($0.id) && weight(page.widgets) + $0.weight <= 6 } }
}
struct Todo: Codable, Equatable, Identifiable { var id = UUID().uuidString, text = "", done = false }

struct Config: Codable, Equatable {
    // whole app
    var menuBar = true                           // off: nothing is hidden, the rest still works
    var accent = ""                              // hex, "" = the system's
    var profiles = [Profile()]
    var active = ""
    var newItemSection = Section.visible
    var icon = "ellipsis.circle"
    // reveal
    var revealIn = "auto"            // auto (bar on notched displays), bar, menubar
    var clickEmpty = true, hover = false, scroll = false
    var hoverDelay = 0.25
    var swap = false                 // showing hidden items hides the visible ones
    var hideAppMenus = false
    var rehide = "smart"             // never, smart, timed, focus
    var rehideAfter = 10.0
    // bar
    var barPosition = "icon"         // icon, mouse, center, right
    var barFill = "menubar"   // menubar, glass, solid, gradient
    var barColor1 = "#20203AFF", barColor2 = "#5A2A83FF"
    var barIconSize = 20.0, barRadius = 16.0, barSpacing = 6.0
    var barLabels = false, barRealIcons = true
    // command bar
    var clipboard = false, clipboardLimit = 50
    var triggers: [Trigger] = []
    var widgets: [Widget] = []
    var hotkeys: [String: KeyCombo] = [:]
    var welcomed = false
    // notch
    var notch = true, notchDisplays = "all"      // all, notch
    var notchHover = true, notchDelay = 0.18
    var notchMedia = true, notchPower = true, notchDevices = true, notchKeys = false
    var notchPages = NotchPage.defaults
    var notchSize = 1.0, notchSwipe = true, notchHaptics = true, notchGlass = false
    var launcher: [String] = [], clocks = ["Asia/Kolkata", "Europe/London", "America/New_York"], todos: [Todo] = []
    var switches = ["awake", "dark", "mic", "screenshot", "color", "lock"], notchMeetings = true
    var focusMinutes = 25.0, breakMinutes = 5.0
    // shelf
    var shelf = true, shelfShake = true, shelfRemove = true
    var shelfShakeLevel = 2                      // 1 soft … 3 hard
    var shelfModifier = "none"                   // none, option, shift, command: hold it while dragging to open one
    var shelfExclude: [String] = []              // bundle ids where a shake does nothing
    var shelfCopy = true, shelfPlain = false, shelfCloseEmpty = true, shelfDoubleClick = "open"   // open, quicklook, finder
    var shelfPlace = "pointer"                   // pointer, left, right, top, bottom: for shelves not opened by a drag
    var shelfSort = "added"                      // added, name, kind, size
    var shelfMenu = ["openWith", "finder", "quicklook", "airdrop", "messages", "notes", "share", "copy", "copyTo", "moveTo"]
    var shelfTiles = ["airdrop", "compress", "convert.jpeg", "copyPath"]   // targets shown under a new shelf during a drag
    var shelfRecent: [String] = []               // last actions, newest first
    var shelfPlaces: [String] = []               // folders offered in Copy to / Move to
    var shelfFolders: [String] = []
    var shelfActions: [ShelfAction] = []
    // updates
    var autoUpdate = true

    var activeIndex: Int { profiles.firstIndex { $0.id == active } ?? 0 }
    var profile: Profile {
        get { profiles[activeIndex] }
        set { profiles[activeIndex] = newValue }
    }
    /// Everything in this config that runs or opens something. Shown before an import.
    var commands: [String] {
        var out: [String] = []
        for t in triggers { for c in t.conditions where c.kind == "script" { out.append(c.value) } }
        out += launcher.map { "open: " + $0 }
        out += shelfActions.map(\.script).filter { !$0.isEmpty }
        for w in widgets {
            if w.source == "script" { out.append(w.script) }
            if Self.risky.contains(w.action) { out.append(w.action + ": " + w.actionValue) }
        }
        return out
    }
    private static let risky: Set<String> = ["script", "shortcut", "open"]
    mutating func dropCommands() {
        triggers.removeAll { $0.conditions.contains { $0.kind == "script" } }
        widgets.removeAll { $0.source == "script" }
        shelfActions = []; launcher = []
        for i in widgets.indices where Self.risky.contains(widgets[i].action) { widgets[i].action = "none"; widgets[i].actionValue = "" }
    }
    func section(_ id: String) -> Section {
        profile.sections[id] ?? (isApple(id) ? .visible : newItemSection)
    }
}

/// Decode saved JSON on top of the defaults, so a config written by an older version never fails for missing keys.
func decodeConfig(_ data: Data) throws -> Config {
    func merge(_ base: Any, _ over: Any) -> Any {
        guard var b = base as? [String: Any], let o = over as? [String: Any] else { return over }
        for (k, v) in o { b[k] = b[k].map { merge($0, v) } ?? v }
        return b
    }
    func json<T: Encodable>(_ v: T) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(v)) }
    guard var saved = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
    func fill(_ key: String, _ def: Any) { if let a = saved[key] as? [Any] { saved[key] = a.map { merge(def, $0) } } }
    fill("profiles", try json(Profile())); fill("triggers", try json(Trigger())); fill("widgets", try json(Widget())); fill("shelfActions", try json(ShelfAction())); fill("notchPages", try json(NotchPage())); fill("todos", try json(Todo()))
    // 2.0 had fixed tabs with a list of those switched on; the ids are the same
    if saved["notchPages"] == nil, let on = saved["notchTabs"] as? [String] { let p = NotchPage.defaults.filter { on.contains($0.id) }; if !p.isEmpty { saved["notchPages"] = try json(p) } }
    let cond = try json(Condition())
    if let a = saved["triggers"] as? [[String: Any]] {
        saved["triggers"] = a.map { t in t.merging(["conditions": (t["conditions"] as? [Any] ?? []).map { merge(cond, $0) }]) { $1 } }
    }
    var c = try JSONDecoder().decode(Config.self, from: JSONSerialization.data(withJSONObject: merge(try json(Config()), saved)))
    if c.profiles.isEmpty { c.profiles = [Profile()] }
    // numbers from an edited file must not trap in Int() or prefix()
    func clamp(_ k: WritableKeyPath<Config, Double>, _ r: ClosedRange<Double>) { c[keyPath: k] = min(r.upperBound, max(r.lowerBound, c[keyPath: k])) }
    c.clipboardLimit = min(500, max(10, c.clipboardLimit))
    clamp(\.focusMinutes, 1...1440); clamp(\.breakMinutes, 1...1440); clamp(\.notchSize, 0.85...1.4); clamp(\.notchDelay, 0...5); clamp(\.hoverDelay, 0...5); clamp(\.rehideAfter, 1...3600)
    clamp(\.barIconSize, 8...64); clamp(\.barRadius, 0...60); clamp(\.barSpacing, 0...60)
    for i in c.widgets.indices { c.widgets[i].interval = min(3600, max(1, c.widgets[i].interval)); c.widgets[i].width = min(500, max(1, c.widgets[i].width)) }
    if !["open", "quicklook", "finder"].contains(c.shelfDoubleClick) { c.shelfDoubleClick = "open" }
    var ids = Set<String>(); c.notchPages = c.notchPages.filter { ids.insert($0.id).inserted }.map { var p = $0; var w = Set<String>(); p.widgets = p.widgets.filter { w.insert($0).inserted }; return p }
    if c.notchPages.isEmpty { c.notchPages = NotchPage.defaults }
    return c
}

struct Restriction: Equatable { var system: [Int], bundles: [String] }

struct RevealState {
    var reveal = Reveal.none
    var inline = false            // revealed in the menu bar itself, not in the Stow Bar
    var pinned: Set<String> = []  // opened from the bar / command bar right now
    var solo = false              // pinned item needs all the room
    var forced: Set<String> = []  // shown by triggers
}

/// Items off the menu bar right now.
func deniedItems(_ c: Config, candidates: Set<String>, _ s: RevealState) -> Set<String> {
    guard c.menuBar else { return [] }
    return candidates.filter { id in
        if s.pinned.contains(id) { return false }
        if s.solo { return !isApple(id) || c.section(id) != .visible }
        let sec = c.section(id)
        if s.forced.contains(id) { return false }
        let shown = s.inline && (sec == .hidden && s.reveal != .none || sec == .always && s.reveal == .all)
        if sec == .visible { return c.swap && s.inline && s.reveal != .none && !isApple(id) }
        return !shown
    }
}

/// nil = no restriction needed. MenuBarAgent takes an allow-list, so everything not denied has to be named.
func restriction(own: String, known: Set<String>, denied: Set<String>) -> Restriction? {
    guard !denied.isEmpty else { return nil }
    let codes = Set(denied.compactMap(systemCode))
    return Restriction(system: (0..<64).filter { !codes.contains($0) }, bundles: known.subtracting(denied).union([own]).sorted())
}

struct Facts {
    var onBattery = false, charging = false, battery = 100
    var running: Set<String> = [], frontmost: Set<String> = []   // lowercase bundle ids and names
    var wifi = "", vpn = false, mic = false, camera = false, external = false
    var minutes = 0, weekday = "Mon"
    var changed: Set<String> = []       // items whose title changed recently
    var scripts: [String: Bool] = [:]   // command -> exited 0
}

func parseTimeRange(_ s: String) -> (Int, Int)? {
    let parts = s.split(separator: "-").map { p -> Int? in
        let n = p.trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Int($0) }
        return n.count == 2 && (0..<24).contains(n[0]) && (0..<60).contains(n[1]) ? n[0] * 60 + n[1] : nil
    }
    guard parts.count == 2, let a = parts[0], let b = parts[1] else { return nil }
    return (a, b)
}

func evaluate(_ c: Condition, _ f: Facts) -> Bool {
    let v = c.value.trimmingCharacters(in: .whitespaces), l = v.lowercased()
    let r: Bool
    switch c.kind {
    case "onBattery": r = f.onBattery
    case "charging": r = f.charging
    case "batteryBelow": r = Int(v.filter(\.isNumber)).map { f.battery < $0 } ?? false
    case "appRunning": r = f.running.contains(l)
    case "appFrontmost": r = f.frontmost.contains(l)
    case "wifi": r = !v.isEmpty && f.wifi.lowercased() == l
    case "vpn": r = f.vpn
    case "mic": r = f.mic
    case "camera": r = f.camera
    case "externalDisplay": r = f.external
    case "time":
        guard let (a, b) = parseTimeRange(v) else { return false }
        r = a <= b ? (a..<b).contains(f.minutes) : f.minutes >= a || f.minutes < b   // 22:00-06:00 wraps midnight
    case "weekday": r = l.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces).prefix(3) == f.weekday.lowercased() }
    case "itemChanged": r = f.changed.contains(v)
    case "script": r = f.scripts[c.value] ?? false
    default: return false
    }
    return r != c.negate
}

func isActive(_ t: Trigger, _ f: Facts) -> Bool {
    guard t.enabled, !t.conditions.isEmpty else { return false }
    return t.matchAll ? t.conditions.allSatisfy { evaluate($0, f) } : t.conditions.contains { evaluate($0, f) }
}

/// Case-insensitive match: prefix, then word prefix, then substring, then letters in order. nil = no match, lower is better.
func fuzzy(_ q: String, _ s: String) -> Int? {
    let q = q.lowercased(), s = s.lowercased()
    if q.isEmpty || s.hasPrefix(q) { return 0 }
    if s.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { return 1 }
    if s.contains(q) { return 2 }
    var i = q.startIndex
    for ch in s where i < q.endIndex && ch == q[i] { i = q.index(after: i) }
    return i == q.endIndex ? 3 : nil
}

func hasTunnel(_ interfaces: [String]) -> Bool { interfaces.contains { i in ["utun", "ppp", "ipsec", "tap", "tun"].contains { i.hasPrefix($0) } } }


/// Quick left-right-left while dragging: three turns within 0.8 seconds, each after a minimum way that grows with `level`.
func isShake(_ path: [(t: Double, x: Double)], level: Int = 2) -> Bool {
    let way = [25.0, 40, 70][min(2, max(0, level - 1))]
    guard let now = path.last?.t else { return false }
    let p = path.filter { now - $0.t < 0.8 }
    guard var turn = p.first?.x else { return false }
    var dir = 0.0, turns = 0, far = turn
    for q in p {
        if dir == 0 { if abs(q.x - turn) >= way { dir = q.x > turn ? 1 : -1; far = q.x } } else if (q.x - far) * dir > 0 { far = q.x } else if (far - q.x) * dir >= way {
            turns += 1; turn = far; dir = -dir; far = q.x
        }
    }
    return turns >= 3
}

func isNewer(_ tag: String, than current: String) -> Bool {
    func n(_ s: String) -> [Int] { s.drop { !$0.isNumber }.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
    let a = n(tag), b = n(current)
    for i in 0..<max(a.count, b.count) { let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0; if x != y { return x > y } }
    return false
}

func clockTime(_ s: Double) -> String { let t = max(0, Int(s.isFinite ? s : 0)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60) }

/// Items whose place on the bar is certain: same spot in both readings, and shared with nobody. A parked or just moved item
/// reports its old spot, where something else is drawn by now.
func settled(_ a: [String: CGRect], _ b: [String: CGRect], others: [CGRect]) -> [String: CGRect] {
    a.filter { k, f in
        b[k] == f && !others.contains { $0.insetBy(dx: 2, dy: 0).intersects(f) } && !b.contains { $0.key != k && $0.value.insetBy(dx: 2, dy: 0).intersects(f) }
    }
}

/// The first link of a known video call service in an event's text.
func meetingLink(_ texts: [String]) -> URL? {
    let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "facetime.apple.com", "meet.jit.si", "discord.gg", "slack.com"]
    guard let d = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    for t in texts { for m in d.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
        if let u = m.url, u.scheme == "https", let h = u.host()?.lowercased(), hosts.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return u }
    } }
    return nil
}

/// "[01:02.50] line" → (62.5, "line"), in order.
func parseLyrics(_ s: String) -> [(t: Double, line: String)] {
    s.split(separator: "\n").compactMap { l in
        guard l.hasPrefix("["), let e = l.firstIndex(of: "]") else { return nil }
        let p = l[l.index(after: l.startIndex)..<e].split(separator: ":")
        guard p.count == 2, let m = Double(p[0]), let x = Double(p[1]) else { return nil }
        return (m * 60 + x, l[l.index(after: e)...].trimmingCharacters(in: .whitespaces))
    }.sorted { $0.0 < $1.0 }
}

/// Names for a batch: "Trip" → "Trip 1.jpg", "Trip 2.jpg"; one file keeps no number. Slashes cannot be in a file name.
func batchNames(_ base: String, _ exts: [String]) -> [String] {
    let b = base.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces), pad = String(exts.count).count
    return exts.enumerated().map { n, e in (exts.count == 1 ? b : "\(b) " + String(repeating: "0", count: pad - String(n + 1).count) + "\(n + 1)") + (e.isEmpty ? "" : "." + e) }
}

/// Where a shelf opened by a drag goes (its center): above the pointer with a clear gap, below if there is no room, so
/// letting go by accident never lands in it.
func shelfSpot(pointer p: CGPoint, size: CGSize, in v: CGRect, gap: CGFloat = 100) -> CGPoint {
    let up = p.y + gap + size.height <= v.maxY
    let y = up ? p.y + gap + size.height / 2 : p.y - gap - size.height / 2
    return CGPoint(x: min(max(p.x, v.minX + size.width / 2), max(v.maxX - size.width / 2, v.minX + size.width / 2)), y: y)
}
