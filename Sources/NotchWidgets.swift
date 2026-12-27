import AppKit
import AVFoundation
import EventKit
import SwiftUI
import UniformTypeIdentifiers

// What can stand in a tab of the notch. The list and the sizes are in WidgetKind (Model.swift).

struct NotchWidget: View {
    let id: String
    @ObservedObject var n: NotchController
    var body: some View {
        switch id {
        case "media": MediaWidget()
        case "lyrics": LyricsWidget()
        case "agenda": Agenda()
        case "shelf": NotchShelf(n: n, shelf: Shelves.shared.notch)
        case "clipboard": ClipboardWidget()
        case "items": NotchItems()
        case "launcher": LauncherWidget()
        case "controls": SwitchesWidget()
        case "timer": TimerWidget()
        case "stats": StatsWidget()
        case "notes": NotchNotes()
        case "todo": TodoWidget()
        case "mirror": MirrorWidget()
        case "clocks": ClocksWidget()
        default: Color.clear
        }
    }
}

/// The quiet panel behind most widgets.
struct Card<C: View>: View {
    var pad: CGFloat = 10
    @ViewBuilder var content: C
    var body: some View { content.padding(pad).frame(maxWidth: .infinity, maxHeight: .infinity).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
}
/// Shown in place of an empty list.
struct Hint: View {
    let symbol: String, text: String, button: String, run: () -> Void
    init(_ symbol: String, _ text: String, _ button: String = "", _ run: @escaping () -> Void = {}) { self.symbol = symbol; self.text = text; self.button = button; self.run = run }
    var body: some View {
        VStack(spacing: 7) {
            Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(.secondary)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !button.isEmpty { Button(action: run) { Text(button).font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 4) }.buttonStyle(PressStyle(radius: 8)) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Music

struct Art: View {
    @ObservedObject var p = NowPlaying.shared
    let size: CGFloat
    var body: some View {
        Group {
            if let a = p.art { Image(nsImage: a).resizable().aspectRatio(contentMode: .fill) } else if !p.app.isEmpty { Image(nsImage: Engine.shared.appIcon(p.app)).resizable() } else {
                ZStack { Color.white.opacity(0.1); Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary) }
            }
        }.frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.2, style: .continuous))
    }
}

struct MediaWidget: View {
    @ObservedObject var p = NowPlaying.shared
    @State private var drag: Double?
    var body: some View {
        GeometryReader { g in
            let side = min(g.size.height, g.size.width * 0.4)
            if p.title.isEmpty {
                HStack(spacing: 14) { Art(size: min(72, side)); VStack(alignment: .leading, spacing: 2) { Text("Nothing playing").font(.system(size: 13, weight: .semibold)); Text(p.problem ? "This macOS version does not tell \(appName) what is playing." : "Play something in any app.").font(.system(size: 11)).foregroundStyle(.secondary) } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                HStack(spacing: 14) {
                    Button { p.openApp() } label: { Art(size: side) }.buttonStyle(.plain).help("Open the app")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(p.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if p.duration > 0 { scrubber }
                        HStack(spacing: 14) { key("backward.fill", "Previous", .previous, 14); key(p.playing ? "pause.fill" : "play.fill", p.playing ? "Pause" : "Play", .toggle, 21); key("forward.fill", "Next", .next, 14) }.frame(maxWidth: .infinity)
                    }.frame(height: side)
                }.frame(maxHeight: .infinity)
            }
        }.padding(12).background(LinearGradient(colors: [p.tint.opacity(p.title.isEmpty ? 0.07 : 0.3), .white.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .animation(.easeOut(duration: 0.4), value: p.tint)
    }
    private var scrubber: some View {
        TimelineView(.periodic(from: .now, by: p.playing ? 0.5 : 60)) { _ in
            let at = drag ?? p.position
            VStack(spacing: 1) {
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.18)).overlay(alignment: .leading) { Capsule().fill(p.tint).frame(width: g.size.width * min(1, at / p.duration)) }
                        .frame(height: drag == nil ? 5 : 8).frame(maxHeight: .infinity).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag = min(1, max(0, $0.location.x / g.size.width)) * p.duration }.onEnded { _ in if let d = drag { p.seek(d) }; drag = nil })
                }.frame(height: 12)
                HStack { Text(clockTime(at)); Spacer(); Text("-" + clockTime(p.duration - at)) }.font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Position").accessibilityValue(clockTime(p.position))
            .accessibilityAdjustableAction { p.seek(max(0, min(p.duration, p.position + ($0 == .increment ? 10 : -10)))) }
    }
    private func key(_ s: String, _ label: String, _ k: NowPlaying.Key, _ size: CGFloat) -> some View {
        Button { p.send(k); Theme.tap() } label: { Image(systemName: s).font(.system(size: size)).contentTransition(.symbolEffect(.replace)).frame(width: 38, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Timed lines from lrclib.net, a free public collection. Asked only while this widget is on screen; sends title, artist and length.
final class Lyrics: ObservableObject {
    static let shared = Lyrics()
    @Published private(set) var lines: [(t: Double, line: String)] = []
    @Published private(set) var state = ""
    private var key = ""
    /// Asked on the first use and kept outside the settings file, so an imported one cannot switch it on.
    static var allowed: Bool { get { UserDefaults.standard.bool(forKey: "lyricsAllowed") } set { UserDefaults.standard.set(newValue, forKey: "lyricsAllowed"); shared.objectWillChange.send() } }
    func load() { let p = NowPlaying.shared; load(p.title, p.artist, p.duration) }
    func load(_ title: String, _ artist: String, _ duration: Double) {
        guard Self.allowed else { return }
        let k = title + "\n" + artist
        guard k != key else { return }
        key = k; lines = []; state = title.isEmpty ? "Nothing playing" : "Looking for lyrics…"
        guard !title.isEmpty, var u = URLComponents(string: "https://lrclib.net/api/get") else { return }
        u.queryItems = [.init(name: "track_name", value: title), .init(name: "artist_name", value: artist)] + (duration > 0 ? [.init(name: "duration", value: String(Int(duration)))] : [])
        // + is a space in a query, so a real one has to be written out
        u.percentEncodedQuery = u.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        URLSession.shared.dataTask(with: URLRequest(url: u.url!, timeoutInterval: 12)) { d, r, e in
            let o = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }, l = parseLyrics(o?["syncedLyrics"] as? String ?? "")
            DispatchQueue.main.async {
                guard self.key == k else { return }
                self.lines = l; self.state = !l.isEmpty ? "" : e != nil ? "No connection" : o?["instrumental"] as? Bool == true ? "Instrumental" : "No timed lyrics for this song"
                if e != nil { self.key = "" }       // try again next time
            }
        }.resume()
    }
}
struct LyricsWidget: View {
    @ObservedObject var l = Lyrics.shared
    @ObservedObject var p = NowPlaying.shared
    var body: some View {
        Card {
            if !Lyrics.allowed { Hint("quote.bubble", "Lyrics come from lrclib.net. It gets the title, artist and length of what you play.", "Allow") { Lyrics.allowed = true; l.load() } } else if l.lines.isEmpty { Hint("quote.bubble", l.state) } else {
                TimelineView(.periodic(from: .now, by: p.playing ? 0.3 : 60)) { _ in
                    let now = l.lines.lastIndex { $0.t <= p.position + 0.2 } ?? 0
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(max(0, now - 1)..<min(l.lines.count, now + 4), id: \.self) { i in
                            Button { p.seek(l.lines[i].t) } label: { Text(l.lines[i].line.isEmpty ? "♪" : l.lines[i].line).font(.system(size: i == now ? 15 : 12, weight: i == now ? .bold : .medium)).foregroundStyle(i == now ? p.tint : .white.opacity(0.4)).lineLimit(i == now ? 2 : 1).multilineTextAlignment(.leading) }.buttonStyle(.plain)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).animation(Theme.still ? nil : .easeOut(duration: 0.25), value: now)
                }
            }
        }.onAppear { l.load() }.onChange(of: p.title) { l.load() }.onChange(of: p.duration) { l.load() }
    }
}

// MARK: Day

enum Events {
    static let store = EKEventStore()
    static var allowed: Bool { EKEventStore.authorizationStatus(for: .event) == .fullAccess }
    static func next(_ hours: Double, _ limit: Int) -> [EKEvent] {
        guard allowed else { return [] }
        let now = Date()
        return Array(store.events(matching: store.predicateForEvents(withStart: now, end: now + hours * 3600, calendars: nil)).filter { !$0.isAllDay && $0.endDate > now && $0.status != .canceled }.sorted { $0.startDate < $1.startDate }.prefix(limit))
    }
    static func link(_ e: EKEvent) -> URL? { meetingLink([e.url?.absoluteString, e.location, e.notes].compactMap { $0 }) }
}
struct Agenda: View {
    @State private var events: [EKEvent] = []
    @State private var allowed = Events.allowed
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) { Text(Date(), format: .dateTime.day()).font(.system(size: 26, weight: .bold)); VStack(alignment: .leading, spacing: 0) { Text(Date(), format: .dateTime.weekday(.wide)); Text(Date(), format: .dateTime.month(.wide)).foregroundStyle(.secondary) }.font(.system(size: 11, weight: .medium)) }
                if !allowed { Button { Events.store.requestFullAccessToEvents { _, _ in DispatchQueue.main.async { allowed = Events.allowed; load(); if !allowed { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!) } } } } label: { Text("Show my events").font(.system(size: 11, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 5) }.buttonStyle(PressStyle(radius: 8)) } else if events.isEmpty { Text("Nothing in the next 24 hours").font(.system(size: 11)).foregroundStyle(.secondary) }
                ForEach(events, id: \.self) { e in
                    let link = Events.link(e)
                    HStack(spacing: 7) {
                        Capsule().fill(Color(cgColor: e.calendar.cgColor)).frame(width: 3, height: 24)
                        VStack(alignment: .leading, spacing: 0) { Text(e.title ?? "Event").font(.system(size: 11, weight: .medium)).lineLimit(1); Text(e.startDate, format: .dateTime.hour().minute()).font(.system(size: 10)).foregroundStyle(.secondary) }
                        Spacer(minLength: 0)
                        if let link, e.startDate.timeIntervalSinceNow < 900 { Button { NotchController.shared.close(); NSWorkspace.shared.open(link) } label: { Text("Join").font(.system(size: 10, weight: .bold)).padding(.horizontal, 8).padding(.vertical, 4) }.buttonStyle(PressStyle(on: true, radius: 8)).help(link.host() ?? "") }
                    }
                }
                Spacer(minLength: 0)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear(perform: load)
    }
    private func load() { events = Events.next(24, 3) }
}

struct ClocksWidget: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Card {
            if store.c.clocks.isEmpty { Hint("globe", "No cities yet", "Choose…") { NotchController.shared.close(); SettingsWindow.show("notch") } } else {
                TimelineView(.everyMinute) { t in
                    ScrollView(showsIndicators: false) { VStack(spacing: 8) {
                        ForEach(store.c.clocks, id: \.self) { id in
                            if let z = TimeZone(identifier: id) {
                                let h = Double(z.secondsFromGMT(for: t.date) - TimeZone.current.secondsFromGMT(for: t.date)) / 3600
                                HStack { VStack(alignment: .leading, spacing: 0) { Text(Self.city(id)).font(.system(size: 12, weight: .medium)); Text(h == 0 ? "Same time" : "\(h > 0 ? "+" : "−")\(abs(h).formatted()) h").font(.system(size: 9)).foregroundStyle(.secondary) }; Spacer(minLength: 4); Text(Self.time(t.date, z)).font(.system(size: 17, weight: .semibold)).monospacedDigit() }
                            }
                        }
                    } }.scrollBounceBehavior(.basedOnSize)
                }
            }
        }
    }
    static func city(_ id: String) -> String { (id.split(separator: "/").last.map(String.init) ?? id).replacingOccurrences(of: "_", with: " ") }
    static func time(_ d: Date, _ z: TimeZone) -> String { var f = Date.FormatStyle(date: .omitted, time: .shortened); f.timeZone = z; return d.formatted(f) }
}

// MARK: Files and clips

struct NotchShelf: View {
    @ObservedObject var n: NotchController
    @ObservedObject var shelf: Shelf
    @ObservedObject var store = Store.shared
    var body: some View {
        let empty = shelf.s.items.isEmpty
        HStack(spacing: 10) {
            VStack(spacing: 4) { ShelfBody(shelf: shelf, grid: !empty); ShelfFooter(shelf: shelf) }
                .padding(8).background(.white.opacity(n.dropping && n.zone == nil ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(n.dropping && n.zone == nil ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(empty ? 0.18 : 0)), style: StrokeStyle(lineWidth: n.dropping ? 2 : 1, dash: empty ? [5] : [])))
            VStack(spacing: 6) {
                if n.dropping {
                    // the same instant actions as under a new shelf
                    ForEach(store.c.shelfTiles.compactMap(ShelfActions.of).prefix(3)) { a in
                        tile(a.symbol, a.name, on: n.zone == a.id).onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { n.zones[a.id] = $0 }.onDisappear { n.zones[a.id] = nil }
                    }
                } else {
                    Group {
                    Button { ShelfActions.send(.sendViaAirDrop, shelf, shelf.target) } label: { label("dot.radiowaves.left.and.right", "AirDrop") }
                    Button { let i = shelf.target; shelf.remove(Set(i.map(\.id))); n.close(); Shelves.shared.new(i) } label: { label("macwindow.on.rectangle", "Float") }
                    }.disabled(empty)
                    Button { empty ? shelf.undoClear() : shelf.clear() } label: { label(shelf.canUndo ? "arrow.uturn.backward" : "trash", shelf.canUndo ? "Undo" : "Clear") }.disabled(empty && !shelf.canUndo)
                }
            }.frame(width: 100).buttonStyle(PressStyle())
        }
    }
    private func label(_ s: String, _ t: String) -> some View { Label(t, systemImage: s).font(.system(size: 11, weight: .medium)).lineLimit(2).padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity) }
    private func tile(_ s: String, _ t: String, on: Bool) -> some View { label(s, t).background(on ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 10, style: .continuous)).scaleEffect(on ? 1.04 : 1).animation(.easeOut(duration: 0.12), value: on) }
}

