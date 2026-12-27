import AppKit
import AVFoundation
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

// MARK: Data

struct ShelfItem: Codable, Identifiable, Equatable {
    var id = UUID()
    var file: URL?, link: URL?, text: String?, rich: Data?, at: Date? = Date()
    static func from(_ c: Clip) -> [ShelfItem] {
        if let t = c.text { return [ShelfItem(text: t)] }
        guard let d = c.image?.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) else { return [] }
        let u = Shelves.fresh("Image.png"); return (try? d.write(to: u)).map { [ShelfItem(file: u)] } ?? []
    }
    var name: String { file?.lastPathComponent ?? link?.absoluteString ?? String((text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)) }
    var writer: NSPasteboardWriting {
        if let u = file ?? link { return u as NSURL }
        guard let rich else { return (text ?? "") as NSString }
        let i = NSPasteboardItem(); i.setString(text ?? "", forType: .string); i.setData(rich, forType: .rtf); return i
    }
    var exists: Bool { file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true }
}
struct SavedShelf: Codable, Identifiable, Equatable {
    var id = UUID(), name = "", items: [ShelfItem] = [], date = Date()
    var color: String?, pinned: Bool?            // optional: files saved by 2.0 do not have them
    var title: String { !name.isEmpty ? name : items.isEmpty ? "Empty Shelf" : items.count == 1 ? String(items[0].name.prefix(40)) : "\(String(items[0].name.prefix(30))) + \(items.count - 1)" }
}

final class Shelf: ObservableObject, Identifiable {
    @Published var s: SavedShelf { didSet { if s != oldValue { Shelves.shared.changed() } } }
    @Published var grid = false
    @Published var busy = false
    @Published var message = ""
    @Published var picked: Set<UUID> = []
    weak var window: ShelfWindow?
    init(_ s: SavedShelf = SavedShelf()) { self.s = s }
    /// What an action works on: the selection, or everything.
    var target: [ShelfItem] { let p = s.items.filter { picked.contains($0.id) }; return p.isEmpty ? s.items : p }
    func add(_ new: [ShelfItem]) {
        var have = Set(s.items.compactMap(\.file))
        s.items += new.filter { $0.file.map { have.insert($0).inserted } ?? true }
        sort()
    }
    /// For work that took a while: if this shelf was closed meanwhile, the result goes to an open or new one.
    func deliver(_ new: [ShelfItem]) { if new.isEmpty { return }; if self === Shelves.shared.notch || window?.isOpen == true { add(new) } else { Shelves.shared.receive(new) } }
    func remove(_ ids: Set<UUID>) {
        s.items.removeAll { ids.contains($0.id) }; picked.subtract(ids)
        if s.items.isEmpty, Store.shared.c.shelfCloseEmpty, s.pinned != true { window?.close() }
    }
    func clear() { let all = s.items; s.items = []; picked = []; undo = all; say("Cleared. ⌘Z brings it back", 5) }
    private var undo: [ShelfItem] = []
    var canUndo: Bool { s.items.isEmpty && !undo.isEmpty }
    func undoClear() { if s.items.isEmpty, !undo.isEmpty { s.items = undo; undo = []; message = "" } }
    func replace(_ id: UUID, _ u: URL) { if let i = s.items.firstIndex(where: { $0.id == id }) { s.items[i].file = u } }
    func sort() {
        func size(_ i: ShelfItem) -> Int { i.file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0 }
        switch Store.shared.c.shelfSort {
        case "name": s.items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case "kind": s.items.sort { ($0.file?.pathExtension.lowercased() ?? "~", $0.name) < ($1.file?.pathExtension.lowercased() ?? "~", $1.name) }
        case "size": let z = Dictionary(s.items.map { ($0.id, size($0)) }, uniquingKeysWith: { a, _ in a }); s.items.sort { z[$0.id]! > z[$1.id]! }
        default: s.items.sort { ($0.at ?? .distantPast) < ($1.at ?? .distantPast) }
        }
    }
    func say(_ m: String, _ seconds: Double = 3) { message = m; DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { if self.message == m { self.message = "" } } }
}

