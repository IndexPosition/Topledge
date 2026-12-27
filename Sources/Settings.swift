import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    static let pane = PaneModel()
    final class PaneModel: ObservableObject { @Published var id = "home" }

    static func show(_ pane: String? = nil) {
        if let pane, panes.contains(where: { $0.id == pane }) { Self.pane.id = pane }
        let s = shared
        if s.window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 700), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "\(appName) Settings"; w.isReleasedWhenClosed = false; w.delegate = s
            let v = NSHostingView(rootView: SettingsView(pane: Self.pane)); v.sizingOptions = [.minSize]
            w.contentView = v
            w.center(); w.setFrameAutosaveName("Settings")
            s.window = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        s.window?.makeKeyAndOrderFront(nil)
        Engine.shared.refresh()
    }
    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory); Store.shared.save() }

    struct Pane { let id: String, title: String, symbol: String, color: Color, about: String }
    static let groups: [(String, [Pane])] = [
        ("", [Pane(id: "home", title: "Home", symbol: "house.fill", color: .blue, about: "Everything at a glance"), Pane(id: "general", title: "General", symbol: "gearshape.fill", color: .gray, about: "Start, icon and accent color")]),
        ("Menu Bar", [
            Pane(id: "reveal", title: "Show & Hide", symbol: "eye.fill", color: .mint, about: "When hidden items show, and when they go"),
            Pane(id: "items", title: "Menu Bar Items", symbol: "menubar.rectangle", color: .blue, about: "Drag what you do not need out of the way"),
            Pane(id: "bar", title: "Second Bar", symbol: "rectangle.bottomthird.inset.filled", color: .indigo, about: "The strip that shows hidden items"),
            Pane(id: "look", title: "Appearance", symbol: "paintpalette.fill", color: .pink, about: "Color and shape of the menu bar"),
            Pane(id: "widgets", title: "Custom Items", symbol: "plus.square.fill", color: .teal, about: "Your own menu bar items"),
        ]),
        ("Top of the Screen", [
            Pane(id: "notch", title: "Notch", symbol: "rectangle.topthird.inset.filled", color: .black, about: "Music, files and tools at the top of the screen"),
            Pane(id: "shelf", title: "Shelf", symbol: "tray.full.fill", color: .orange, about: "A place to put files down while you drag"),
            Pane(id: "command", title: "Command Bar", symbol: "magnifyingglass", color: .purple, about: "Find any item, and what you copied"),
        ]),
        ("Automation", [
            Pane(id: "profiles", title: "Profiles", symbol: "rectangle.stack.fill", color: .cyan, about: "Different setups for different places"),
            Pane(id: "triggers", title: "Triggers", symbol: "bolt.fill", color: .yellow, about: "Change things when something happens"),
            Pane(id: "hotkeys", title: "Hotkeys", symbol: "keyboard.fill", color: .gray, about: "Shortcuts that work everywhere"),
            Pane(id: "automation", title: "Links & Scripts", symbol: "applescript.fill", color: .brown, about: "Control \(appName) from other apps"),
        ]),
        ("\(appName)", [
            Pane(id: "permissions", title: "Permissions", symbol: "lock.shield.fill", color: .green, about: "What macOS lets \(appName) do"),
            Pane(id: "updates", title: "Updates", symbol: "arrow.triangle.2.circlepath", color: .blue, about: "New versions, and new versions of macOS"),
        ]),
    ]
    static let panes = groups.flatMap(\.1)
}

struct PaneIcon: View {
    let pane: SettingsWindow.Pane, size: CGFloat
    var body: some View {
        Image(systemName: pane.symbol).font(.system(size: size * 0.52, weight: .medium)).foregroundStyle(.white).frame(width: size, height: size)
            .background(pane.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

struct SettingsView: View {
    @ObservedObject var pane: SettingsWindow.PaneModel
    @ObservedObject var store = Store.shared
    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { pane.id }, set: { pane.id = $0 ?? pane.id })) {
                ForEach(SettingsWindow.groups, id: \.0) { g in
                    SwiftUI.Section(g.0) { ForEach(g.1, id: \.id) { p in Label { Text(p.title) } icon: { PaneIcon(pane: p, size: 20) }.tag(p.id) } }
                }
            }.frame(minWidth: 215).toolbar(removing: .sidebarToggle).navigationSplitViewColumnWidth(min: 215, ideal: 215, max: 260)
        } detail: {
            VStack(spacing: 0) {
                if let p = SettingsWindow.panes.first(where: { $0.id == pane.id }) {
                    HStack(spacing: 12) {
                        PaneIcon(pane: p, size: 38)
                        VStack(alignment: .leading, spacing: 1) { Text(p.title).font(.title2.weight(.semibold)); Text(p.about).font(.callout).foregroundStyle(.secondary) }
                        Spacer()
                    }.padding(.horizontal, 22).padding(.top, 8).padding(.bottom, 4).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                }
                content.frame(maxHeight: .infinity)
            }.navigationTitle("")
        }.frame(minWidth: 800, minHeight: 660)
    }
    @ViewBuilder private var content: some View {
        switch pane.id {
        case "home": HomePane()
        case "reveal": RevealPane()
        case "items": ItemsPane()
        case "bar": BarPane()
        case "look": LookPane()
        case "notch": NotchPane()
        case "shelf": ShelfPane()
        case "profiles": ProfilesPane()
        case "triggers": TriggersPane()
        case "widgets": WidgetsPane()
        case "command": CommandPane()
        case "hotkeys": HotkeysPane()
        case "permissions": PermissionsPane()
        case "updates": UpdatesPane()
        case "automation": AutomationPane()
        default: GeneralPane()
        }
    }
}