struct ClipboardWidget: View {
    @ObservedObject var board = Clipboard.shared
    @ObservedObject var store = Store.shared
    @State private var copied: UUID?
    var body: some View {
        Card(pad: 6) {
            if !store.c.clipboard { Hint("doc.on.clipboard", "Remembers what you copy. In memory only.", "Turn On") { store.c.clipboard = true } } else if board.clips.isEmpty { Hint("doc.on.clipboard", "Copy something") } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(board.clips) { c in
                            Button { board.copy(c); copied = c.id; Theme.tap() } label: {
                                HStack(spacing: 8) {
                                    if let i = c.image { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 90, maxHeight: 34).clipShape(RoundedRectangle(cornerRadius: 4)) } else { Text(c.text?.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200) ?? "").font(.system(size: 11)).lineLimit(2).multilineTextAlignment(.leading) }
                                    Spacer(minLength: 0)
                                    Image(systemName: copied == c.id ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(copied == c.id ? .green : .white.opacity(0.35))
                                }.padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(PressStyle()).accessibilityLabel(c.text ?? "Image")
                                .onDrag { if let t = c.text { return NSItemProvider(object: t as NSString) }; return c.image.map { NSItemProvider(object: $0) } ?? NSItemProvider() }
                                .contextMenu { Button("Put on Shelf") { Shelves.shared.receive(ShelfItem.from(c)) }; Button("Delete") { board.remove(c) }; Divider(); Button("Clear History") { board.clear() } }
                        }
                    }
                }
            }
        }
    }
}

