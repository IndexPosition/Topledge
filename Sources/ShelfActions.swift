import AppKit
import AVFoundation
import CryptoKit
import FoundationModels
import PDFKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers
import Vision

/// One thing a shelf can do. The same list feeds the menu, the drop targets, the Command Bar and the settings.
struct ShelfAct: Identifiable {
    enum Need { case any, file, image, video, document }
    let id: String, name: String, symbol: String, group: Int, need: Need
    let sub: ((Shelf, [ShelfItem], NSView?) -> [ShelfAct])?, run: (Shelf, [ShelfItem], NSView?) -> Void
    init(id: String, name: String, symbol: String, group: Int, need: Need, run: @escaping (Shelf, [ShelfItem], NSView?) -> Void) { self.id = id; self.name = name; self.symbol = symbol; self.group = group; self.need = need; self.run = run; sub = nil }
    init(id: String, name: String, symbol: String, group: Int, sub: @escaping (Shelf, [ShelfItem], NSView?) -> [ShelfAct], need: Need) { self.id = id; self.name = name; self.symbol = symbol; self.group = group; self.need = need; self.sub = sub; run = { _, _, _ in } }
    static let line = ShelfAct(id: "-", name: "", symbol: "", group: 0, need: .any) { _, _, _ in }
}

enum ShelfActions {
    // MARK: The list