/// The parts of the app side by side: on or off, what they do, how to call them.
struct HomePane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let p = engine.problem { banner(p, "Details") { SettingsWindow.pane.id = "updates" } }
                if !engine.trusted { banner("Accessibility is off, so hidden items cannot be opened for you.", "Allow…") { SettingsWindow.pane.id = "permissions" } }
                HStack(alignment: .top, spacing: 14) {
                    part("Menu Bar", "menubar.rectangle", .blue, $store.c.menuBar, "\(engine.items.filter { store.c.section($0.id) != .visible }.count) of \(engine.items.count) items put away", "Click an empty part of the menu bar to see them.", "toggle", "items", "Choose Items…")
                    part("Notch", "rectangle.topthird.inset.filled", .black, $store.c.notch, "\(store.c.notchPages.count) tabs, \(store.c.notchPages.map(\.widgets.count).reduce(0, +)) widgets", "Rest the pointer at the top middle of any screen.", "notch", "notch", "Arrange…")
                    part("Shelf", "tray.full.fill", .orange, $store.c.shelf, "\(Shelves.shared.notch.s.items.count) items in the notch, \(Shelves.shared.recent.count) recent shelves", "Shake the pointer while you drag a file.", "shelf", "shelf", "Options…")
                }.fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 14) {
                    Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) { Text("Command Bar").font(.headline); Note("One search for menu bar items, shelf actions, notch tabs, tools and what you copied. Type 12 for a 12-minute timer.") }
                    Spacer(); HotkeyField(action: "command"); Button("Open") { CommandBar.shared.show() }
                }.padding(16).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 10) {
                    Text("They work together").font(.headline)
                    tip("tray.and.arrow.down", "Drag a file near the notch: it opens on your shelf, with instant actions beside it.")
                    tip("menubar.arrow.up.rectangle", "Hold a file over the menu bar icon and a shelf opens under it.")
                    tip("slider.horizontal.3", "Press the sliders button in the notch to remove, move or add widgets right there.")
                    tip("option", "Hold ⌥ while you open a shelf’s ••• menu for the actions you used last.")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }.padding(20)
        }
    }
    private func tip(_ s: String, _ t: String) -> some View { HStack(alignment: .firstTextBaseline, spacing: 10) { Image(systemName: s).foregroundStyle(Theme.accent).frame(width: 20); Text(t).fixedSize(horizontal: false, vertical: true) } }
    private func banner(_ t: String, _ b: String, _ f: @escaping () -> Void) -> some View { HStack { Label(t, systemImage: "exclamationmark.triangle.fill"); Spacer(); Button(b, action: f) }.padding(12).background(.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 12, style: .continuous)) }
    private func part(_ t: String, _ sym: String, _ color: Color, _ on: Binding<Bool>, _ facts: String, _ how: String, _ key: String, _ pane: String, _ button: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack { Image(systemName: sym).font(.system(size: 17, weight: .medium)).foregroundStyle(.white).frame(width: 36, height: 36).background(color.gradient, in: RoundedRectangle(cornerRadius: 10, style: .continuous)); Spacer(); Toggle(t, isOn: on).labelsHidden().toggleStyle(.switch) }
            Text(t).font(.title3.weight(.semibold)); Text(facts).font(.callout).foregroundStyle(.secondary); Text(how).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            HStack { Text("Hotkey").foregroundStyle(.secondary); HotkeyField(action: key) }; Button(button) { SettingsWindow.pane.id = pane }
        }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(.quaternary.opacity(on.wrappedValue ? 0.6 : 0.25), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct NotchPane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    static let symbols = ["house.fill", "tray.full.fill", "menubar.rectangle", "wrench.and.screwdriver.fill", "note.text", "square.grid.2x2.fill", "music.note", "calendar", "star.fill", "bolt.fill", "briefcase.fill", "gamecontroller.fill", "book.fill", "heart.fill", "globe", "timer"]
    @State private var part = "open"          // one long page made every slider in it slow
    var body: some View {
        VStack(spacing: 0) {
            Picker("Part", selection: $part) { Text("Opening & Look").tag("open"); Text("Tabs & Widgets").tag("tabs"); Text("Notices").tag("notices") }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420).padding(.top, 4)
            Form { switch part { case "tabs": tabs; case "notices": notices; default: opening } }.formStyle(.grouped).id(part)
        }
    }
    @ViewBuilder private var opening: some View {
            SwiftUI.Section {
                Toggle("Use the notch", isOn: $store.c.notch)
                Picker("Displays", selection: $store.c.notchDisplays) { Text("All displays").tag("all"); Text("Only displays with a notch").tag("notch") }
                Toggle("Open when the pointer rests on it", isOn: $store.c.notchHover)
                if store.c.notchHover { SmoothSlider(value: $store.c.notchDelay, in: 0...1) { Text("Delay: \($0, specifier: "%.2f") s") } }
                Toggle("Two-finger swipes: down opens, sideways changes the tab", isOn: $store.c.notchSwipe)
                LabeledContent("Hotkey") { HotkeyField(action: "notch") }
                Note("On a monitor without a notch, push the pointer against the middle of the top edge.")
            }
            SwiftUI.Section("Look") {
                SmoothSlider(value: $store.c.notchSize, in: 0.85...1.4) { Text("Size: \(Int(($0 * 100).rounded()))%") }
                Toggle("See-through glass", isOn: $store.c.notchGlass)
                Toggle("Tap the trackpad when something snaps", isOn: $store.c.notchHaptics)
            }
    }
    @ViewBuilder private var tabs: some View {
            SwiftUI.Section("Tabs and widgets") {
                ForEach($store.c.notchPages) { $p in page($p) }
                HStack {
                    Button("Add Tab") { store.c.notchPages.append(NotchPage(widgets: ["launcher"])) }
                    Spacer()
                    Button("Try It") { NotchController.shared.toggle() }
                    Button("Reset to Default") { store.c.notchPages = NotchPage.defaults }.disabled(store.c.notchPages == NotchPage.defaults)
                }
                Note("Wider widgets take more of a tab. You can also change this in the notch itself with the sliders button.")
            }
            SwiftUI.Section("Switches widget") {
                ForEach(Switch.all) { s in Toggle(isOn: has($store.c.switches, s.id)) { Label(s.name, systemImage: s.symbol) } }
            }
            SwiftUI.Section("Focus rounds") {
                Stepper("Focus for \(Int(store.c.focusMinutes)) minutes", value: $store.c.focusMinutes, in: 5...120, step: 5)
                Stepper("Break for \(Int(store.c.breakMinutes)) minutes", value: $store.c.breakMinutes, in: 1...60)
            }
            SwiftUI.Section("World Clock") {
                ForEach(store.c.clocks, id: \.self) { z in HStack { Text(ClocksWidget.city(z)); Spacer(); RemoveButton("Remove \(ClocksWidget.city(z))") { store.c.clocks.removeAll { $0 == z } } } }
                CityPicker(taken: store.c.clocks).equatable()
            }
    }
    @ViewBuilder private var notices: some View {
            SwiftUI.Section("Beside the notch") {
                Toggle("Music that is playing", isOn: $store.c.notchMedia)
                Toggle("Meetings, a minute before they start", isOn: $store.c.notchMeetings)
                Toggle("Charger and low battery", isOn: $store.c.notchPower)
                Toggle("Headphones and speakers that connect", isOn: $store.c.notchDevices)
                Toggle("Volume and brightness, instead of the macOS display", isOn: $store.c.notchKeys).disabled(!engine.trusted)
                Note("Music and timers stay visible only beside a real notch; elsewhere they would cover menus. The volume and brightness option needs Accessibility. Keys for displays and speakers that \(appName) cannot control keep working as before.")
            }
    }
    private func page(_ p: Binding<NotchPage>) -> some View {
        let id = p.wrappedValue.id, i = store.c.notchPages.firstIndex { $0.id == id } ?? 0, w = p.wrappedValue.widgets, free = 6 - WidgetKind.weight(w)
        func swap(_ d: Int) { if store.c.notchPages.indices.contains(i + d) { store.c.notchPages.swapAt(i, i + d) } }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu { ForEach(Self.symbols, id: \.self) { s in Button { p.wrappedValue.symbol = s } label: { Image(systemName: s) } } } label: { Image(systemName: p.wrappedValue.symbol) }.fixedSize().accessibilityLabel("Symbol")
                TextField("Name", text: p.name).labelsHidden()
                Button { swap(-1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).accessibilityLabel("Move tab up")
                Button { swap(1) } label: { Image(systemName: "chevron.down") }.disabled(i == store.c.notchPages.count - 1).accessibilityLabel("Move tab down")
                Button { store.c.notchPages.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.disabled(store.c.notchPages.count == 1).accessibilityLabel("Delete tab")
            }
            GeometryReader { g in
                let unit = (g.size.width - 30) / 6
                HStack(spacing: 6) {
                    ForEach(w, id: \.self) { x in
                        if let k = WidgetKind.of(x) {
                            Menu {
                                Button("Move Left") { if let a = w.firstIndex(of: x), a > 0 { p.wrappedValue.widgets.swapAt(a, a - 1) } }
                                Button("Move Right") { if let a = w.firstIndex(of: x), a < w.count - 1 { p.wrappedValue.widgets.swapAt(a, a + 1) } }
                                Divider(); Button("Remove") { p.wrappedValue.widgets.removeAll { $0 == x } }
                            } label: { Label(k.name, systemImage: k.symbol).font(.callout).lineLimit(1).foregroundStyle(.white).frame(width: unit * CGFloat(k.weight) + 6 * CGFloat(k.weight - 1), height: 40).background(.black.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous)) }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help(k.about)
                        }
                    }
                    if free > 0 {
                        Menu { ForEach(WidgetKind.fitting(p.wrappedValue)) { k in Button { p.wrappedValue.widgets.append(k.id) } label: { Label("\(k.name): \(k.about)", systemImage: k.symbol) } } } label: { Image(systemName: "plus").frame(maxWidth: .infinity, minHeight: 40).background(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [4]))).contentShape(Rectangle()) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Add a widget")
                    }
                }
            }.frame(height: 40)
        }.padding(.vertical, 4)
    }
}