struct LauncherWidget: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Card(pad: 8) {
            if store.c.launcher.isEmpty { VStack(spacing: 8) { Hint("square.grid.3x3", "Your apps, folders, files and shortcuts"); add } } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 6)], spacing: 6) {
                        ForEach(store.c.launcher, id: \.self) { p in
                            Button { NotchController.shared.close(); Launcher.open(p) } label: {
                                Group { if p.hasPrefix("shortcut:") { Image(systemName: "square.2.layers.3d.fill").font(.system(size: 20)).foregroundStyle(Theme.accent) } else { Image(nsImage: Launcher.icon(p)).resizable() } }.frame(width: 32, height: 32).padding(4)
                            }.buttonStyle(PressStyle()).help(Launcher.name(p)).accessibilityLabel(Launcher.name(p)).contextMenu { Button("Remove") { store.c.launcher.removeAll { $0 == p } } }
                        }
                        add.frame(width: 40, height: 40)
                    }
                }
            }
        }
    }
    private var add: some View {
        Menu { Button("App, File or Folder…") { Launcher.choose() }; Menu("Shortcut") { ForEach(Launcher.shortcuts, id: \.self) { s in Button(s) { Launcher.add("shortcut:" + s) } } } } label: { Image(systemName: "plus").font(.system(size: 14, weight: .semibold)) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Add").onAppear { Launcher.load() }
    }
}
enum Launcher {
    private(set) static var shortcuts: [String] = []
    private static var icons: [String: NSImage] = [:]
    static func icon(_ p: String) -> NSImage { if let i = icons[p] { return i }; let i = NSWorkspace.shared.icon(forFile: p).scaled(32); icons[p] = i; return i }
    static func load() { if shortcuts.isEmpty { shell("/usr/bin/shortcuts list") { c, o in if c == 0 { shortcuts = o.components(separatedBy: .newlines).filter { !$0.isEmpty } } } } }
    static func name(_ p: String) -> String { p.hasPrefix("shortcut:") ? String(p.dropFirst(9)) : FileManager.default.displayName(atPath: p).replacingOccurrences(of: ".app", with: "") }
    static func open(_ p: String) {
        guard p.hasPrefix("shortcut:") else { NSWorkspace.shared.open(URL(fileURLWithPath: p)); return }
        let r = Process(); r.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts"); r.arguments = ["run", String(p.dropFirst(9))]
        do { try r.run() } catch { NSSound.beep() }
    }
    static func add(_ p: String) { if !Store.shared.c.launcher.contains(p) { Store.shared.c.launcher.append(p) } }
    static func choose() {
        NotchController.shared.close()
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = true; p.allowsMultipleSelection = true; p.directoryURL = URL(fileURLWithPath: "/Applications"); p.prompt = "Add"
        NSApp.activate(); if p.runModal() == .OK { p.urls.forEach { add($0.path) } }
    }
}