    static let all: [ShelfAct] = [
        .init(id: "open", name: "Open", symbol: "arrow.up.forward.app", group: 0, need: .any) { _, i, _ in open(i) },
        .init(id: "openWith", name: "Open With", symbol: "arrow.up.forward.square", group: 0, sub: openWith, need: .file),
        .init(id: "finder", name: "Show in Finder", symbol: "folder", group: 0, need: .file) { _, i, _ in NSWorkspace.shared.activateFileViewerSelecting(files(i)) },
        .init(id: "quicklook", name: "Quick Look", symbol: "eye", group: 0, need: .file) { _, i, _ in Preview.shared.show(files(i)) },
        .init(id: "airdrop", name: "AirDrop", symbol: "dot.radiowaves.left.and.right", group: 1, need: .any) { s, i, _ in send(.sendViaAirDrop, s, i) },
        .init(id: "messages", name: "Messages", symbol: "message", group: 1, need: .any) { s, i, _ in send(.composeMessage, s, i) },
        .init(id: "mail", name: "Mail", symbol: "envelope", group: 1, need: .any) { s, i, _ in send(.composeEmail, s, i) },
        .init(id: "notes", name: "Notes", symbol: "note.text", group: 1, need: .any) { s, i, _ in send(.init("com.apple.Notes.SharingExtension"), s, i) },
        .init(id: "share", name: "Share", symbol: "square.and.arrow.up", group: 1, sub: services, need: .any),
        .init(id: "copy", name: "Copy", symbol: "doc.on.doc", group: 2, need: .any) { s, i, _ in copy(i); s.say("Copied") },
        .init(id: "copyPath", name: "Copy Path", symbol: "text.alignleft", group: 2, need: .file) { s, i, _ in put(files(i).map(\.path).joined(separator: "\n")); s.say("Path copied") },
        .init(id: "copyName", name: "Copy Name", symbol: "textformat", group: 2, need: .any) { s, i, _ in put(i.map(\.name).joined(separator: "\n")); s.say("Name copied") },
        .init(id: "copyTo", name: "Copy To", symbol: "folder.badge.plus", group: 3, sub: { s, _, _ in places(s, move: false) }, need: .file),
        .init(id: "moveTo", name: "Move To", symbol: "arrow.right.doc.on.clipboard", group: 3, sub: { s, _, _ in places(s, move: true) }, need: .file),
        .init(id: "rename", name: "Rename…", symbol: "pencil", group: 3, need: .file) { s, i, _ in rename(s, i) },
        .init(id: "newShelf", name: "Move to New Shelf", symbol: "rectangle.stack.badge.plus", group: 3, need: .any) { s, i, _ in Shelves.shared.new(i); s.remove(Set(i.map(\.id))) },
        .init(id: "compress", name: "Compress to ZIP", symbol: "archivebox", group: 4, need: .file) { s, i, _ in work(s) { try zip(files(i)) } },
        .init(id: "pdf", name: "Make PDF", symbol: "doc.richtext", group: 4, need: .document) { s, i, _ in work(s) { try pdf(files(i).filter { isImage($0) || isPDF($0) }) } },
        .init(id: "convert.png", name: "Convert to PNG", symbol: "photo", group: 4, need: .image) { s, i, _ in images(s, i, .png, 1) },
        .init(id: "convert.jpeg", name: "Convert to JPEG", symbol: "photo", group: 4, need: .image) { s, i, _ in images(s, i, .jpeg, 1) },
        .init(id: "convert.heic", name: "Convert to HEIC", symbol: "photo", group: 4, need: .image) { s, i, _ in images(s, i, .heic, 1) },
        .init(id: "resize.75", name: "Resize to 75%", symbol: "arrow.down.right.and.arrow.up.left", group: 4, need: .image) { s, i, _ in images(s, i, nil, 0.75) },
        .init(id: "resize.50", name: "Resize to 50%", symbol: "arrow.down.right.and.arrow.up.left", group: 4, need: .image) { s, i, _ in images(s, i, nil, 0.5) },
        .init(id: "resize.25", name: "Resize to 25%", symbol: "arrow.down.right.and.arrow.up.left", group: 4, need: .image) { s, i, _ in images(s, i, nil, 0.25) },
        .init(id: "cutout", name: "Remove Background", symbol: "person.and.background.dotted", group: 4, need: .image) { s, i, _ in work(s) { try files(i).filter(isImage).map(cutout) } },
        .init(id: "strip", name: "Remove Location and Camera Data", symbol: "location.slash", group: 4, need: .image) { s, i, _ in images(s, i, nil, 1) },
        .init(id: "ocr", name: "Copy Text in Images", symbol: "text.viewfinder", group: 4, need: .image) { s, i, _ in ocr(s, files(i).filter(isImage)) },
        .init(id: "mp4", name: "Make Video Smaller (MP4)", symbol: "film", group: 4, need: .video) { s, i, _ in videos(s, i, AVAssetExportPreset1280x720, .mp4) },
        .init(id: "m4a", name: "Extract Sound", symbol: "waveform", group: 4, need: .video) { s, i, _ in videos(s, i, AVAssetExportPresetAppleM4A, .m4a) },
        .init(id: "gif", name: "Make GIF", symbol: "square.stack.3d.forward.dottedline", group: 4, need: .video) { s, i, _ in work(s) { try files(i).filter(isVideo).map(gif) } },
        .init(id: "hash", name: "Copy SHA-256", symbol: "number", group: 4, need: .file) { s, i, _ in hash(s, files(i)) },
        .init(id: "trash", name: "Move to Trash", symbol: "trash", group: 5, need: .file) { s, i, _ in
            if files(i).count > 1 {
                let a = NSAlert(); a.messageText = "Move \(files(i).count) files to the Trash?"; a.informativeText = files(i).prefix(6).map(\.lastPathComponent).joined(separator: "\n") + (files(i).count > 6 ? "\n…" : "")
                a.addButton(withTitle: "Move to Trash"); a.addButton(withTitle: "Cancel"); NSApp.activate()
                guard a.runModal() == .alertFirstButtonReturn else { return }
            }
            NSWorkspace.shared.recycle(files(i)) { _, err in DispatchQueue.main.async { if let err { s.say(err.localizedDescription) }; s.remove(Set(i.filter { !$0.exists }.map(\.id))) } }
        },
    ]
    static func of(_ id: String) -> ShelfAct? {
        if id.hasPrefix("own:"), let a = Store.shared.c.shelfActions.first(where: { "own:" + $0.id == id && !$0.script.isEmpty }) { return .init(id: id, name: a.name, symbol: "terminal", group: 4, need: .file) { s, i, _ in script(a, s, files(i)) } }
        return all.first { $0.id == id }
    }
    static var own: [ShelfAct] { Store.shared.c.shelfActions.compactMap { of("own:" + $0.id) } }
    static func fits(_ a: ShelfAct, _ i: [ShelfItem]) -> Bool {
        let f = files(i)
        switch a.need { case .any: return !i.isEmpty; case .file: return !f.isEmpty; case .image: return f.contains(where: isImage); case .video: return f.contains(where: isVideo); case .document: return f.contains { isImage($0) || isPDF($0) } }
    }
    static func perform(_ a: ShelfAct, _ s: Shelf, _ i: [ShelfItem], _ v: NSView?) {
        guard fits(a, i) else { return s.say("Nothing here for “\(a.name)”") }
        if a.sub == nil, of(a.id) != nil { var r = Store.shared.c.shelfRecent; r.removeAll { $0 == a.id }; r.insert(a.id, at: 0); Store.shared.c.shelfRecent = Array(r.prefix(5)) }
        a.run(s, i, v)
    }

