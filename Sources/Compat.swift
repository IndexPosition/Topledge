import AppKit

// Everything in Stow that a macOS update can break, checked in one place. Resources/MACOS-UPDATE.md is the repair guide.

struct Check: Identifiable { var id: String { name }; let name: String, ok: Bool, effect: String }

enum Compat {
    static let tested = "27.3"             // newest macOS version \(appName) was tested on
    static var macOS: String { ProcessInfo.processInfo.operatingSystemVersionString }
    static var version: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    /// owner/name on GitHub. Empty: this copy is built from source and updates with ./build.sh --install.
    static var repo: String { Bundle.main.infoDictionary?["StowRepo"] as? String ?? "" }

    static func run() -> [Check] {
        let e = Engine.shared, agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
        let system = e.items.filter { systemCode($0.id) != nil && !$0.parts.isEmpty }
        return [
            Check(name: "Hiding menu bar items", ok: e.canHide && e.problem == nil, effect: "Nothing can be hidden. (MenuBarClientCore, Engine.make)"),
            Check(name: "Menu bar process", ok: agent != nil, effect: "Real icons and system items are not found. (com.apple.MenuBarAgent, AX.swift)"),
            Check(name: "Reading items", ok: !e.trusted || !system.isEmpty, effect: "Hidden items cannot be opened. (AXExtrasMenuBar, Engine.refresh)"),
            Check(name: "Now playing", ok: !NowPlaying.shared.problem, effect: "The notch shows no music. (MediaRemote, Resources/media.m)"),
            Check(name: "Brightness", ok: Brightness.available, effect: "Brightness keys are left to macOS. (DisplayServices, Media.swift)"),
            Check(name: "Lock and Dark Mode switches", ok: Switch.lockCall != nil && Switch.darkCall != nil, effect: "The Lock Screen switch does nothing, and Dark Mode asks for permission first. (login, SkyLight, Media.swift)"),
        ]
    }

    static func start() {
        let d = UserDefaults.standard, before = d.string(forKey: "macOS")
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            let broken = run().filter { !$0.ok }
            d.set(macOS, forKey: "macOS")
            log("macOS \(macOS), checks failed: \(broken.map(\.name))")
            if before != nil, before != macOS { report(broken) }
        }
        guard Store.shared.c.autoUpdate, !repo.isEmpty, Date().timeIntervalSince(d.object(forKey: "updateCheck") as? Date ?? .distantPast) > 86_400 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { checkForUpdate(quiet: true) }
    }
    private static func report(_ broken: [Check]) {
        guard !broken.isEmpty else { return NotchController.shared.flash(.text("checkmark.seal.fill", "Works on the new macOS", .green), seconds: 6) }
        let a = NSAlert(); a.messageText = "macOS was updated, and part of \(appName) needs an update too"
        a.informativeText = broken.map { "• \($0.name): \($0.effect.components(separatedBy: " (")[0])" }.joined(separator: "\n") + "\n\nEverything else keeps working."
        a.addButton(withTitle: repo.isEmpty ? "Copy Repair Prompt" : "Check for Update"); a.addButton(withTitle: "Later")
        NSApp.activate()
        if a.runModal() == .alertFirstButtonReturn { repo.isEmpty ? copyPrompt() : checkForUpdate() }
    }

    /// The guide from the source folder plus what this Mac reports: paste it into a coding assistant opened in that folder.
    static func copyPrompt() {
        let guide = Bundle.main.url(forResource: "MACOS-UPDATE", withExtension: "md").flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let r = run().map { "- [\($0.ok ? "ok" : "BROKEN")] \($0.name)\($0.ok ? "" : ": " + $0.effect)" }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(guide + "\n## Report from this Mac\n\nmacOS \(macOS), \(appName) \(version), last tested on \(tested)\n\(r)\n", forType: .string)
    }

    static func checkForUpdate(quiet: Bool = false) {
        guard !repo.isEmpty, let u = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return }
        UserDefaults.standard.set(Date(), forKey: "updateCheck")
        URLSession.shared.dataTask(with: u) { d, _, err in
            let o = d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any], tag = o?["tag_name"] as? String
            DispatchQueue.main.async {
                let a = NSAlert()
                if let tag, isNewer(tag, than: version) {
                    a.messageText = "\(appName) \(tag) is available"; a.informativeText = String((o?["body"] as? String ?? "").prefix(600))
                    a.addButton(withTitle: "Download"); a.addButton(withTitle: "Later"); NSApp.activate()
                    if a.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(URL(string: "https://github.com/\(repo)/releases/latest")!) }
                } else if !quiet {
                    a.messageText = tag == nil ? "Could not check for updates" : "\(appName) is up to date"; a.informativeText = tag == nil ? err?.localizedDescription ?? "GitHub gave no answer." : "Version \(version)"
                    NSApp.activate(); a.runModal()
                }
            }
        }.resume()
    }
}