// MARK: Menu bar and Mac

/// The items kept off the menu bar.
struct NotchItems: View {
    @ObservedObject var engine = Engine.shared
    var body: some View {
        let tiles = engine.tiles { $0 != .visible }
        Card(pad: 8) {
            if tiles.isEmpty { Hint("menubar.rectangle", "No hidden items", "Choose Some…") { NotchController.shared.close(); SettingsWindow.show("items") } } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], spacing: 6) {
                        ForEach(tiles) { t in
                            Button { NotchController.shared.close(); engine.open(t.item, part: t.part) } label: {
                                VStack(spacing: 5) { IconView(image: t.image, size: 20); Text(t.name).font(.system(size: 9.5)).lineLimit(1) }.frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 4)
                            }.buttonStyle(PressStyle(radius: 12)).help(t.name)
                        }
                    }
                }
            }
        }
    }
}

struct SwitchesWidget: View {
    @ObservedObject var tools = Tools.shared
    @ObservedObject var store = Store.shared
    var body: some View {
        Card(pad: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 6)], spacing: 6) {
                ForEach(store.c.switches.compactMap(Switch.of)) { s in
                    let on = s.on()
                    Button { if s.leaves { NotchController.shared.close() }; s.run(); Theme.tap(); tools.touch() } label: {
                        VStack(spacing: 4) { Image(systemName: s.symbol).font(.system(size: 17)).frame(height: 20); Text(s.name).font(.system(size: 9.5)).lineLimit(1).minimumScaleFactor(0.8) }.frame(maxWidth: .infinity).padding(.vertical, store.c.switches.count > 6 ? 6 : 13).padding(.horizontal, 2)
                    }.buttonStyle(PressStyle(on: on, radius: 12)).help(s.name).accessibilityValue(on ? "On" : "Off")
                }
            }.frame(maxHeight: .infinity, alignment: .center)
        }
    }
}