/// 400 cities, built once and not again for every other change in the pane.
struct CityPicker: View, Equatable {
    let taken: [String]
    private static let all = TimeZone.knownTimeZoneIdentifiers.filter { $0.contains("/") }
    var body: some View {
        Menu("Add a city") { ForEach(Self.regions, id: \.0) { r in Menu(r.0) { ForEach(r.1.filter { !taken.contains($0) }, id: \.self) { z in Button(ClocksWidget.city(z)) { Store.shared.c.clocks.append(z) } } } } }.fixedSize()
    }
    private static let regions = Dictionary(grouping: all) { String($0.prefix { $0 != "/" }) }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
}
/// Follows the pointer by itself and hands its value on when the pointer rests or lets go, so a big pane is not drawn again for every pixel.
struct SmoothSlider<L: View>: View {
    @Binding var value: Double
    let range: ClosedRange<Double>, step: Double?, label: (Double) -> L
    @State private var live: Double?
    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil, @ViewBuilder label: @escaping (Double) -> L) { _value = value; self.range = range; self.step = step; self.label = label }
    var body: some View {
        let v = Binding(get: { live ?? value }, set: { live = $0 })
        Group {
            if let step { Slider(value: v, in: range, step: step) { text(v.wrappedValue) } onEditingChanged: { done($0) } } else { Slider(value: v, in: range) { text(v.wrappedValue) } onEditingChanged: { done($0) } }
        }.task(id: live) { if let l = live, (try? await Task.sleep(for: .milliseconds(120))) != nil { value = l } }
    }
    /// Always the same width: a label that grows by a digit makes macOS lay out the whole pane again.
    private func text(_ v: Double) -> some View { label(v).monospacedDigit().lineLimit(1).frame(width: 140, alignment: .leading) }
    private func done(_ on: Bool) { if !on, let l = live { value = l; live = nil } }
}