    // MARK: Menu

    /// `items` empty: the menu of an empty shelf.
    static func menu(_ s: Shelf, _ items: [ShelfItem], _ v: NSView) -> NSMenu {
        let m = BlockMenu(), c = Store.shared.c
        func add(_ a: ShelfAct, to m: BlockMenu) {
            let name = a.id == "copy" && items.count == 1 ? "Copy “\(items[0].name.prefix(28))”" : a.name, icon = BlockMenu.icon(a.id) ?? a.symbol
            if let sub = a.sub { let k = m.sub(name, icon); sub(s, items, v).forEach { x in if x.id == "-" { k.addItem(.separator()) } else { k.add(x.name, x.symbol) { x.run(s, items, v) } } } } else { m.add(name, icon) { perform(a, s, items, v) } }
        }
        func list(_ a: [ShelfAct], to m: BlockMenu) { var g: Int?; for x in a where fits(x, items) { if let g, g != x.group { m.addItem(.separator()) }; g = x.group; add(x, to: m) } }
        if !items.isEmpty {
            if NSEvent.modifierFlags.contains(.option), !c.shelfRecent.isEmpty { m.addItem(.sectionHeader(title: "Recent")); list(c.shelfRecent.compactMap(of), to: m); return m }
            list(c.shelfMenu.compactMap(of).sorted { $0.group < $1.group }, to: m)
            let more = m.sub("All Actions", "ellipsis.circle"); list(all + own, to: more)
            m.addItem(.separator())
        }
        m.add("Add from Clipboard", "clipboard") { Drops.read(.general) { $0.isEmpty ? s.say("Clipboard is empty") : s.add($0) } }
        m.add("Add Screenshot…", "camera.viewfinder") { Shelves.shared.screenshot(into: s) }
        if !items.isEmpty {
            if items.count < s.s.items.count { m.add("Remove from Shelf", "minus.circle") { s.remove(Set(items.map(\.id))) } }
            let sort = m.sub("Sort By", "arrow.up.arrow.down")
            for (k, t) in [("added", "Date Added"), ("name", "Name"), ("kind", "Kind"), ("size", "Size")] { sort.add(t) { Store.shared.c.shelfSort = k; s.sort() }.state = c.shelfSort == k ? .on : .off }
            m.add("Clear Shelf", "xmark.bin") { s.clear() }
        }
        if let w = s.window {
            m.addItem(.separator())
            m.add(w.docked == nil ? "Dock to Edge" : "Undock", "sidebar.right") { w.toggleDock() }
            let look = m.sub("Customize", "paintbrush")
            for (n, h) in Swift.zip(Theme.shelfColorNames, Theme.shelfColors) { let i = look.add(n) { s.s.color = h }; i.state = (s.s.color ?? "") == h ? NSControl.StateValue.on : .off; if !h.isEmpty { i.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: n)?.withSymbolConfiguration(.init(paletteColors: [NSColor(hex: h)])) } }
            look.addItem(.separator())
            if SystemLanguageModel.default.isAvailable, !s.s.items.isEmpty { look.add("Suggest a Name", "sparkles") { suggestName(s) } }
            m.add(s.s.pinned == true ? "Unpin" : "Pin", s.s.pinned == true ? "pin.slash" : "pin") { s.s.pinned = s.s.pinned != true }
        }
        m.addItem(.separator())
        m.add("Shelf Settings…", "gearshape") { SettingsWindow.show("shelf") }
        return m
    }

    private static func openWith(_ s: Shelf, _ i: [ShelfItem], _ v: NSView?) -> [ShelfAct] {
        let f = files(i)
        guard let first = f.first else { return [] }
        let best = NSWorkspace.shared.urlForApplication(toOpen: first)
        var apps = NSWorkspace.shared.urlsForApplications(toOpen: first)
        // several files: only apps that open every one of them
        for x in f.dropFirst().prefix(20) { let ok = Set(NSWorkspace.shared.urlsForApplications(toOpen: x)); apps.removeAll { !ok.contains($0) } }
        if let best, let n = apps.firstIndex(of: best) { apps.remove(at: n); apps.insert(best, at: 0) }
        return apps.prefix(15).map { u in .init(id: "app", name: FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""), symbol: "file:" + u.path, group: 0, need: .file) { _, _, _ in NSWorkspace.shared.open(f, withApplicationAt: u, configuration: .init()) } }
    }
    @available(macOS, deprecated: 13) private static func installed(_ w: [Any]) -> [NSSharingService] { NSSharingService.sharingServices(forItems: w) }
    private static func services(_ s: Shelf, _ i: [ShelfItem], _ v: NSView?) -> [ShelfAct] {
        let w = i.map { $0.writer }
        return installed(w).map { x in .init(id: "svc", name: x.menuItemTitle, symbol: "square.and.arrow.up", group: 1, need: .any) { _, _, _ in NSApp.activate(); x.perform(withItems: w) } }
            + [.line, .init(id: "svc", name: "More…", symbol: "ellipsis", group: 1, need: .any) { _, _, _ in if let v { NSApp.activate(); NSSharingServicePicker(items: w).show(relativeTo: v.bounds, of: v, preferredEdge: .minY) } }]
    }
    private static func places(_ s: Shelf, move: Bool) -> [ShelfAct] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let own = Store.shared.c.shelfPlaces, std = ["Desktop", "Documents", "Downloads"].map { home + "/" + $0 }.filter { !own.contains($0) }
        var out = (own + std).map { p in ShelfAct(id: "place", name: FileManager.default.displayName(atPath: p), symbol: "file:" + p, group: 3, need: .file) { s, i, _ in transfer(s, i, to: URL(fileURLWithPath: p), move: move) } }
        out.append(.line)
        out.append(ShelfAct(id: "place", name: "Choose Folder…", symbol: "ellipsis", group: 3, need: .file) { s, i, _ in
            let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = move ? "Move" : "Copy"
            NSApp.activate(); if p.runModal() == .OK, let u = p.url { transfer(s, i, to: u, move: move) }
        })
        return out
    }

    // MARK: Doing it

    static func files(_ i: [ShelfItem]) -> [URL] { i.filter(\.exists).compactMap(\.file) }
    private static func type(_ u: URL) -> UTType? { UTType(filenameExtension: u.pathExtension) }
    static func isImage(_ u: URL) -> Bool { type(u)?.conforms(to: .image) == true }
    static func isVideo(_ u: URL) -> Bool { type(u)?.conforms(to: .movie) == true }
    static func isPDF(_ u: URL) -> Bool { type(u)?.conforms(to: .pdf) == true }
    static func put(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    static func open(_ i: [ShelfItem]) { i.compactMap { $0.file ?? $0.link }.forEach { NSWorkspace.shared.open($0) } }
    static func copy(_ i: [ShelfItem]) { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects(i.filter(\.exists).map(\.writer)) }
    static func send(_ n: NSSharingService.Name, _ s: Shelf, _ i: [ShelfItem]) {
        let w = i.filter(\.exists).map { $0.writer }
        guard let x = NSSharingService(named: n), x.canPerform(withItems: w) else { return s.say("Not available on this Mac") }
        NSApp.activate(); x.perform(withItems: w)
    }

    /// Results are new files on the shelf; originals are never changed.
    private static func work(_ s: Shelf, _ f: @escaping () throws -> [URL]) {
        s.busy = true
        DispatchQueue.global(qos: .userInitiated).async { let r = Result { try f() }; DispatchQueue.main.async { finish(s, r) } }
    }
    private static func finish(_ s: Shelf, _ r: Result<[URL], Error>) {
        s.busy = false
        switch r { case .success(let u): s.deliver(u.map { ShelfItem(file: $0) }); s.say("Done"); case .failure(let e): s.say(e.localizedDescription); log("shelf action: \(e)") }
    }
    static func transfer(_ s: Shelf, _ items: [ShelfItem], to dir: URL, move: Bool) {
        s.busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            var done: Set<UUID> = [], failed = ""
            for i in items { if let f = i.file {
                let to = dir.appendingPathComponent(f.lastPathComponent)      // never overwrites: an existing name is an error
                do { try move ? FileManager.default.moveItem(at: f, to: to) : FileManager.default.copyItem(at: f, to: to); done.insert(i.id) } catch { failed = error.localizedDescription }
            } }
            let ok = done, why = failed
            DispatchQueue.main.async { s.busy = false; s.say(why.isEmpty ? (move ? "Moved to " : "Copied to ") + dir.lastPathComponent : why); if move { s.remove(ok) } }
        }
    }
    static func rename(_ s: Shelf, _ items: [ShelfItem]) {
        let it = items.filter { $0.file != nil && $0.exists }, a = NSAlert(), t = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        guard let first = it.first?.file else { return }
        a.messageText = it.count == 1 ? "Rename “\(first.lastPathComponent)”" : "Rename \(it.count) files"
        a.informativeText = it.count == 1 ? "The ending .\(first.pathExtension) stays." : "They get this name and a number."
        t.stringValue = first.deletingPathExtension().lastPathComponent; a.accessoryView = t; a.addButton(withTitle: "Rename"); a.addButton(withTitle: "Cancel")
        NSApp.activate(); a.window.initialFirstResponder = t
        guard a.runModal() == .alertFirstButtonReturn, !t.stringValue.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        for (i, n) in Swift.zip(it, batchNames(t.stringValue, it.map { $0.file!.pathExtension })) {
            let to = i.file!.deletingLastPathComponent().appendingPathComponent(n)
            do { if to != i.file { try FileManager.default.moveItem(at: i.file!, to: to); s.replace(i.id, to) } } catch { s.say(error.localizedDescription) }
        }
    }
    static func zip(_ files: [URL]) throws -> [URL] {
        let base = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent : "Archive"
        let stage = Shelves.fresh(base), out = Shelves.fresh(base + ".zip"), fm = FileManager.default
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage.deletingLastPathComponent()) }
        for f in files { try fm.copyItem(at: f, to: free(stage.appendingPathComponent(f.lastPathComponent))) }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-c", "-k", "--sequesterRsrc", stage.path, out.path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return [out]
    }
    static func free(_ u: URL) -> URL {
        var r = u, n = 2
        while FileManager.default.fileExists(atPath: r.path) { r = u.deletingLastPathComponent().appendingPathComponent("\(u.deletingPathExtension().lastPathComponent) \(n)" + (u.pathExtension.isEmpty ? "" : "." + u.pathExtension)); n += 1 }
        return r
    }
    private static func images(_ s: Shelf, _ i: [ShelfItem], _ t: UTType?, _ scale: CGFloat) { let f = files(i).filter(isImage); work(s) { try f.map { try render($0, t ?? type($0) ?? .png, scale) } } }
    private static func write(_ img: CGImage, _ name: String, _ t: UTType) throws -> URL {
        let t = (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(t.identifier) ? t : .png
        let out = Shelves.fresh(name + "." + (t.preferredFilenameExtension ?? "png"))
        guard let d = CGImageDestinationCreateWithURL(out as CFURL, t.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(d, img, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
    private static func load(_ f: URL, _ scale: CGFloat) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(f as CFURL, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat,
              let i = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(1, max(w, h) * scale)] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        return i
    }
    /// Draws the picture again, turned upright, without any metadata.
    static func render(_ f: URL, _ t: UTType, _ scale: CGFloat) throws -> URL { try write(load(f, scale), f.deletingPathExtension().lastPathComponent, t) }
    static func cutout(_ f: URL) throws -> URL {
        let r = VNGenerateForegroundInstanceMaskRequest(), h = VNImageRequestHandler(cgImage: try load(f, 1))
        try h.perform([r])
        guard let o = r.results?.first else { throw NSError(domain: "Stow", code: 1, userInfo: [NSLocalizedDescriptionKey: "No subject found in \(f.lastPathComponent)"]) }
        let ci = CIImage(cvPixelBuffer: try o.generateMaskedImage(ofInstances: o.allInstances, from: h, croppedToInstancesExtent: true))
        guard let cg = CIContext().createCGImage(ci, from: ci.extent) else { throw CocoaError(.fileWriteUnknown) }
        return try write(cg, f.deletingPathExtension().lastPathComponent + " cutout", .png)
    }
    static func pdf(_ files: [URL]) throws -> [URL] {
        let doc = PDFDocument()
        for f in files {
            if let p = PDFDocument(url: f) { for i in 0..<p.pageCount { if let q = p.page(at: i)?.copy() as? PDFPage { doc.insert(q, at: doc.pageCount) } } } else if let i = NSImage(contentsOf: f), let q = PDFPage(image: i) { doc.insert(q, at: doc.pageCount) }
        }
        let out = Shelves.fresh(files.count == 1 ? files[0].deletingPathExtension().lastPathComponent + ".pdf" : "Combined.pdf")
        guard doc.pageCount > 0, doc.write(to: out) else { throw CocoaError(.fileWriteUnknown) }
        return [out]
    }
    static func gif(_ f: URL) throws -> URL {
        // ponytail: first 20 seconds, 10 frames a second, 480 points; make these settings if someone asks
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: f)); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 480, height: 480); g.requestedTimeToleranceBefore = .zero; g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 20)
        let out = Shelves.fresh(f.deletingPathExtension().lastPathComponent + ".gif"), done = DispatchSemaphore(value: 0)
        var frames: [(CMTime, CGImage)] = []
        let times = (0..<200).map { NSValue(time: CMTime(value: CMTimeValue($0), timescale: 10)) }
        var left = times.count
        g.generateCGImagesAsynchronously(forTimes: times) { t, i, _, _, _ in if let i { frames.append((t, i)) }; left -= 1; if left == 0 { done.signal() } }
        done.wait()
        guard !frames.isEmpty, let d = CGImageDestinationCreateWithURL(out as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else { throw CocoaError(.fileReadCorruptFile) }
        CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for (_, i) in frames.sorted(by: { $0.0 < $1.0 }) { CGImageDestinationAddImage(d, i, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary) }
        guard CGImageDestinationFinalize(d) else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
    static func export(_ f: URL, _ preset: String, _ t: AVFileType) async throws -> URL {
        guard let e = AVAssetExportSession(asset: AVURLAsset(url: f), presetName: preset) else { throw CocoaError(.featureUnsupported) }
        let out = Shelves.fresh(f.deletingPathExtension().lastPathComponent + (t == .m4a ? ".m4a" : ".mp4"))
        try await e.export(to: out, as: t); return out
    }
    private static func videos(_ s: Shelf, _ i: [ShelfItem], _ preset: String, _ t: AVFileType) {
        let f = files(i).filter(isVideo); s.busy = true
        Task { let r: Result<[URL], Error>; do { var o: [URL] = []; for x in f { o.append(try await export(x, preset, t)) }; r = .success(o) } catch { r = .failure(error) }; await MainActor.run { finish(s, r) } }
    }
    static func text(in f: URL) throws -> String {
        let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(url: f).perform([r])
        return (r.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
    private static func ocr(_ s: Shelf, _ f: [URL]) {
        s.busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let t = f.compactMap { try? text(in: $0) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            DispatchQueue.main.async { s.busy = false; if !t.isEmpty { put(t) }; s.say(t.isEmpty ? "No text found" : "Text copied") }
        }
    }
    static func sha256(_ f: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: f); defer { try? h.close() }
        var x = SHA256(); while let d = try h.read(upToCount: 4 << 20), !d.isEmpty { x.update(data: d) }
        return x.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private static func hash(_ s: Shelf, _ f: [URL]) {
        s.busy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let l = f.compactMap { u in (try? sha256(u)).map { f.count == 1 ? $0 : "\($0)  \(u.lastPathComponent)" } }
            DispatchQueue.main.async { s.busy = false; if !l.isEmpty { put(l.joined(separator: "\n")) }; s.say(l.isEmpty ? "Folders have no checksum" : "SHA-256 copied") }
        }
    }
    private static func script(_ a: ShelfAction, _ s: Shelf, _ files: [URL]) {
        s.busy = true
        // paths go in as arguments, never into the command itself, so odd file names cannot run anything
        shell(a.script, arguments: files.map(\.path), timeout: 300) { code, out in
            s.busy = false; s.say(code == 0 ? "Done" : "\(a.name) failed (\(code))")
            s.deliver(out.components(separatedBy: .newlines).filter { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }.map { ShelfItem(file: URL(fileURLWithPath: $0)) })
        }
    }
    /// Apple's model on this Mac; file names never leave it.
    static func suggestName(_ s: Shelf) {
        let names = s.s.items.prefix(25).map { String($0.name.prefix(80)) }.joined(separator: "\n"); s.busy = true
        Task {
            let r = try? await LanguageModelSession(instructions: "You name collections of files. Answer with one short descriptive title of two to four words. No quotes, no punctuation, no explanation.").respond(to: "Files:\n" + names).content
            await MainActor.run { s.busy = false; if let r = r?.components(separatedBy: .newlines).first?.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)), !r.isEmpty { s.s.name = String(r.prefix(40)) } else { s.say("No suggestion") } }
        }
    }
}