struct StatsWidget: View {
    var body: some View {
        Card {
            TimelineView(.periodic(from: .now, by: 2)) { _ in
                let m = Meters.shared, net = m.network()
                VStack(spacing: 10) {
                    HStack(spacing: 8) { ring("CPU", m.cpu()); ring("GPU", m.gpu() ?? 0); ring("RAM", m.ram(), color: m.pressure() > 2 ? .red : m.pressure() > 1 ? .orange : Theme.accent).help("RAM in use by everything on this Mac, not storage. A high number is normal; the ring turns orange or red when the Mac runs short.") }
                    HStack { Label(rate(net.0), systemImage: "arrow.down"); Spacer(minLength: 2); Label(rate(net.1), systemImage: "arrow.up") }.font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(maxHeight: .infinity)
            }
        }
    }
    private func ring(_ t: String, _ v: Int, color: Color? = nil) -> some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(.white.opacity(0.12), lineWidth: 5)
                Circle().trim(from: 0, to: CGFloat(min(100, v)) / 100).stroke(color ?? (v > 85 ? Color.red : v > 65 ? .orange : Theme.accent), style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                Text("\(v)").font(.system(size: 13, weight: .semibold)).monospacedDigit()
            }.frame(maxWidth: 48, maxHeight: 48).animation(Theme.still ? nil : .easeOut(duration: 0.4), value: v)
            Text(t).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .ignore).accessibilityLabel(t).accessibilityValue("\(v) percent")
    }
}