/// A toggle for "is this in the list".
func has(_ l: Binding<[String]>, _ id: String) -> Binding<Bool> { Binding(get: { l.wrappedValue.contains(id) }, set: { on in if !on { l.wrappedValue.removeAll { $0 == id } } else if !l.wrappedValue.contains(id) { l.wrappedValue.append(id) } }) }
struct RemoveButton: View { let t: String, f: () -> Void; init(_ t: String, _ f: @escaping () -> Void) { self.t = t; self.f = f }; var body: some View { Button(action: f) { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel(t) } }

struct ShelfPane: View {
    @ObservedObject var store = Store.shared
    @State private var dropover = false
    var body: some View {
        Form {
            if store.c.shelf, store.c.shelfShake, dropover {
                Label("Dropover is running too, so a shake can open two shelves. Quit one of them, or turn the shake off here.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            SwiftUI.Section("Open a shelf") {
                Toggle("Use shelves", isOn: $store.c.shelf)
                Toggle("Shake the pointer while dragging", isOn: $store.c.shelfShake)
                if store.c.shelfShake { Picker("Shake", selection: $store.c.shelfShakeLevel) { Text("Gentle").tag(1); Text("Normal").tag(2); Text("Firm").tag(3) }.pickerStyle(.segmented) }
                Picker("Or hold a key while dragging", selection: $store.c.shelfModifier) { Text("Off").tag("none"); Text("⌥ Option").tag("option"); Text("⇧ Shift").tag("shift"); Text("⌘ Command").tag("command") }
                Picker("Other shelves open", selection: $store.c.shelfPlace) { Text("At the pointer").tag("pointer"); Text("Left").tag("left"); Text("Right").tag("right"); Text("Top").tag("top"); Text("Bottom").tag("bottom") }
                LabeledContent("New shelf") { HotkeyField(action: "shelf") }
                LabeledContent("New shelf from clipboard") { HotkeyField(action: "shelfClipboard") }
                LabeledContent("Screenshot to shelf") { HotkeyField(action: "shelfScreenshot") }
                Note("Also: drop on the notch, hold a file over the menu bar icon, Services › Add to Shelf in any app, or a script.")
            }
            SwiftUI.Section("Behavior") {
                Toggle("Always copy: the original stays where it is", isOn: $store.c.shelfCopy)
                Toggle("Remove items once they are dragged out", isOn: $store.c.shelfRemove)
                Toggle("Close a shelf when it is empty", isOn: $store.c.shelfCloseEmpty)
                Toggle("Keep text plain, without fonts and colors", isOn: $store.c.shelfPlain)
                Picker("Double-click", selection: $store.c.shelfDoubleClick) { Text("Opens the item").tag("open"); Text("Quick Look").tag("quicklook"); Text("Shows it in Finder").tag("finder") }
            }
            SwiftUI.Section("Instant actions") {
                ForEach(0..<4, id: \.self) { i in
                    Picker("Tile \(i + 1)", selection: Binding(get: { store.c.shelfTiles.indices.contains(i) ? store.c.shelfTiles[i] : "" }, set: { v in
                        var t = store.c.shelfTiles + Array(repeating: "", count: max(0, 4 - store.c.shelfTiles.count)); t[i] = v; var seen = Set<String>(); store.c.shelfTiles = t.filter { !$0.isEmpty && seen.insert($0).inserted }
                    })) { Text("None").tag(""); ForEach((ShelfActions.all + ShelfActions.own).filter { $0.sub == nil }) { Label($0.name, systemImage: $0.symbol).tag($0.id) } }
                }
                Note("Drop straight onto these while you drag. The first three also show in the notch.")
            }
            SwiftUI.Section("Menu") {
                DisclosureGroup("Actions shown first") { ForEach(ShelfActions.all + ShelfActions.own) { a in Toggle(isOn: has($store.c.shelfMenu, a.id)) { Label(a.name, systemImage: a.symbol) } } }
                Note("Everything else stays one step away under All Actions.")
            }
            folders("Favorite folders", $store.c.shelfPlaces, "Offered in Copy To and Move To.", "Add")
            folders("Watched folders", $store.c.shelfFolders, "New files there open on a shelf. Useful for screenshots.", "Watch")
            SwiftUI.Section("No shake in these apps") {
                ForEach(store.c.shelfExclude, id: \.self) { b in HStack { Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier: b).map { FileManager.default.displayName(atPath: $0.path) } ?? b); Spacer(); RemoveButton("Remove") { store.c.shelfExclude.removeAll { $0 == b } } } }
                Button("Add App…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.application]; p.directoryURL = URL(fileURLWithPath: "/Applications"); p.prompt = "Add"
                    if p.runModal() == .OK, let u = p.url, let b = Bundle(url: u)?.bundleIdentifier, !store.c.shelfExclude.contains(b) { store.c.shelfExclude.append(b) }
                }
            }
            SwiftUI.Section("Your actions") {
                ForEach($store.c.shelfActions) { $a in
                    HStack {
                        TextField("Name", text: $a.name).labelsHidden().frame(width: 130)
                        TextField("Command", text: $a.script, prompt: Text("e.g. for f in \"$@\"; do …; done")).labelsHidden().font(.body.monospaced())
                        Button { let id = a.id; store.c.shelfActions.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.buttonStyle(.plain).accessibilityLabel("Delete action")
                    }
                }
                Button("Add Action") { store.c.shelfActions.append(ShelfAction()) }
                Note("A shell command for the files on a shelf. They arrive as \"$@\"; file paths it prints are added to the shelf.")
            }
            SwiftUI.Section("Keys, after a click on a shelf") { Note("Space: Quick Look   ⌘V: add clipboard   ⌘C: copy   ⌘A: select all   ↩: rename   ⌫: take off the shelf   ⌘⌫: move to Trash   ⌘Z: bring back a cleared shelf   ⌘W: close") }
        }.formStyle(.grouped).onAppear { dropover = !NSRunningApplication.runningApplications(withBundleIdentifier: "me.damir.dropover-mac").isEmpty }
    }
    private func folders(_ t: String, _ l: Binding<[String]>, _ note: String, _ prompt: String) -> some View {
        SwiftUI.Section(t) {
            ForEach(l.wrappedValue, id: \.self) { f in HStack { Label((f as NSString).abbreviatingWithTildeInPath, systemImage: "folder"); Spacer(); RemoveButton("Remove folder") { l.wrappedValue.removeAll { $0 == f } } } }
            Button("Add Folder…") {
                let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = prompt
                if p.runModal() == .OK, let u = p.url, !l.wrappedValue.contains(u.path) { l.wrappedValue.append(u.path) }
            }
            Note(note)
        }
    }
}

struct UpdatesPane: View {
    @ObservedObject var store = Store.shared
    @State private var checks: [Check] = []
    @State private var copied = false
    var body: some View {
        Form {
            SwiftUI.Section("\(appName)") {
                LabeledContent("Version", value: Compat.version)
                if Compat.repo.isEmpty { Note("This copy was built from source. To update it, run ./build.sh --install in the source folder.") } else {
                    Toggle("Check for updates once a day", isOn: $store.c.autoUpdate)
                    Button("Check Now") { Compat.checkForUpdate() }
                }
            }
            SwiftUI.Section("macOS") {
                LabeledContent("This Mac", value: Compat.macOS)
                LabeledContent("Tested up to", value: Compat.tested)
                ForEach(checks) { c in
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: c.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(c.ok ? .green : .orange)
                        VStack(alignment: .leading) { Text(c.name); if !c.ok { Note(c.effect) } }
                    }.accessibilityElement(children: .combine).accessibilityValue(c.ok ? "Works" : "Broken")
                }
                HStack { Button("Check Again") { checks = Compat.run() }; Button(copied ? "Copied" : "Copy Repair Prompt") { Compat.copyPrompt(); copied = true } }
                Note("\(appName) checks itself after every macOS update and tells you if something broke. The repair prompt is a guide plus a report from this Mac: paste it into a coding assistant opened in \(appName)’s source folder.")
            }
        }.formStyle(.grouped).onAppear { checks = Compat.run() }
    }
}