/// All shelves: floating ones, the one in the notch, and the last few closed ones.
final class Shelves {
    static let shared = Shelves()
    /// Dropped pictures, promised files and results of actions live here until no shelf mentions them.
    static let folder: URL = { let u = Store.folder.appendingPathComponent("Shelf"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]); return u }()
    static func fresh(_ name: String) -> URL {
        let d = folder.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
    }
    private struct Saved: Codable { var notch = SavedShelf(), open: [SavedShelf] = [], recent: [SavedShelf] = [] }
    private var file: URL { Store.folder.appendingPathComponent("shelves.json") }
    let notch = Shelf()
    private var windows: [ShelfWindow] = []
    #if STOW_TEST
    var all: [ShelfWindow] { windows }
    #endif
    private(set) var recent: [SavedShelf] = []
    /// What the Command Bar works on: the newest floating shelf with something in it, else the notch's.
    var current: Shelf { windows.last { !$0.shelf.s.items.isEmpty }?.shelf ?? notch }
    private var pending: DispatchWorkItem?, loading = true
    private var watchers: [DispatchSourceFileSystemObject] = []

    func start() {
        var known = true
        if let d = try? Data(contentsOf: file) {
            do {
                let v = try JSONDecoder().decode(Saved.self, from: d)
                notch.s = v.notch; notch.s.items.removeAll { !$0.exists }
                recent = trimmed(v.open.filter { !$0.items.isEmpty } + v.recent)
            } catch { known = false; log("shelves unreadable, kept as shelves.broken.json: \(error)"); try? d.write(to: Store.folder.appendingPathComponent("shelves.broken.json")) }
        }
        loading = false
        if known { clean() }
        watch(); Drags.shared.start()
    }
    /// Only folders made here, a week old, that no shelf points into any more. To the Trash: a screenshot may exist nowhere else.
    private func clean() {
        let root = Self.folder.path + "/", files: [URL] = (recent + [notch.s]).flatMap(\.items).compactMap(\.file)
        let used = Set(files.filter { $0.path.hasPrefix(root) }.map { f in String(f.path.dropFirst(root.count).prefix { $0 != "/" }) })
        for u in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] where UUID(uuidString: u.lastPathComponent) != nil && !used.contains(u.lastPathComponent) {
            guard let d = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, Date().timeIntervalSince(d) > 7 * 86_400 else { continue }
            try? FileManager.default.trashItem(at: u, resultingItemURL: nil)
        }
    }
    func changed() {
        guard !loading else { return }
        pending?.cancel()
        let w = DispatchWorkItem { [self] in save() }
        pending = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    func save() {
        guard !loading else { return }
        do {
            try JSONEncoder().encode(Saved(notch: notch.s, open: windows.map(\.shelf.s), recent: recent)).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { log("shelves not saved: \(error)") }
    }

    /// Pinned shelves stay for good; of the others the last 12.
    private func trimmed(_ l: [SavedShelf]) -> [SavedShelf] { let pins = l.filter { $0.pinned == true }; return pins + l.filter { $0.pinned != true }.prefix(12) }
    private var place: NSPoint {
        let v = screenUnderMouse().visibleFrame, z = ShelfView.size(false)
        switch Store.shared.c.shelfPlace {
        case "left": return NSPoint(x: v.minX + z.width / 2 + 8, y: v.midY)
        case "right": return NSPoint(x: v.maxX - z.width / 2 - 8, y: v.midY)
        case "top": return NSPoint(x: v.midX, y: v.maxY - z.height / 2 - 8)
        case "bottom": return NSPoint(x: v.midX, y: v.minY + z.height / 2 + 8)
        default: return NSEvent.mouseLocation
        }
    }
    @discardableResult func new(_ items: [ShelfItem] = [], at p: NSPoint? = nil, name: String = "", tiles: Bool = false) -> ShelfWindow? {
        guard Store.shared.c.shelf else { NSSound.beep(); return nil }
        let w = ShelfWindow(Shelf(SavedShelf(name: name)), at: p ?? place, tiles: tiles && !Store.shared.c.shelfTiles.isEmpty)
        w.shelf.add(items)
        windows.append(w); changed()
        return w
    }
    func reopen(_ s: SavedShelf) {
        recent.removeAll { $0.id == s.id }
        var s = s; s.items.removeAll { !$0.exists }
        windows.append(ShelfWindow(Shelf(s), at: place)); changed()
    }
    func fromClipboard() { Drops.read(.general) { items in if items.isEmpty { NSSound.beep() } else { self.new(items) } } }
    func closed(_ w: ShelfWindow) {
        windows.removeAll { $0 === w }
        if !w.shelf.s.items.isEmpty { var s = w.shelf.s; s.date = Date(); recent = trimmed([s] + recent) }
        changed()
    }
    /// A shelf on a display that was unplugged moves to one that is left.
    func keepOnScreen() { windows.forEach { $0.keepOnScreen() } }
    /// macOS's own area picker; the picture lands on a shelf.
    func screenshot(into s: Shelf? = nil) {
        let u = Self.fresh("Screenshot \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")).png")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = Store.shared.c.shelf ? ["-i", "-x", u.path] : ["-i", "-x", "-c"]      // without shelves: to the clipboard
        p.terminationHandler = { _ in DispatchQueue.main.async {
            guard FileManager.default.fileExists(atPath: u.path) else { return }       // cancelled
            if let s { s.deliver([ShelfItem(file: u)]) } else { self.new([ShelfItem(file: u)]) }
        } }
        do { try p.run() } catch { log("screenshot: \(error)") }
    }
    /// The newest floating shelf, or a new one: for files that arrive from Services, scripts and links.
    func receive(_ items: [ShelfItem]) { if items.isEmpty || !Store.shared.c.shelf { return NSSound.beep() }; if let w = windows.last { w.shelf.add(items); w.show() } else { new(items) } }
    var hasEmptyOpen: Bool { windows.contains { $0.shelf.s.items.isEmpty } }

    // New files in a watched folder land on a shelf (screenshots, downloads).
    func watch() {
        watchers.forEach { $0.cancel() }; watchers = []
        guard Store.shared.c.shelf else { return }
        for path in Store.shared.c.shelfFolders {
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { log("cannot watch \(path)"); continue }
            func list() -> Set<String> { Set(((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).filter { n in !n.hasPrefix(".") && !["download", "crdownload", "part", "tmp"].contains((n as NSString).pathExtension) }) }
            var known = list(), wait: DispatchWorkItem?, shelf: ShelfWindow?
            let s = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            s.setEventHandler {
                wait?.cancel()
                let w = DispatchWorkItem {
                    let now = list(), new = now.subtracting(known); known = now
                    guard !new.isEmpty, new.count <= 50 else { return }
                    let items = new.sorted().map { ShelfItem(file: URL(fileURLWithPath: path).appendingPathComponent($0)) }
                    if let o = shelf, o.isOpen { o.shelf.add(items) } else {
                        let v = screenUnderMouse().visibleFrame
                        shelf = Shelves.shared.new(items, at: NSPoint(x: v.maxX - 130, y: v.minY + 150), name: (path as NSString).lastPathComponent)
                    }
                }
                wait = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
            }
            s.setCancelHandler { Darwin.close(fd) }
            s.resume(); watchers.append(s)
        }
    }
}

// MARK: Taking drops

enum Drops {
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { .init($0) }
    private static let queue: OperationQueue = { let q = OperationQueue(); q.qualityOfService = .userInitiated; return q }()
    /// Real files first, then files the other app writes on demand (Photos, Mail, browsers), then pictures, links and text.
    static func read(_ p: NSPasteboard, _ done: @escaping ([ShelfItem]) -> Void) {
        if let f = p.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !f.isEmpty { 
            // a mixed pile copied from a shelf also carries text and links
            let rest = (p.pasteboardItems ?? []).filter { !$0.types.contains(.fileURL) }.compactMap { i -> ShelfItem? in i.string(forType: .URL).flatMap(URL.init(string:)).map { ShelfItem(link: $0) } ?? i.string(forType: .string).map { ShelfItem(text: $0) } }
            return done(f.map { ShelfItem(file: $0.standardizedFileURL) } + rest)
        }
        if let r = p.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !r.isEmpty {
            for x in r { x.receivePromisedFiles(atDestination: Shelves.fresh("x").deletingLastPathComponent(), options: [:], operationQueue: queue) { u, err in
                DispatchQueue.main.async { if let err { log("promised file: \(err.localizedDescription)") } else { done([ShelfItem(file: u)]) } }
            } }
            return
        }
        // several notes and links at once, as copied from a shelf
        if let all = p.pasteboardItems, all.count > 1 {
            let items = all.compactMap { i -> ShelfItem? in if let u = i.string(forType: .URL).flatMap(URL.init(string:)) { return ShelfItem(link: u) }; return i.string(forType: .string).map { ShelfItem(text: $0) } }
            if items.count == all.count { return done(items) }
        }
        if let link = (p.readObjects(forClasses: [NSURL.self]) as? [URL])?.first(where: { !$0.isFileURL }) { return done([ShelfItem(link: link)]) }
        if let d = p.data(forType: .png) ?? p.data(forType: .tiff).flatMap({ NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }) {
            let u = Shelves.fresh("Picture \(Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")).png")
            do { try d.write(to: u); return done([ShelfItem(file: u)]) } catch { log("picture not kept: \(error)") }
        }
        if let s = p.string(forType: .string), !s.isEmpty { return done([ShelfItem(text: s, rich: Store.shared.c.shelfPlain ? nil : p.data(forType: .rtf))]) }
        done([])
    }
}