final class BlockMenu: NSMenu {
    @discardableResult func add(_ t: String, _ symbol: String = "", _ f: @escaping () -> Void) -> NSMenuItem {
        let i = NSMenuItem(title: t, action: #selector(go(_:)), keyEquivalent: ""); i.target = self; i.representedObject = f; i.image = Self.image(symbol); addItem(i); return i
    }
    func sub(_ t: String, _ symbol: String) -> BlockMenu { let i = NSMenuItem(title: t, action: nil, keyEquivalent: ""), m = BlockMenu(); i.image = Self.image(symbol); i.submenu = m; addItem(i); return m }
    @objc private func go(_ i: NSMenuItem) { (i.representedObject as? () -> Void)?() }
    private static func image(_ s: String) -> NSImage? {
        if s.hasPrefix("file:") { let i = NSWorkspace.shared.icon(forFile: String(s.dropFirst(5))); i.size = NSSize(width: 16, height: 16); return i }
        if s == "airdrop" { let i = NSSharingService(named: .sendViaAirDrop)?.image.copy() as? NSImage; i?.size = NSSize(width: 16, height: 16); return i }
        guard !s.isEmpty, let y = NSImage(systemSymbolName: s, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 12.5, weight: .medium)) else { return nil }
        // macOS 27 leaves plain symbols out of menus, but shows a picture of one
        let i = NSImage(size: NSSize(width: 18, height: 16), flipped: false) { b in let k = min(1, 18 / y.size.width, 16 / y.size.height), z = NSSize(width: y.size.width * k, height: y.size.height * k); y.draw(in: NSRect(x: b.midX - z.width / 2, y: b.midY - z.height / 2, width: z.width, height: z.height)); return true }
        i.isTemplate = true; return i
    }
    /// Apple's own apps are easier to find by their icon.
    static func icon(_ id: String) -> String? { ["finder": "file:/System/Library/CoreServices/Finder.app", "messages": "file:/System/Applications/Messages.app", "notes": "file:/System/Applications/Notes.app", "airdrop": "airdrop"][id] }
}

final class Preview: NSObject, QLPreviewPanelDataSource {
    static let shared = Preview()
    private var files: [URL] = []
    func show(_ f: [URL]) {
        guard !f.isEmpty, let p = QLPreviewPanel.shared() else { return }
        if p.isVisible, f == files { return p.orderOut(nil) }       // Space opens and closes it, as in Finder
        files = f; NSApp.activate(); p.dataSource = self; p.reloadData(); p.makeKeyAndOrderFront(nil)
    }
    func numberOfPreviewItems(in p: QLPreviewPanel!) -> Int { files.count }
    func previewPanel(_ p: QLPreviewPanel!, previewItemAt i: Int) -> QLPreviewItem! { files.indices.contains(i) ? files[i] as NSURL : nil }
}