struct Note: View { let s: String; init(_ s: String) { self.s = s }; var body: some View { Text(s).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) } }

struct HexPicker: View {
    let title: String
    @Binding var hex: String
    var body: some View { ColorPicker(title, selection: Binding(get: { Color(hex: hex) }, set: { hex = NSColor($0).hex })) }
}

struct GeneralPane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var message = ""
    var body: some View {
        Form {
            if let p = engine.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if !engine.trusted { HStack { Label("Accessibility is off: hidden items cannot be opened for you.", systemImage: "exclamationmark.triangle.fill"); Spacer(); Button("Fix…") { SettingsWindow.pane.id = "permissions" } } }
            SwiftUI.Section {
                Toggle("Open at login", isOn: Binding(get: { login }, set: { on in
                    do { try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister() } catch { message = error.localizedDescription }
                    login = SMAppService.mainApp.status == .enabled
                }))
                Picker("Menu bar icon", selection: $store.c.icon) {
                    ForEach(["ellipsis.circle", "ellipsis", "chevron.left.2", "circle.fill", "tray.full", "archivebox", "cube.box", "snowflake", "sparkles", "eye"], id: \.self) { Label(($0.split(separator: ".").first ?? "").capitalized, systemImage: $0).tag($0) }
                }
            }
            SwiftUI.Section("Accent color") {
                HStack(spacing: 8) {
                    ForEach(Theme.shelfColors, id: \.self) { h in
                        Button { store.c.accent = h } label: { Circle().fill(h.isEmpty ? AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center)) : AnyShapeStyle(Color(hex: h))).frame(width: 20, height: 20).padding(3).overlay(Circle().strokeBorder(.primary, lineWidth: store.c.accent == h ? 2 : 0)) }.buttonStyle(.plain).help(h.isEmpty ? "Same as macOS" : "").accessibilityLabel(h.isEmpty ? "Same as macOS" : Theme.shelfColorNames[Theme.shelfColors.firstIndex(of: h)!])
                    }
                    Spacer(); HexPicker(title: "Other", hex: $store.c.accent)
                }
                Note("Used in the notch, on shelves and in the Command Bar.")
            }
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
        }.formStyle(.grouped)
    }
}

struct RevealPane: View {
    @ObservedObject var store = Store.shared
    @State private var spacing = Spacing.current
    var body: some View {
        Form {
            SwiftUI.Section { Toggle("Hide menu bar items", isOn: $store.c.menuBar) }
            SwiftUI.Section("Show hidden items") {
                Picker("Show them in", selection: $store.c.revealIn) {
                    Text("Automatic: Second Bar on displays with a notch").tag("auto"); Text("Second Bar").tag("bar"); Text("Menu bar").tag("menubar")
                }
                Toggle("When clicking an empty part of the menu bar", isOn: $store.c.clickEmpty)
                Toggle("When hovering over an empty part of the menu bar", isOn: $store.c.hover)
                if store.c.hover { SmoothSlider(value: $store.c.hoverDelay, in: 0...1.5) { Text("Hover delay: \($0, specifier: "%.2f") s") } }
                Toggle("When scrolling or swiping in the menu bar", isOn: $store.c.scroll)
                Toggle("Swap: hide visible items while hidden ones show", isOn: $store.c.swap)
                Toggle("Hide the front app’s menus to make room", isOn: $store.c.hideAppMenus)
                Note("The last two apply when items show in the menu bar itself. Clicks and hovers on empty space need Accessibility.")
            }
            SwiftUI.Section("Hide again") {
                Picker("Strategy", selection: $store.c.rehide) {
                    Text("Smart: when you click elsewhere").tag("smart"); Text("After a delay").tag("timed"); Text("When the front app changes").tag("focus"); Text("Never").tag("never")
                }
                if store.c.rehide == "timed" { Stepper("After \(Int(store.c.rehideAfter)) seconds", value: $store.c.rehideAfter, in: 1...120) }
            }
            SwiftUI.Section("Menu bar item spacing") {
                Picker("Spacing", selection: Binding(get: { spacing }, set: { spacing = $0; Spacing.set($0) })) { ForEach(Spacing.presets, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.segmented)
                HStack { Note("Apps pick this up when they restart. System items may need a log out."); Spacer(); Button("Restart Menu Bar Apps…") { Spacing.restartApps() } }
            }
        }.formStyle(.grouped)
    }
}

enum Spacing {
    /// A value set earlier by hand or by another app stays available as "Current".
    static let presets: [(String, Int)] = {
        let p = [("Default", -1), ("Small", 8), ("Tiny", 4), ("None", 0)], now = current
        return p.contains { $0.1 == now } ? p : [("Current (\(now))", now)] + p
    }()
    static let keys = ["NSStatusItemSpacing", "NSStatusItemSelectionPadding"]
    static var current: Int { CFPreferencesCopyValue(keys[0] as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) as? Int ?? -1 }
    static func set(_ v: Int) {
        for k in keys { CFPreferencesSetValue(k as CFString, v < 0 ? nil : v as CFNumber, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost) }
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }
    /// Only background (menu bar only) apps: never quits something with documents open.
    static func restartApps() {
        let ids = Set(Engine.shared.items.map(\.id))
        let apps = NSWorkspace.shared.runningApplications.filter { a in a.activationPolicy == .accessory && ids.contains(a.bundleIdentifier ?? "") && !(a.bundleIdentifier ?? "").hasPrefix("com.apple.") && a.bundleURL?.path.hasPrefix("/Applications/") == true }
        let al = NSAlert()
        al.messageText = "Restart \(apps.count) menu bar apps?"
        al.informativeText = apps.compactMap(\.localizedName).sorted().joined(separator: ", ")
        al.addButton(withTitle: "Restart"); al.addButton(withTitle: "Cancel")
        guard !apps.isEmpty, al.runModal() == .alertFirstButtonReturn else { return }
        for a in apps {
            guard let url = a.bundleURL, a.terminate() else { continue }
            func reopen(_ tries: Int) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if a.isTerminated { let c = NSWorkspace.OpenConfiguration(); c.activates = false; NSWorkspace.shared.openApplication(at: url, configuration: c) } else if tries > 0 { reopen(tries - 1) }
                }
            }
            reopen(20)
        }
    }
}