/// Hosts a SwiftUI view and accepts drops anywhere on it. `zone` names the target under a point (top-left origin).
final class DropHost: NSView {
    var onDrop: ([ShelfItem], String?) -> Void = { _, _ in }, onHover: (Bool, String?) -> Void = { _, _ in }, zone: (NSPoint) -> String? = { _ in nil }
    var onPointer: (Bool) -> Void = { _ in }, onTake: () -> Void = {}, accepts: () -> Bool = { true }
    init(_ v: some View) {
        super.init(frame: .zero)
        let h = NSHostingView(rootView: v); h.sizingOptions = []; h.autoresizingMask = [.width, .height]; h.frame = bounds
        addSubview(h); registerForDraggedTypes(Drops.types)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    override func mouseEntered(with e: NSEvent) { onPointer(true) }
    override func mouseExited(with e: NSEvent) { onPointer(false) }
    private func own(_ s: NSDraggingInfo) -> Bool { (s.draggingSource as? DragView)?.window === window }
    private func at(_ s: NSDraggingInfo) -> String? { let p = convert(s.draggingLocation, from: nil); return zone(NSPoint(x: p.x, y: bounds.height - p.y)) }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { onPointer(true); if own(s) || !accepts() { return [] }; s.draggingFormation = .pile; onHover(true, at(s)); return .copy }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { if own(s) || !accepts() { return [] }; onHover(true, at(s)); return .copy }
    override func draggingExited(_ s: NSDraggingInfo?) { onHover(false, nil); onPointer(false) }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard accepts() else { return false }
        // the pile flies to the middle of the shelf and shrinks into it
        s.animatesToDestination = true
        let end = NSRect(x: bounds.midX - 40, y: bounds.midY - 36, width: 80, height: 80)
        s.enumerateDraggingItems(options: [], for: self, classes: [NSPasteboardItem.self], searchOptions: [:]) { i, _, _ in
            let z = i.draggingFrame.size, k = 80 / max(z.width, z.height, 1); i.draggingFrame = NSRect(x: end.midX - z.width * k / 2, y: end.midY - z.height * k / 2, width: z.width * k, height: z.height * k)
        }
        let z = at(s); onTake(); onHover(false, nil)
        // from another shelf: the items themselves, so nothing is lost on the way over the pasteboard
        if let v = s.draggingSource as? DragView { onDrop(v.live.map { var i = $0; i.id = UUID(); return i }, z); Theme.tap(); return true }
        Drops.read(s.draggingPasteboard) { [weak self] i in if !i.isEmpty { self?.onDrop(i, z) } }; Theme.tap(); return true
    }
}