struct MirrorWidget: View {
    @State private var on = false
    var body: some View {
        Card(pad: on ? 0 : 10) {
            if on { Mirror().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay(alignment: .topTrailing) { IconButton("xmark", "Turn camera off") { on = false }.padding(8) } } else {
                Hint("web.camera", "See yourself before a call", "Turn On") { AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { on = ok; if !ok { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) } } } }
            }
        }
    }
}
/// The camera runs only while this is on screen. Nothing is recorded.
struct Mirror: NSViewRepresentable {
    final class V: NSView {
        let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "stow.mirror")
        init() {
            super.init(frame: .zero)
            let l = AVCaptureVideoPreviewLayer(session: session); l.videoGravity = .resizeAspectFill
            layer = l; wantsLayer = true
            queue.async { [session] in
                guard let d = AVCaptureDevice.default(for: .video), let i = try? AVCaptureDeviceInput(device: d), session.canAddInput(i) else { return }
                session.addInput(i); session.startRunning()
                if let c = l.connection, c.isVideoMirroringSupported { c.automaticallyAdjustsVideoMirroring = false; c.isVideoMirrored = true }
            }
        }
        required init?(coder: NSCoder) { nil }
        func stop() { queue.async { [session] in session.stopRunning() } }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
    static func dismantleNSView(_ v: V, coordinator: ()) { v.stop() }
}

// MARK: Time and text