struct ItemsPane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    var body: some View { GeometryReader { g in content.frame(width: g.size.width, height: g.size.height) } }   // long lists must scroll, not grow the window
    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Profile: \(store.c.profile.name)").foregroundStyle(.secondary)
                Spacer()
                Picker("New apps start in", selection: $store.c.newItemSection) { ForEach(Section.allCases) { Text($0.title).tag($0) } }.fixedSize()
                Button { engine.refreshIcons(); engine.refresh() } label: { Label("Refresh Icons", systemImage: "arrow.clockwise") }
            }
            HStack(alignment: .top, spacing: 12) { ForEach(Section.allCases) { column($0) } }
            Note("Drag items between columns; the order in a column is the order in the Second Bar. To reorder the menu bar itself, hold ⌘ and drag icons there. macOS 27 hides whole apps, so an app’s icons stay together.")
        }.padding()
    }
    private func column(_ s: Section) -> some View {
        let rank = Dictionary(store.c.profile.order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let list = engine.items.filter { store.c.section($0.id) == s }.enumerated()
            .sorted { (rank[$0.element.id] ?? 999, $0.offset) < (rank[$1.element.id] ?? 999, $1.offset) }.map(\.element)
        return VStack(alignment: .leading, spacing: 6) {
            Text(s.title).font(.headline)
            ScrollView {
                VStack(spacing: 4) { ForEach(list) { row($0, s) } }.frame(maxWidth: .infinity).padding(6)
            }
            .frame(maxHeight: .infinity)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
            .dropDestination(for: String.self) { ids, _ in ids.forEach { move($0, to: s, before: nil) }; return true }
        }
    }
    private func row(_ i: BarItem, _ s: Section) -> some View {
        HStack(spacing: 8) {
            IconView(image: engine.icons["\(i.id)#0"] ?? engine.appIcon(i.id), size: 18).frame(width: 30)
            Text(i.name).lineLimit(1).truncationMode(.middle)
            if i.parts.count > 1 { Text("×\(i.parts.count)").foregroundStyle(.secondary) }
            Spacer(minLength: 0)
            if !i.manageable { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("This app runs from outside the Applications folder. macOS hides it whenever anything is hidden.") }
            Menu("") { ForEach(Section.allCases) { t in Button("Move to \(t.title)") { move(i.id, to: t, before: nil) } } }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Move \(i.name)")
        }
        .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 7))
        .draggable(i.id)
        .dropDestination(for: String.self) { ids, _ in ids.forEach { move($0, to: s, before: i.id) }; return true }
    }
    private func move(_ id: String, to s: Section, before: String?) {
        guard engine.items.contains(where: { $0.id == id }), id != before else { return }
        var p = store.c.profile
        p.sections[id] = s
        var o = p.order + engine.items.map(\.id).filter { !p.order.contains($0) }
        o.removeAll { $0 == id }
        o.insert(id, at: before.flatMap { o.firstIndex(of: $0) } ?? o.count)
        p.order = o
        store.c.profile = p
    }
}

struct BarPane: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            Picker("Position", selection: $store.c.barPosition) { Text("Below the \(appName) icon").tag("icon"); Text("At the mouse pointer").tag("mouse"); Text("Center").tag("center"); Text("Right edge").tag("right") }
            Picker("Background", selection: $store.c.barFill) { Text("Match menu bar").tag("menubar"); Text("Liquid Glass").tag("glass"); Text("Color").tag("solid"); Text("Gradient").tag("gradient") }
            if ["solid", "gradient"].contains(store.c.barFill) { HexPicker(title: "Color", hex: $store.c.barColor1) }
            if store.c.barFill == "gradient" { HexPicker(title: "Second color", hex: $store.c.barColor2) }
            SmoothSlider(value: $store.c.barIconSize, in: 14...36) { _ in Text("Icon size") }
            SmoothSlider(value: $store.c.barSpacing, in: 0...20) { _ in Text("Spacing") }
            SmoothSlider(value: $store.c.barRadius, in: 0...30) { _ in Text("Corner radius") }
            Toggle("Show names", isOn: $store.c.barLabels)
            Toggle("Use the real menu bar icons", isOn: $store.c.barRealIcons)
            Note("Real icons and matching the menu bar’s color need Screen Recording. Without it \(appName) shows app icons on glass.")
            Button("Preview") { BarController.shared.show(always: true) }
        }.formStyle(.grouped)
    }
}

struct LookPane: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            if Styler.covered {
                HStack {
                    Label("macOS is drawing its own menu bar background over your style. Turn off “Show menu bar background”.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Spacer()
                    Button("Open Settings…") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!) }
                }
            }
            Toggle("Different style in Dark Mode", isOn: $store.c.profile.separateDark)
            editor(store.c.profile.separateDark ? "Light Mode" : "Style", $store.c.profile.look)
            if store.c.profile.separateDark { editor("Dark Mode", $store.c.profile.darkLook) }
            Note("Styles belong to the profile “\(store.c.profile.name)”. Split needs Accessibility to know where menus end and items begin.")
        }.formStyle(.grouped)
    }
    private func editor(_ t: String, _ l: Binding<Look>) -> some View {
        SwiftUI.Section(t) {
            Picker("Fill", selection: l.fill) { Text("None").tag("none"); Text("Glass").tag("glass"); Text("Color").tag("solid"); Text("Gradient").tag("gradient") }.pickerStyle(.segmented)
            Picker("Shape", selection: l.shape) { Text("Full").tag("full"); Text("Rounded").tag("rounded"); Text("Split pills").tag("split") }.pickerStyle(.segmented)
            if ["solid", "gradient"].contains(l.wrappedValue.fill) { HexPicker(title: "Color", hex: l.color1) }
            if l.wrappedValue.fill == "gradient" { HexPicker(title: "Second color", hex: l.color2) }
            SmoothSlider(value: l.borderWidth, in: 0...4, step: 0.5) { _ in Text("Border") }
            if l.wrappedValue.borderWidth > 0 { HexPicker(title: "Border color", hex: l.borderColor) }
            SmoothSlider(value: l.inset, in: 0...8, step: 1) { _ in Text("Inset") }
            Toggle("Shadow", isOn: l.shadow)
        }
    }
}