/// Watches drags anywhere: a shake opens a shelf at the pointer, coming near the notch opens the notch shelf.
final class Drags {
    static let shared = Drags()
    private let board = NSPasteboard(name: .drag)
    private var count = 0, path: [(t: Double, x: Double)] = [], fired = false, started = false
    private(set) var dragging = false
    func start() {
        guard !started else { return }
        started = true; count = board.changeCount
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged]) { [weak self] e in self?.event(e) }
    }
    private func event(_ e: NSEvent) {
        guard e.type == .leftMouseDragged else { count = board.changeCount; path = []; fired = false; dragging = false; return }
        // a changed drag pasteboard means something is being carried, not a text selection or a window
        guard board.changeCount != count else { return }
        dragging = true
        let c = Store.shared.c, p = NSEvent.mouseLocation
        NotchController.shared.dragged(p)
        guard c.shelf, !fired else { return }
        // onto our own menu bar icon: a shelf opens under it
        if let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }), let i = AppDelegate.shared.iconFrame(on: s), i.insetBy(dx: -4, dy: -2).contains(p) { fired = true; if !Shelves.shared.hasEmptyOpen { closeUnused(Shelves.shared.new(at: NSPoint(x: i.midX, y: i.minY - 160), tiles: true)) }; return }
        path.append((e.timestamp, p.x)); if path.count > 200 { path.removeFirst(100) }
        let flag: NSEvent.ModifierFlags? = ["option": .option, "shift": .shift, "command": .command][c.shelfModifier]
        guard c.shelfShake && isShake(path, level: c.shelfShakeLevel) || flag.map({ e.modifierFlags.contains($0) }) == true else { return }
        fired = true
        if let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, c.shelfExclude.contains(app) { return }
        if !Shelves.shared.hasEmptyOpen { 
            let v = (NSScreen.screens.first { NSMouseInRect(p, $0.frame, false) } ?? screenUnderMouse()).visibleFrame
            closeUnused(Shelves.shared.new(at: shelfSpot(pointer: p, size: ShelfView.size(false, tiles: !c.shelfTiles.isEmpty), in: v), tiles: true)); Theme.tap()
        }
    }
    /// A shelf opened by a drag goes away again when the drag ends somewhere else. `up`: the button was already up last time.
    private func closeUnused(_ w: ShelfWindow?, up: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak w] in
            guard let w, w.isOpen, !w.used, w.shelf.s.items.isEmpty else { return }
            let now = NSEvent.pressedMouseButtons & 1 == 0
            if now, up { w.close() } else { self.closeUnused(w, up: now) }
        }
    }
}

// MARK: Dragging out

/// The area of a shelf item (or the whole pile) you can drag, click and right-click.
struct DragArea: NSViewRepresentable {
    let shelf: Shelf, items: [ShelfItem]
    var pile = false
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ v: DragView, context: Context) {
        v.shelf = shelf; v.items = items; v.pile = pile
        v.toolTip = items.count == 1 ? items[0].name : nil
        v.setAccessibilityElement(true); v.setAccessibilityRole(.button); v.setAccessibilityLabel(items.count == 1 ? items[0].name : "\(items.count) items")
    }
}
final class DragView: NSView, NSDraggingSource {
    var shelf: Shelf?, items: [ShelfItem] = [], pile = false
    private var down: NSEvent?, carried: Set<UUID> = []
    private(set) var live: [ShelfItem] = []
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    /// A picked item stands for everything picked.
    private var group: [ShelfItem] { guard let s = shelf, !pile, let i = items.first, s.picked.contains(i.id) else { return items }; return s.target }
    override func mouseDown(with e: NSEvent) { down = e; window?.makeKey() }
    override func mouseUp(with e: NSEvent) {
        guard down != nil else { return }
        down = nil
        if e.clickCount == 2 {
            let c = Store.shared.c.shelfDoubleClick
            if pile, items.count > 1 { shelf?.window?.setGrid(true) } else if let s = shelf, let a = ShelfActions.of(c == "open" || ShelfActions.files(items).isEmpty ? "open" : c) { ShelfActions.perform(a, s, items, self) }
        } else { pick(more: !e.modifierFlags.isDisjoint(with: [.command, .shift])) }
    }
    private func pick(more: Bool) {
        guard let s = shelf, !pile, let i = items.first else { return }
        if more { if s.picked.remove(i.id) == nil { s.picked.insert(i.id) } } else { s.picked = s.picked == [i.id] ? [] : [i.id] }
    }
    override func accessibilityPerformPress() -> Bool { pick(more: false); return true }
    override func mouseDragged(with e: NSEvent) {
        guard let d = down, hypot(e.locationInWindow.x - d.locationInWindow.x, e.locationInWindow.y - d.locationInWindow.y) > 3 else { return }
        down = nil
        live = group.filter(\.exists)
        guard !live.isEmpty else { shelf?.say("The file is gone"); return NSSound.beep() }
        carried = Set(live.map(\.id))
        let at = convert(e.locationInWindow, from: nil)
        let session = beginDraggingSession(with: live.enumerated().map { n, i in
            let d = NSDraggingItem(pasteboardWriter: i.writer), o = CGFloat(min(n, 4)) * 4
            let m = Thumbs.quick(i), k = 72 / max(m.size.width, m.size.height, 1), z = NSSize(width: m.size.width * k, height: m.size.height * k)
            d.setDraggingFrame(NSRect(x: at.x - z.width / 2 + o, y: at.y - z.height / 2 - o, width: z.width, height: z.height), contents: m)
            return d
        }, event: d, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true; session.draggingFormation = .pile
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { Store.shared.c.shelfCopy ? [.copy, .link] : [.copy, .move, .link, .generic] }
    /// Global event monitors do not see our own drags: tell the notch, so a shelf can be carried there.
    func draggingSession(_ s: NSDraggingSession, movedTo p: NSPoint) { if !(window?.contentView is DropHost && shelf === Shelves.shared.notch) { NotchController.shared.dragged(p) } }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation o: NSDragOperation) {
        guard !o.isEmpty else { return }
        if Store.shared.c.shelfRemove || o.contains(.move) { shelf?.remove(carried) }
    }
    override func menu(for e: NSEvent) -> NSMenu? { shelf.map { ShelfActions.menu($0, group, self) } }
}

enum Thumbs {
    private static let cache = NSCache<NSURL, NSImage>()
    static func quick(_ i: ShelfItem) -> NSImage {
        if let f = i.file { return cache.object(forKey: f as NSURL) ?? NSWorkspace.shared.icon(forFile: f.path) }
        return NSImage(systemSymbolName: i.link != nil ? "link" : "text.quote", accessibilityDescription: nil)!.withSymbolConfiguration(.init(pointSize: 30, weight: .regular))!
    }
    static func load(_ i: ShelfItem) async -> NSImage? {
        guard let f = i.file else { return nil }
        if let c = cache.object(forKey: f as NSURL) { return c }
        guard let t = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: .init(fileAt: f, size: CGSize(width: 96, height: 96), scale: 2, representationTypes: .all)) else { return nil }
        cache.setObject(t.nsImage, forKey: f as NSURL); return t.nsImage
    }
}
struct Thumb: View {
    let item: ShelfItem, size: CGFloat
    @State private var image: NSImage?
    var body: some View {
        Group {
            if item.file != nil { Image(nsImage: image ?? Thumbs.quick(item)).resizable().aspectRatio(contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 4)) } else {
                VStack(spacing: 4) { Image(systemName: item.link != nil ? "link" : "text.quote"); Text(item.link?.host() ?? item.name).font(.system(size: 9)).lineLimit(3).multilineTextAlignment(.center) }
                    .padding(6).frame(width: size, height: size).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            }
        }.frame(width: size, height: size).task(id: item.file) { image = await Thumbs.load(item) }
    }
}

