import Foundation
var c = Config()
c.profile.sections = ["a": .hidden, "b": .always, "sys:6": .hidden, "v": .visible]
let all: Set = ["a", "b", "v", "sys:6", "sys:2"]
assert(deniedItems(c, candidates: all, RevealState()) == ["a", "b", "sys:6"])
assert(deniedItems(c, candidates: all, RevealState(reveal: .hidden, inline: true)) == ["b"])
assert(deniedItems(c, candidates: all, RevealState(reveal: .all, inline: true)).isEmpty)
assert(deniedItems(c, candidates: all, RevealState(reveal: .hidden, inline: false)) == ["a", "b", "sys:6"])
assert(deniedItems(c, candidates: all, RevealState(pinned: ["b"])) == ["a", "sys:6"])
assert(deniedItems(c, candidates: all, RevealState(pinned: ["b"], solo: true)) == ["a", "v", "sys:6"])
assert(deniedItems(c, candidates: all, RevealState(forced: ["a"])) == ["b", "sys:6"])
c.swap = true
assert(deniedItems(c, candidates: all, RevealState(reveal: .hidden, inline: true)) == ["b", "v"])
c.newItemSection = .hidden
assert(c.section("new") == .hidden && c.section("sys:0") == .visible && c.section("com.apple.controlcenter") == .visible)
assert(restriction(own: "me", known: ["a"], denied: []) == nil)
let r = restriction(own: "me", known: ["a", "v"], denied: ["a", "sys:6"])!
assert(r.bundles == ["me", "v"] && !r.system.contains(6) && r.system.contains(2))
// config: round trip, missing keys, garbage
assert(try! decodeConfig(JSONEncoder().encode(c)) == c)
let old = try! decodeConfig(Data(#"{"hover":true,"profiles":[{"name":"X","id":"1"}],"widgets":[{"source":"cpu"}]}"#.utf8))
assert(old.hover && old.profile.name == "X" && old.widgets[0].interval == 5)
assert((try? decodeConfig(Data("nope".utf8))) == nil)
assert(try! decodeConfig(Data(#"{"triggers":[{"conditions":[{"kind":"vpn"}]}]}"#.utf8)).triggers[0].conditions[0].kind == "vpn")
var im = Config(); im.widgets = [Widget(source: "script", script: "x"), Widget(source: "cpu", action: "open", actionValue: "/x")]
im.triggers = [Trigger(conditions: [Condition(kind: "script", value: "y")]), Trigger()]
assert(im.commands.count == 3); im.dropCommands()
assert(im.commands.isEmpty && im.widgets.count == 1 && im.triggers.count == 1)
// triggers
var f = Facts(); f.minutes = 23 * 60; f.battery = 15; f.running = ["zoom"]
func cond(_ k: String, _ v: String = "", _ n: Bool = false) -> Condition { Condition(kind: k, value: v, negate: n) }
assert(evaluate(cond("time", "22:00-06:00"), f) && !evaluate(cond("time", "09:00-17:00"), f) && !evaluate(cond("time", "junk"), f))
assert(evaluate(cond("batteryBelow", "20%"), f) && !evaluate(cond("batteryBelow", "10"), f))
assert(evaluate(cond("appRunning", "Zoom"), f) && evaluate(cond("vpn", "", true), f) && evaluate(cond("weekday", "Sat, Monday"), f))
var t = Trigger(); t.conditions = [cond("vpn"), cond("appRunning", "zoom")]
assert(!isActive(t, f)); t.matchAll = false; assert(isActive(t, f)); t.enabled = false; assert(!isActive(t, f))
assert(hasTunnel(["en0", "utun4"]) && !hasTunnel(["en0", "awdl0"]))
assert(fuzzy("wi", "Wi-Fi") == 0 && fuzzy("cen", "Control Center") == 1 && fuzzy("rct", "Rectangle") == 3 && fuzzy("zz", "Wi-Fi") == nil)
func path(_ xs: [Double], _ dt: Double) -> [(t: Double, x: Double)] { xs.enumerated().map { (Double($0) * dt, $1) } }
assert(isShake(path([0, 60, 0, 60, 0], 0.1)) && !isShake(path([0, 60, 0, 60, 0], 0.4)))      // too slow
assert(!isShake(path([0, 60, 120, 200, 300], 0.1)) && !isShake(path([0, 10, 0, 10, 0, 10], 0.1)) && !isShake([]))
assert(isNewer("v1.10", than: "1.9") && !isNewer("1.1", than: "1.1.0") && !isNewer("junk", than: "1.0"))
assert(clockTime(65) == "1:05" && clockTime(3661) == "1:01:01" && clockTime(-.infinity) == "0:00")
let r1 = CGRect(x: 0, y: 0, width: 30, height: 30), r2 = CGRect(x: 30, y: 0, width: 30, height: 30)
assert(settled(["a": r1, "b": r2], ["a": r1, "b": r2], others: []).count == 2)                  // neighbours are fine
assert(settled(["a": r1, "b": r1], ["a": r1, "b": r1], others: []).isEmpty)                     // one spot, two apps
assert(settled(["a": r1, "b": r2], ["a": r1, "b": r1], others: [r2]).isEmpty)                   // moved, or on Stow's own item
var sh = Config(); sh.shelfActions = [ShelfAction(script: "rm x")]
assert(sh.commands == ["rm x"]); sh.dropCommands(); assert(sh.commands.isEmpty)
assert(isShake(path([0, 30, 0, 30, 0], 0.1), level: 1) && !isShake(path([0, 60, 0, 60, 0], 0.1), level: 3))
assert(meetingLink(["Notes: https://example.com", "Join https://us02web.zoom.us/j/1?pwd=x now"])?.host() == "us02web.zoom.us")
assert(meetingLink(["https://zoom.us.evil.com/j", "http://zoom.us/j", "none"]) == nil)      // look-alikes and plain http
let ly = parseLyrics("[ar:X]\n[01:02.50] b\n[00:01.00]a\njunk"); assert(ly.map(\.line) == ["a", "b"] && ly[1].t == 62.5)
assert(batchNames("a/b", ["jpg"]) == ["a-b.jpg"] && batchNames("T", Array(repeating: "png", count: 10))[0] == "T 01.png" && batchNames("N", [""]) == ["N"])
assert(NotchPage.defaults.allSatisfy { WidgetKind.weight($0.widgets) <= 6 && $0.widgets.allSatisfy { WidgetKind.of($0) != nil } })
assert(WidgetKind.fitting(NotchPage(widgets: ["shelf"])).allSatisfy { $0.weight <= 2 && $0.id != "shelf" })
let older = try! decodeConfig(Data(#"{"notchTabs":["home"],"shelfRemove":false,"notchPages":[{"id":"x","widgets":["media"]}]}"#.utf8))
assert(!older.shelfRemove && older.notchPages.count == 1 && older.notchPages[0].name == "New Tab")
let v2 = try! decodeConfig(Data(#"{"notchTabs":["shelf","notes"]}"#.utf8)); assert(v2.notchPages.map(\.id) == ["shelf", "notes"])
let bad = try! decodeConfig(Data(#"{"clipboardLimit":-1,"focusMinutes":1e300,"breakMinutes":-5,"shelfDoubleClick":"trash","launcher":["/x"],"notchPages":[{"id":"a","widgets":["todo","todo"]},{"id":"a"}]}"#.utf8))
assert(bad.clipboardLimit == 10 && bad.focusMinutes == 1440 && bad.breakMinutes == 1 && bad.shelfDoubleClick == "open" && bad.notchPages.count == 1 && bad.notchPages[0].widgets == ["todo"] && bad.commands == ["open: /x"])
print("all checks passed")