struct ProfilesPane: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            ForEach($store.c.profiles) { $p in
                SwiftUI.Section {
                    HStack {
                        TextField("Name", text: $p.name)
                        if store.c.profile.id == p.id { Text("Active").foregroundStyle(.green) } else { Button("Use") { AppDelegate.shared.useProfile(p.id) } }
                        Button("Duplicate") { var n = p; n.id = UUID().uuidString; n.name += " copy"; n.display = ""; store.c.profiles.append(n) }
                        if store.c.profiles.count > 1 {
                            Button(role: .destructive) { let id = p.id, active = store.c.profile.id; store.c.profiles.removeAll { $0.id == id }; store.c.active = active; store.c.hotkeys["profile:\(id)"] = nil } label: { Image(systemName: "trash") }.accessibilityLabel("Delete profile")
                        }
                    }
                    Picker("Use when this display connects", selection: $p.display) {
                        Text("None").tag("")
                        ForEach(Array(Set(NSScreen.screens.map(\.localizedName) + [p.display])).filter { !$0.isEmpty }.sorted(), id: \.self) { Text($0).tag($0) }
                    }
                    LabeledContent("Hotkey") { HotkeyField(action: "profile:\(p.id)") }
                }
            }
            Button("New Profile") { store.c.profiles.append(Profile(name: "Profile \(store.c.profiles.count + 1)")) }
            Note("A profile holds which items are visible or hidden, their order in the Second Bar, and the menu bar style. Triggers can switch profiles too.")
        }.formStyle(.grouped)
    }
}

struct TriggersPane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    var body: some View {
        Form {
            ForEach($store.c.triggers) { $t in
                SwiftUI.Section {
                    HStack {
                        Toggle("", isOn: $t.enabled).labelsHidden()
                        TextField("Name", text: $t.name).labelsHidden()
                        Button(role: .destructive) { let id = t.id; store.c.triggers.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.accessibilityLabel("Delete trigger")
                    }
                    if t.conditions.count > 1 { Picker("Match", selection: $t.matchAll) { Text("All conditions").tag(true); Text("Any condition").tag(false) } }
                    ForEach($t.conditions) { $c in
                        HStack {
                            Picker("", selection: $c.negate) { Text("If").tag(false); Text("If not").tag(true) }.labelsHidden().fixedSize()
                            Picker("", selection: $c.kind) { ForEach(Condition.kinds, id: \.0) { Text($0.1).tag($0.0) } }.labelsHidden().fixedSize()
                            if let h = Condition.kinds.first(where: { $0.0 == c.kind })?.2, !h.isEmpty { TextField("", text: $c.value, prompt: Text(h)).labelsHidden() }
                            Spacer()
                            if t.conditions.count > 1 { Button { let id = c.id; t.conditions.removeAll { $0.id == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove condition") }
                        }
                    }
                    Button("Add Condition") { t.conditions.append(Condition()) }
                    LabeledContent("Show items") {
                        Menu(t.showItems.isEmpty ? "None" : t.showItems.map { id in engine.items.first { $0.id == id }?.name ?? id }.joined(separator: ", ")) {
                            ForEach(engine.items) { i in
                                Toggle(i.name, isOn: Binding(get: { t.showItems.contains(i.id) }, set: { on in if on { t.showItems.append(i.id) } else { t.showItems.removeAll { $0 == i.id } } }))
                            }
                        }.fixedSize()
                    }
                    Picker("Switch to profile", selection: $t.profile) { Text("None").tag(""); ForEach(store.c.profiles) { Text($0.name).tag($0.id) } }
                    Toggle("Show all hidden items when it starts", isOn: $t.reveal)
                }
            }
            Button("New Trigger") { store.c.triggers.append(Trigger()) }
            Note("Items show and profiles apply while the conditions hold, then go back. Wi-Fi names need Location access, which macOS asks for when you add such a condition.")
        }.formStyle(.grouped)
    }
}

struct WidgetsPane: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            ForEach($store.c.widgets) { $w in
                SwiftUI.Section {
                    HStack {
                        Toggle("", isOn: $w.enabled).labelsHidden()
                        TextField("Name", text: $w.name).labelsHidden()
                        Button(role: .destructive) { let id = w.id; store.c.widgets.removeAll { $0.id == id } } label: { Image(systemName: "trash") }.accessibilityLabel("Delete item")
                    }
                    Picker("Shows", selection: $w.source) { ForEach(Widget.sources, id: \.0) { Text($0.1).tag($0.0) } }
                    if w.source == "spacer" { SmoothSlider(value: $w.width, in: 1...120) { _ in Text("Width") } } else {
                        TextField("SF Symbol", text: $w.symbol, prompt: Text("e.g. cpu, bolt.fill, folder"))
                        if w.source != "symbol" { TextField(w.source == "text" ? "Text or emoji" : w.source == "date" ? "Format" : "Label", text: $w.text, prompt: Text(w.source == "date" ? "EEE d MMM HH:mm" : "")) }
                    }
                    if w.source == "script" { TextField("Command", text: $w.script, prompt: Text("First output line is shown")).font(.body.monospaced()) }
                    if !["text", "symbol", "spacer"].contains(w.source) { Stepper("Update every \(Int(w.interval)) s", value: $w.interval, in: 1...3600) }
                    Picker("On click", selection: $w.action) { ForEach(Widget.actions, id: \.0) { Text($0.1).tag($0.0) } }
                    if let h = Widget.actions.first(where: { $0.0 == w.action })?.2, !h.isEmpty { TextField(h, text: $w.actionValue) }
                }
            }
            HStack {
                Menu("Add") {
                    ForEach(Widget.sources, id: \.0) { s in
                        Button(s.1) {
                            var w = Widget(name: s.1, source: s.0)
                            w.symbol = ["cpu": "cpu", "gpu": "cpu.fill", "ram": "memorychip", "disk": "internaldrive", "netDown": "arrow.down", "netUp": "arrow.up", "nowPlaying": "music.note", "calendar": "calendar", "symbol": "star.fill"][s.0] ?? ""
                            if s.0 == "text" { w.text = "Work" }
                            if s.0 == "script" { w.script = "date +%H:%M" }
                            store.c.widgets.append(w)
                        }
                    }
                }.fixedSize()
                Note("Hold ⌘ and drag to place them in the menu bar.")
            }
        }.formStyle(.grouped)
    }
}