// MARK: Window

final class ShelfWindow {
    let shelf: Shelf, ui = UI()
    private let panel = Panel(level: .floating)
    final class UI: ObservableObject { @Published var over = false; @Published var zone: String?; @Published var tiles = false; @Published var tucked = false }
    private(set) var docked: NSRectEdge?, used = false       // used: something was dropped here, even if its file is still on the way
    private var away: DispatchWorkItem?, home = NSRect.zero, closing = false
    var isOpen: Bool { panel.isVisible && !closing }

    init(_ s: Shelf, at p: NSPoint, tiles: Bool = false) {
        shelf = s; ui.tiles = tiles; s.window = self
        let host = DropHost(ShelfView(shelf: s, ui: ui))
        host.zone = { [ui, weak host] p in ui.tiles ? ShelfView.tile(p, host?.bounds.size ?? .zero) : nil }
        host.onDrop = { [weak self] i, z in self?.dropped(i, z) }; host.onTake = { [weak self] in self?.used = true }
        host.onHover = { [ui] on, z in if ui.over != on { ui.over = on }; if ui.zone != z { ui.zone = z; if z != nil { Theme.tap() } } }
        host.onPointer = { [weak self] in self?.pointer($0) }
        panel.contentView = host; panel.isMovableByWindowBackground = true; panel.wantsKey = true; panel.becomesKeyOnlyIfNeeded = true
        panel.onKey = { [weak self] in self?.key($0) ?? false }
        let z = ShelfView.size(false, tiles: tiles)
        panel.setFrame(NSRect(x: p.x - z.width / 2, y: p.y - z.height / 2, width: z.width, height: z.height), display: true)
        keepOnScreen()
        panel.alphaValue = 0; panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = Theme.still ? 0 : 0.16; panel.animator().alphaValue = 1 }
    }
    private func dropped(_ i: [ShelfItem], _ zone: String?) {
        shelf.add(i)
        if ui.tiles { ui.tiles = false; resize() }
        if let zone, let a = ShelfActions.of(zone) { ShelfActions.perform(a, shelf, i, panel.contentView) }
    }
    /// Dragging the card moves the shelf. A docked one comes off the edge.
    func move(_ e: NSEvent) {
        let was = panel.frame.origin; panel.performDrag(with: e)
        let now = panel.frame.origin; guard was != now else { return }
        used = true; if docked != nil { away?.cancel(); docked = nil }
        clamp()
    }
    func setGrid(_ on: Bool) { shelf.grid = on; resize() }
    private func resize() {
        guard !ui.tucked else { return }
        let z = ShelfView.size(shelf.grid, tiles: ui.tiles), f = panel.frame, v = screen.visibleFrame
        // docked at the right edge: grow to the left
        let x = docked == .maxX ? f.maxX - z.width : docked == .minX ? f.minX : f.midX - z.width / 2
        let to = NSRect(x: min(max(x, v.minX), v.maxX - z.width), y: min(max(f.maxY - z.height, v.minY), v.maxY - z.height), width: z.width, height: z.height)
        if docked != nil { home = to }
        if Theme.still { return panel.setFrame(to, display: true) }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; $0.timingFunction = .init(controlPoints: 0.2, 0.9, 0.3, 1); panel.animator().setFrame(to, display: true) }
    }
    func keepOnScreen() {
        if let e = docked { let was = ui.tucked; ui.tucked = false; docked = nil; panel.setFrame(home, display: true); clamp(); docked = e; if was { tuck() } else { snap() }; return }
        clamp()
    }
    private var screen: NSScreen { let f = panel.frame, c = NSPoint(x: f.midX, y: f.midY); return NSScreen.screens.first { NSMouseInRect(c, $0.frame, false) } ?? screenUnderMouse() }
    private func clamp() {
        let f = panel.frame, v = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: min(max(f.minX, v.minX), v.maxX - f.width), y: min(max(f.minY, v.minY), v.maxY - f.height)))
    }
    func show() { panel.orderFrontRegardless(); if docked != nil { untuck() } }
    func close() {
        guard isOpen else { return }
        closing = true; away?.cancel(); Shelves.shared.closed(self)
        NSAnimationContext.runAnimationGroup({ $0.duration = Theme.still ? 0 : 0.12; panel.animator().alphaValue = 0 }) { [panel] in panel.orderOut(nil) }
    }

    // Docked: a slim tab at the screen edge, the whole shelf while the pointer is on it.
    func toggleDock() {
        if docked != nil { away?.cancel(); if ui.tucked { untuck() }; docked = nil; return }
        let s = screen.frame; docked = panel.frame.midX < s.midX ? .minX : .maxX
        snap(); later()
    }
    private func snap() { let v = screen.visibleFrame; var f = panel.frame; f.origin.x = docked == .minX ? v.minX : v.maxX - f.width; panel.setFrame(f, display: true, animate: !Theme.still); home = f }
    private func pointer(_ on: Bool) { guard docked != nil else { return }; if on { untuck() }; later() }      // later() keeps looking until the pointer is gone
    private func later() {
        away?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.docked != nil else { return }
            if self.panel.frame.contains(NSEvent.mouseLocation) || Engine.menuOpen() || NSEvent.pressedMouseButtons != 0 { return self.later() }
            self.tuck()
        }
        away = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: w)
    }
    private func tuck() {
        guard !ui.tucked else { return }
        home = panel.frame; ui.tucked = true
        panel.setFrame(NSRect(x: docked == .minX ? home.minX : home.maxX - 30, y: home.midY - 60, width: 30, height: 120), display: true)
    }
    private func untuck() { guard ui.tucked else { return }; ui.tucked = false; panel.setFrame(home, display: true); resize() }

    private func key(_ e: NSEvent) -> Bool {
        if panel.firstResponder is NSText { return false }                 // typing the name
        let cmd = e.modifierFlags.contains(.command), v = panel.contentView
        // removing needs a clear target: what is picked, or the only item there is
        let sure = !e.isARepeat && (!shelf.picked.isEmpty || shelf.s.items.count == 1)
        func act(_ id: String) { if e.isARepeat { return }; if let a = ShelfActions.of(id) { ShelfActions.perform(a, shelf, shelf.target, v) } }
        switch (cmd, e.keyCode) {
        case (true, 9): Drops.read(.general) { [weak self] in self?.shelf.add($0) }                                            // V
        case (true, 8): act("copy")                                                                                             // C
        case (true, 0): shelf.picked = Set(shelf.s.items.map(\.id)); setGrid(true)                                              // A
        case (true, 6): shelf.undoClear()                                                                                       // Z
        case (true, 13): close()                                                                                                // W
        case (true, 51): sure ? act("trash") : NSSound.beep()                                                                                           // ⌘⌫, as in Finder
        case (false, 49): act("quicklook")                                                                                      // Space
        case (false, 51), (false, 117): sure ? shelf.remove(Set(shelf.target.map(\.id))) : NSSound.beep()                                              // ⌫
        case (false, 36): act("rename")                                                                                         // ↩
        case (false, 53): shelf.picked.isEmpty ? close() : (shelf.picked = [])                                                  // esc
        default: return false
        }
        return true
    }
}