struct TimerWidget: View {
    @ObservedObject var t = Tools.shared
    @ObservedObject var store = Store.shared
    var body: some View {
        Card {
            if t.ends != nil {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    VStack(spacing: 7) {
                        Text(t.phase == .timer ? "Timer" : t.phase == .focus ? "Focus \(t.round)" : "Break").font(.system(size: 11, weight: .semibold)).foregroundStyle(t.color)
                        Text(clockTime(t.left.rounded(.up))).font(.system(size: 28, weight: .semibold)).monospacedDigit().contentTransition(.numericText())
                        ProgressView(value: min(1, max(0, 1 - t.left / max(1, t.total)))).tint(t.color)
                        HStack(spacing: 6) { pill("+1 min") { t.extend(1) }; if t.phase != .timer { pill("Skip") { t.next() } }; pill("Stop") { t.cancel() } }
                    }
                }.frame(maxHeight: .infinity)
            } else {
                VStack(spacing: 7) {
                    Button { t.focus() } label: { Label("Focus \(Int(store.c.focusMinutes)) min", systemImage: "brain.head.profile").font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 8) }.buttonStyle(PressStyle(on: true))
                    LazyVGrid(columns: [GridItem(spacing: 6), GridItem(spacing: 6), GridItem()], spacing: 6) { ForEach([1, 5, 10, 15, 30, 60], id: \.self) { m in pill("\(m)m") { t.countdown(Double(m)) }.accessibilityLabel("\(m) minutes") } }
                }.frame(maxHeight: .infinity)
            }
        }
    }
    private func pill(_ s: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Text(s).font(.system(size: 11, weight: .medium)).frame(maxWidth: .infinity).padding(.vertical, 6) }.buttonStyle(PressStyle(radius: 9)) }
}

struct NotchNotes: View {
    private static let file = Store.folder.appendingPathComponent("notes.txt")
    @State private var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    @FocusState private var focus: Bool
    var body: some View {
        Card(pad: 8) {
            TextEditor(text: $text).font(.system(size: 13)).scrollContentBackground(.hidden).scrollIndicators(.never).focused($focus)
                .overlay(alignment: .topLeading) { if text.isEmpty { Text("Quick note…").foregroundStyle(.secondary).padding(.horizontal, 5).allowsHitTesting(false) } }
        }.simultaneousGesture(TapGesture().onEnded { NotchController.shared.takeKeyboard(); focus = true })
            .onChange(of: text) { _, t in
                do { try t.write(to: Self.file, atomically: true, encoding: .utf8); try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path) } catch { log("note not saved: \(error)") }
            }
    }
}

struct TodoWidget: View {
    @ObservedObject var store = Store.shared
    @State private var new = ""
    @FocusState private var focus: Bool
    var body: some View {
        Card(pad: 8) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    TextField("Add a to-do", text: $new).textFieldStyle(.plain).font(.system(size: 12)).focused($focus).onSubmit { let t = new.trimmingCharacters(in: .whitespaces); if !t.isEmpty { store.c.todos.insert(Todo(text: t), at: 0) }; new = ""; focus = true }
                    if store.c.todos.contains(where: \.done) { IconButton("checkmark", "Remove finished", size: 18) { store.c.todos.removeAll(where: \.done) } }
                }.padding(.horizontal, 8).padding(.vertical, 6).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous)).simultaneousGesture(TapGesture().onEnded { NotchController.shared.takeKeyboard(); focus = true })
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(store.c.todos) { t in
                            Button { if let i = store.c.todos.firstIndex(where: { $0.id == t.id }) { store.c.todos[i].done.toggle(); Theme.tap() } } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 7) { Image(systemName: t.done ? "checkmark.circle.fill" : "circle").foregroundStyle(t.done ? Theme.accent : .white.opacity(0.4)); Text(t.text).strikethrough(t.done).opacity(t.done ? 0.45 : 1).lineLimit(2).multilineTextAlignment(.leading); Spacer(minLength: 0) }.font(.system(size: 12)).padding(.vertical, 3).padding(.horizontal, 4).contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityValue(t.done ? "Done" : "Open").contextMenu { Button("Delete") { store.c.todos.removeAll { $0.id == t.id } } }
                        }
                    }
                }
            }
        }
    }
}