struct CommandPane: View {
    @ObservedObject var store = Store.shared
    var body: some View {
        Form {
            LabeledContent("Open Command Bar") { HotkeyField(action: "command") }
            Button("Open Now") { CommandBar.shared.show() }
            SwiftUI.Section("Clipboard history") {
                Toggle("Remember what I copy", isOn: $store.c.clipboard)
                if store.c.clipboard {
                    Stepper("Keep \(store.c.clipboardLimit) entries", value: $store.c.clipboardLimit, in: 10...500, step: 10)
                    Button("Clear History") { Clipboard.shared.clear() }
                }
                Note("Kept in memory only and gone when \(appName) quits. Entries that password managers mark as secret are skipped. macOS may ask to allow pasting; choose Always Allow in System Settings › Privacy & Security › Paste from Other Apps.")
            }
        }.formStyle(.grouped)
    }
}

struct HotkeysPane: View {
    @ObservedObject var store = Store.shared
    @ObservedObject var engine = Engine.shared
    var body: some View {
        Form {
            SwiftUI.Section("\(appName)") {
                ForEach([("toggle", "Show or hide hidden items"), ("toggleAll", "Show or hide all items"), ("bar", "Toggle Second Bar"), ("command", "Toggle Command Bar"), ("notch", "Open or close the notch"), ("shelf", "New shelf"), ("shelfClipboard", "New shelf from clipboard"), ("shelfScreenshot", "Screenshot to shelf"), ("settings", "Open settings")], id: \.0) { a in LabeledContent(a.1) { HotkeyField(action: a.0) } }
            }
            SwiftUI.Section("Tools") { ForEach(Switch.all.filter { !["shelf", "bar", "screenshot"].contains($0.id) }) { x in LabeledContent(x.name) { HotkeyField(action: "switch:" + x.id) } } }
            SwiftUI.Section("Profiles") { ForEach(store.c.profiles) { p in LabeledContent(p.name) { HotkeyField(action: "profile:\(p.id)") } } }
            SwiftUI.Section("Open a menu bar item") { ForEach(engine.items) { i in LabeledContent(i.name) { HotkeyField(action: "item:\(i.id)") } } }
        }.formStyle(.grouped)
    }
}

struct PermissionsPane: View {
    @ObservedObject var engine = Engine.shared
    @State private var screen = CGPreflightScreenCaptureAccess()
    var body: some View {
        Form {
            row("Accessibility", "Finds menu bar items and opens hidden ones for you. Hiding works without it.", engine.trusted) {
                AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
                open("Privacy_Accessibility")
            }
            row("Screen Recording (optional)", "Shows real menu bar icons instead of app icons. Pictures stay on this Mac.", screen) { CGRequestScreenCaptureAccess(); open("Privacy_ScreenCapture") }
            Note("macOS applies Screen Recording after \(appName) restarts.")
            Button("Restart \(appName)") { AppDelegate.restart() }
        }.formStyle(.grouped)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            screen = CGPreflightScreenCaptureAccess()
            if AXIsProcessTrusted() != engine.trusted { engine.refresh() }
        }
    }
    private func open(_ a: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(a)")!) }
    private func row(_ t: String, _ d: String, _ ok: Bool, _ f: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(ok ? .green : .orange).font(.title2)
            VStack(alignment: .leading) { Text(t); Note(d) }
            Spacer()
            if !ok { Button("Allow…", action: f) }
        }
    }
}

struct AutomationPane: View {
    @ObservedObject var store = Store.shared
    @State private var message = ""
    var body: some View {
        Form {
            SwiftUI.Section("Links") {
                Text("stow://toggle   show   show-all   hide   bar   search   notch   shelf\nstow://profile/Name   stow://settings").font(.body.monospaced()).textSelection(.enabled)
            }
            SwiftUI.Section("AppleScript") {
                Text("tell application \"\(appName)\"\n  show hidden items\n  hide items\n  use profile \"Work\"\n  open item \"Wi-Fi\"\n  add to shelf \"/Users/me/file.pdf\"\n  start timer \"12\"\nend tell").font(.body.monospaced()).textSelection(.enabled)
            }
            SwiftUI.Section("Shortcuts and Siri") { Note("In the Shortcuts app, add the action “Open URLs” with one of the links above, for example stow://toggle. Name the shortcut, and Siri can run it by that name. To open an item, use the action “Run AppleScript”.") }
            SwiftUI.Section("Settings file") {
                HStack {
                    Button("Export…") {
                        let p = NSSavePanel(); p.nameFieldStringValue = "\(appName) settings.json"; p.allowedContentTypes = [.json]
                        guard p.runModal() == .OK, let u = p.url else { return }
                        store.save()
                        do { try Data(contentsOf: store.url).write(to: u); message = "Exported." } catch { message = error.localizedDescription }
                    }
                    Button("Import…") {
                        let p = NSOpenPanel(); p.allowedContentTypes = [.json]
                        guard p.runModal() == .OK, let u = p.url else { return }
                        guard let d = try? Data(contentsOf: u), (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["profiles"] is [Any], var c = try? decodeConfig(d) else { message = "That is not a \(appName) settings file."; return }
                        let cmds = c.commands
                        if !cmds.isEmpty {
                            let a = NSAlert(); a.messageText = "This file contains \(cmds.count) \(cmds.count == 1 ? "command or app" : "commands or apps") that could run on your Mac"
                            // all of it, in full: a harmless start could hide the rest
                            let sc = NSTextView.scrollableTextView(); sc.frame = NSRect(x: 0, y: 0, width: 420, height: 180)
                            if let t = sc.documentView as? NSTextView { t.string = cmds.joined(separator: "\n\n"); t.isEditable = false; t.font = .monospacedSystemFont(ofSize: 11, weight: .regular) }
                            a.accessoryView = sc
                            a.addButton(withTitle: "Import Without Commands"); a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Import and Run Them")
                            switch a.runModal() { case .alertFirstButtonReturn: c.dropCommands(); case .alertThirdButtonReturn: break; default: return }
                        }
                        store.save(); let keep = Store.folder.appendingPathComponent("config.before-import.json")
                        do { try Data(contentsOf: store.url).write(to: keep, options: .atomic) } catch { message = error.localizedDescription; return }
                        store.c = c; message = "Imported. Your old settings are in \(keep.lastPathComponent)."
                    }
                    Text(message).foregroundStyle(.secondary)
                }
                Note("If a file contains commands, \(appName) lists them and asks before anything runs. Your scripts run with \(appName)’s permissions, so only use ones you trust.")
            }
        }.formStyle(.grouped)
    }
}