struct ShelfView: View {
    static let strip: CGFloat = 74
    static func size(_ grid: Bool, tiles: Bool = false) -> NSSize { grid ? NSSize(width: 416, height: 432) : NSSize(width: tiles ? 288 : 220, height: tiles ? 208 + strip : 228) }
    /// The drop target under a point; must match the row drawn in `body`.
    static func tile(_ p: NSPoint, _ size: NSSize) -> String? {
        let t = Store.shared.c.shelfTiles.compactMap(ShelfActions.of).prefix(4)
        guard !t.isEmpty, p.y > size.height - strip - 8, p.x > 8, p.x < size.width - 8 else { return nil }
        return t[min(t.count - 1, Int((p.x - 8) / ((size.width - 16) / CGFloat(t.count))))].id
    }
    @ObservedObject var shelf: Shelf
    @ObservedObject var ui: ShelfWindow.UI
    @ObservedObject var store = Store.shared
    private var tint: Color? { shelf.s.color.flatMap { $0.isEmpty ? nil : Color(hex: $0) } }
    var body: some View {
        if ui.tucked { tab } else { card.focusEffectDisabled(!NSApp.isFullKeyboardAccessEnabled) }
    }
    private var tab: some View {
        VStack(spacing: 6) { Image(systemName: "tray.full.fill").font(.system(size: 11)); Text("\(shelf.s.items.count)").font(.system(size: 11, weight: .bold)).monospacedDigit() }
            .foregroundStyle(tint == nil ? Color.primary : .white).frame(width: 24, height: 104)
            .background(tint ?? .clear, in: Capsule()).glassEffect(.regular, in: Capsule()).frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore).accessibilityLabel("Docked shelf, \(shelf.s.items.count) items")
    }
    @State private var shown = false
    @Environment(\.colorScheme) private var dark
    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous), over = ui.over && ui.zone == nil
        return Group { if shelf.grid { ShelfDetail(shelf: shelf) } else { pile } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).background { MoveArea(shelf: shelf) }
            .overlay(alignment: .top) { if !ui.tiles { Capsule().fill(.primary.opacity(0.28)).frame(width: 36, height: 4).padding(.top, 6).allowsHitTesting(false) } }
            .background((tint ?? .black).opacity(tint == nil ? dark == .dark ? 0.28 : 0 : 0.16), in: shape).glassEffect(.regular, in: shape)
            .overlay(shape.strokeBorder(over ? Theme.accent : (tint ?? .primary).opacity(tint == nil ? 0.14 : 0.55), lineWidth: over ? 3.5 : tint == nil ? 0.5 : 1.5))
            .shadow(color: .black.opacity(0.28), radius: 6, y: 3).padding(8)
            .scaleEffect(shown || Theme.still ? over ? 1.03 : 1 : 0.8).animation(Theme.still ? nil : .spring(response: 0.3, dampingFraction: 0.68), value: over)
            .onAppear { withAnimation(.spring(response: 0.32, dampingFraction: 0.68)) { shown = true } }
            .contextMenu { if shelf.s.items.isEmpty { Button("Add from Clipboard") { Drops.read(.general) { shelf.add($0) } }; Button("Shelf Settings…") { SettingsWindow.show("shelf") } } }
    }
    private var pile: some View {
        VStack(spacing: 6) {
            ShelfBody(shelf: shelf, grid: false).padding(.top, ui.tiles ? 0 : 20)
            if ui.tiles { tiles } else if !shelf.s.items.isEmpty { ShelfPill(shelf: shelf) }
        }.padding(12)
        .overlay(alignment: .topLeading) { if !ui.tiles { IconButton("xmark", "Close shelf", size: 28) { shelf.window?.close() }.padding(10) } }
        .overlay(alignment: .topTrailing) { if !ui.tiles, !shelf.s.items.isEmpty { MenuButton(shelf: shelf, symbol: "chevron.down").frame(width: 28, height: 28).background(.primary.opacity(0.09), in: Circle()).padding(10).help("Actions. Hold ⌥ for recent ones") } }
    }
    private var tiles: some View {
        HStack(spacing: 6) {
            ForEach(store.c.shelfTiles.compactMap(ShelfActions.of).prefix(4)) { a in
                VStack(spacing: 4) { Image(systemName: a.symbol).font(.system(size: 15)); Text(a.name).font(.system(size: 9, weight: .medium)).lineLimit(2).multilineTextAlignment(.center) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(ui.zone == a.id ? .white : .primary)
                    .background(ui.zone == a.id ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.primary.opacity(0.09)), in: RoundedRectangle(cornerRadius: 12, style: .continuous)).scaleEffect(ui.zone == a.id ? 1.05 : 1)
            }
        }.frame(height: Self.strip - 20).animation(.easeOut(duration: 0.12), value: ui.zone)
    }
}

struct ShelfBody: View {
    @ObservedObject var shelf: Shelf
    let grid: Bool
    var body: some View {
        let items = shelf.s.items
        if items.isEmpty {
            VStack(spacing: 8) { Image(systemName: "tray.and.arrow.down").font(.system(size: 28, weight: .light)); Text("Drop it here").font(.system(size: 13, weight: .medium)) }
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if grid {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 6) {
                    ForEach(items) { i in
                        let on = shelf.picked.contains(i.id)
                        VStack(spacing: 4) { Thumb(item: i, size: 56); Text(i.name).font(.system(size: 10)).lineLimit(1).truncationMode(.middle) }
                            .padding(6).frame(maxWidth: .infinity).background(on ? Theme.accent.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .opacity(i.exists ? 1 : 0.35).overlay(DragArea(shelf: shelf, items: [i]))
                    }
                }.padding(.vertical, 2)
            }
        } else {
            ZStack {
                let top = Array(items.suffix(4))
                ForEach(Array(top.enumerated()), id: \.element.id) { n, i in
                    let k = top.count - 1 - n       // 0 is on top
                    Thumb(item: i, size: 96).rotationEffect(.degrees([0, -7, 8, -13][k])).offset(x: [0, -5, 6, -2][k], y: [0, 2, 1, 4][k]).shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
                        .transition(.scale(scale: 1.35).combined(with: .opacity))
                }
            }.frame(width: 128, height: 116).overlay(DragArea(shelf: shelf, items: items, pile: true)).frame(maxWidth: .infinity, maxHeight: .infinity)      // around the pile the card moves the shelf
            .animation(Theme.still ? nil : .spring(response: 0.34, dampingFraction: 0.62), value: items.map(\.id))
        }
    }
}
struct ShelfFooter: View {
    @ObservedObject var shelf: Shelf
    var body: some View {
        let n = shelf.s.items.count, p = shelf.picked.count
        HStack(spacing: 6) {
            if shelf.busy { ProgressView().controlSize(.small) }
            Text(!shelf.message.isEmpty ? shelf.message : p > 0 ? "\(p) of \(n) selected" : n == 1 ? shelf.s.items[0].name : n == 0 ? "" : "\(n) items")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            MenuButton(shelf: shelf).frame(width: 24, height: 20).help("Actions. Hold ⌥ for recent ones")
        }
    }
}
/// The actions menu for the selection, or for everything on the shelf.
struct MenuButton: NSViewRepresentable {
    let shelf: Shelf
    var symbol = "ellipsis.circle"
    func makeCoordinator() -> C { C() }
    final class C: NSObject { var shelf: Shelf?; @objc func go(_ b: NSButton) { if let s = shelf { ShelfActions.menu(s, s.target, b).popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.maxY + 4), in: b) } } }
    func makeNSView(context: Context) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: "Actions")!.withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))!, target: context.coordinator, action: #selector(C.go(_:))); b.isBordered = false; return b
    }
    func updateNSView(_ b: NSButton, context: Context) { context.coordinator.shelf = shelf }
}

/// Lies behind everything on the card: what is not a button or a file moves the shelf.
struct MoveArea: NSViewRepresentable {
    let shelf: Shelf
    final class V: NSView {
        weak var shelf: Shelf?
        override func mouseDown(with e: NSEvent) { window?.makeKey(); shelf?.window?.move(e) }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.shelf = shelf }
}

/// What a file is, in a few words: "24 KB · 1200×800". Looked up once, off the main thread.
enum FileFacts {
    private static let cache = NSCache<NSURL, NSString>()
    static func size(_ u: URL) -> Int { (try? u.resourceValues(forKeys: [.totalFileSizeKey, .fileSizeKey])).flatMap { $0.totalFileSize ?? $0.fileSize } ?? 0 }
    static func of(_ u: URL) async -> String {
        if let c = cache.object(forKey: u as NSURL) { return c as String }
        let s = await Task.detached(priority: .utility) { () -> String in
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true, UTType(filenameExtension: u.pathExtension)?.conforms(to: .package) != true {
                let n = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles).count) ?? 0; return n == 1 ? "1 item" : "\(n) items"
            }
            var out = [size(u).formatted(.byteCount(style: .file))]
            let t = UTType(filenameExtension: u.pathExtension)
            if t?.conforms(to: .image) == true, let i = CGImageSourceCreateWithURL(u as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(i, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth], let h = p[kCGImagePropertyPixelHeight] { out.append("\(w)×\(h)") }
            if t?.conforms(to: .pdf) == true, let n = CGPDFDocument(u as CFURL)?.numberOfPages { out.append(n == 1 ? "1 page" : "\(n) pages") }
            if t?.conforms(to: .audiovisualContent) == true, let d = try? await AVURLAsset(url: u).load(.duration).seconds, d.isFinite { out.append(clockTime(d)) }
            return out.joined(separator: " · ")
        }.value
        cache.setObject(s as NSString, forKey: u as NSURL); return s
    }
}
extension Shelf {
    /// "3 images", "Report.pdf", "6 items"
    var summary: String {
        let i = s.items; if i.count == 1 { return i[0].name }
        let f = i.compactMap(\.file); guard f.count == i.count else { return "\(i.count) items" }
        let t = f.map { UTType(filenameExtension: $0.pathExtension) }
        func all(_ k: UTType) -> Bool { !t.isEmpty && t.allSatisfy { $0?.conforms(to: k) == true } }
        return "\(i.count) " + (all(.image) ? "images" : all(.pdf) ? "PDFs" : all(.audiovisualContent) ? "videos" : "files")
    }
}

/// Under the pile: what is on the shelf, and the way to the full list.
struct ShelfPill: View {
    @ObservedObject var shelf: Shelf
    var body: some View {
        Button { shelf.window?.setGrid(true) } label: {
            HStack(spacing: 5) {
                if shelf.busy { ProgressView().controlSize(.mini) }
                if shelf.s.pinned == true { Image(systemName: "pin.fill").font(.system(size: 9)) }
                Text(!shelf.message.isEmpty ? shelf.message : shelf.s.name.isEmpty ? shelf.summary : shelf.s.name).lineLimit(1).truncationMode(.middle).contentTransition(.numericText())
                if shelf.message.isEmpty { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).opacity(0.6) }
            }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 26)
        }.buttonStyle(PressStyle(radius: 13)).help("Show everything").animation(.easeOut(duration: 0.15), value: shelf.message)
    }
}

/// Everything on the shelf, as pictures or as a list.
struct ShelfDetail: View {
    @ObservedObject var shelf: Shelf
    @ObservedObject var store = Store.shared
    @AppStorage("shelfList") private var list = false
    @State private var bytes = 0
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                IconButton("chevron.left", "Back to the pile", size: 28) { shelf.window?.setGrid(false) }
                VStack(alignment: .leading, spacing: 0) {
                    TextField(shelf.summary, text: $shelf.s.name).textFieldStyle(.plain).font(.system(size: 13, weight: .semibold)).help("Click to name this shelf")
                    Text(line).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
                if shelf.busy { ProgressView().controlSize(.small) }
                Menu { Picker("Sort", selection: Binding(get: { store.c.shelfSort }, set: { store.c.shelfSort = $0; shelf.sort() })) { Text("Added").tag("added"); Text("Name").tag("name"); Text("Kind").tag("kind"); Text("Size").tag("size") }.pickerStyle(.inline) } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).background(.primary.opacity(0.09), in: Circle()).contentShape(Circle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Sort").accessibilityLabel("Sort")
                IconButton(list ? "square.grid.2x2" : "list.bullet", list ? "Show as pictures" : "Show as list", size: 28) { list.toggle() }
                MenuButton(shelf: shelf, symbol: "chevron.down").frame(width: 28, height: 28).background(.primary.opacity(0.09), in: Circle()).help("Actions. Hold ⌥ for recent ones")
            }
            if shelf.s.items.isEmpty { ShelfBody(shelf: shelf, grid: true) } else {
                ScrollView(showsIndicators: false) {
                    Group {
                    if list { LazyVStack(spacing: 2) { ForEach(shelf.s.items) { ShelfCell(shelf: shelf, item: $0, row: true) } } }
                    else { LazyVGrid(columns: Array(repeating: GridItem(spacing: 6), count: 3), spacing: 6) { ForEach(shelf.s.items) { ShelfCell(shelf: shelf, item: $0, row: false) } } }
                    }.frame(maxWidth: .infinity, minHeight: 354, alignment: .top).background { MoveArea(shelf: shelf) }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }.padding(12).task(id: shelf.s.items.map(\.id)) { let f = shelf.s.items.compactMap(\.file); bytes = await Task.detached { f.map(FileFacts.size).reduce(0, +) }.value }
    }
    private var line: String {
        if !shelf.message.isEmpty { return shelf.message }
        let n = shelf.s.items.count, p = shelf.picked.count
        return p > 0 ? "\(p) of \(n) selected" : [shelf.s.name.isEmpty ? "" : shelf.summary, bytes > 0 ? bytes.formatted(.byteCount(style: .file)) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
struct ShelfCell: View {
    @ObservedObject var shelf: Shelf
    let item: ShelfItem, row: Bool
    @State private var facts = ""
    @State private var over = false
    var body: some View {
        let on = shelf.picked.contains(item.id), l = row ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 5))
        l {
            Thumb(item: item, size: row ? 32 : 72)
            VStack(alignment: row ? .leading : .center, spacing: 1) {
                Text(item.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(facts.isEmpty ? " " : facts).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            }
            if row { Spacer(minLength: 0) }
        }
        .padding(8).frame(maxWidth: .infinity).background(on ? AnyShapeStyle(Theme.accent.opacity(0.35)) : AnyShapeStyle(.primary.opacity(over ? 0.08 : 0)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .opacity(item.exists ? 1 : 0.35).overlay(DragArea(shelf: shelf, items: [item]))
        .overlay(alignment: .topTrailing) { if over { IconButton("xmark", "Take off the shelf", size: 18) { shelf.remove([item.id]) }.background(.regularMaterial, in: Circle()).padding(5) } }
        .onHover { over = $0 }.task(id: item.file) { if let f = item.file { facts = await FileFacts.of(f) } else { facts = item.link != nil ? "Link" : "Text" } }
    }
}
