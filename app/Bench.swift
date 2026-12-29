// Bench.swift (v50): the app on a test bench, started as `AppAudioMixer --bench` from a COPY with another bundle identifier (its
// own preferences). No tap, no E16, no menu bar, no microphone, no update, no system volume: invented strips, real plugins, and a
// quiet sine through their chains that nobody hears. Clicks and keys are handed to the app's own event queue, so the pointer and
// the keyboard of whoever sits at the Mac are not touched. Does nothing without --bench. Driver: tools/bench.py.
import SwiftUI
import AppKit
import CoreAudio

final class BenchWindow: NSWindow { override var isKeyWindow: Bool { true }; override var isMainWindow: Bool { true } }

enum Bench {
    static let on = CommandLine.arguments.contains("--bench")
    /// v94: POST /bench/forward {on}: the windows take the installed app's own way to the screen (tests/front), or the bench could never show who takes the front
    static var forward = false
    static var apart: Bool { on && !forward }
    /// v62: how long the stand-in for the microphone engine blocks its caller (AVAudioEngine did it inside the hang of 25.12.2026)
    static let earOpens = 0.1, earCloses = 0.04
    /// v71: the bench never reads or writes the mixer's own preferences, also when a test runs it under the mixer's own id (the only one macOS
    /// lets tap): every UserDefaults.standard of this process is then the bench's own domain. Called before anything else (App.init).
    static let domain = "community.auroville.appaudiomixer.bench"
    static func ownPreferences() {
        guard on, Bundle.main.bundleIdentifier != domain, let own = UserDefaults(suiteName: domain),
              let m = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) else { return }
        let give: @convention(block) (AnyObject) -> UserDefaults = { _ in own }
        method_setImplementation(m, imp_implementationWithBlock(give))
    }
    /// v73: POST /bench/input {uid}: the device that stands in for the Mac's default input, which the bench never changes
    static var input: String?
    /// the bench sets the rate of a BlackHole and of nothing else
    static func maySet(_ uid: String) -> Bool { !on || uid.hasPrefix("BlackHole") }
    static func launch() {
        NSApp.setActivationPolicy(.accessory); ownE16()
        UpdateLine.shared.start(); Updater.onNewer = { _, _, _ in }       // v74: a look for an update is real, but the bench installs nothing
        Selection.shared.install(); StripMenu.install(); Mixer.shared.start(); MidiMap.shared.start(); Api.shared.start(8870); Shell.shared.start()
    }
    static func window(_ w: NSWindow) {
        if UserDefaults.standard.bool(forKey: "drawerOpen") { Mixer.shared.drawerOpen = true }
        w.orderBack(nil); Shell.shared.enforceOneTitle(); InputLevel.shared.shown(true); OutputLevel.shared.shown(true)
    }
    /// v82 (Marko, 27.12.2026): every window of the bench stands on the MacBook's own display, never on the one he works at. Before it is
    /// shown; a plug-in's window then opens beside the mixer's, on the same display. Without that display it stays where it is.
    static func home(_ w: NSWindow) {
        guard on, let s = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false }) else { return }
        let v = s.visibleFrame; var f = w.frame
        if f.minX >= v.minX - 1, f.maxX <= v.maxX + 1, f.minY >= v.minY - 1, f.maxY <= v.maxY + 1 { return }
        f.size.width = min(f.width, v.width); f.size.height = min(f.height, v.height)
        f.origin = NSPoint(x: max(v.minX, min(f.minX, v.maxX - f.width)), y: max(v.minY, min(f.minY, v.maxY - f.height)))
        w.setFrame(f, display: false)
    }
    static var rivals: [Rival] = []
    /// v75: who holds the E16 is on the bench a file of its own, and nobody is told: his real E16 and the installed mixer never hear of it
    private static func ownE16() {
        let dir = NSHomeDirectory() + "/Library/Application Support/Application Audio Mixer BENCH"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        E16Owner.file = dir + "/e16-owner.json"; E16Owner.quiet = true
        E16Light.file = dir + "/e16-light.json"; E16Light.shared.load()
        E16Hub.shared.start(app: APP_NAME); E16Link.shared.start()              // v105: who holds it is followed, the device is never opened (E16Link.connect)
    }
    /// v63: the pids a test wants scanned (POST /bench/look {pids}); they become strips, never tapped (build() holds back)
    static var look: Set<pid_t> = []
    /// v71: POST /bench/live: the looked-at processes are really tapped, on real devices (tests/latency); the invented sine then stands still
    static var real = false
    /// v92: POST /bench/live {master: uid}: the BlackHole that stands in for the Mac's output, so MASTER's bus really runs; "" = no bus, as ever
    static var master = ""
    /// v92: where a new strip of the bench plays from its very first block; until v91 it was built on the Mac's own output first, for a moment
    static var out = ""
    static func strips() {
        let m = Mixer.shared, n = UserDefaults.standard.object(forKey: "benchStrips") as? Int ?? 9
        let names = ["Google Chrome", "djay Pro", "DaVinci Resolve", "Live", "Music", "Firefox", "Speech", "QuickTime Player", "OBS Studio", "TIDAL", "Claude", "Zoom"]
        for k in 0..<n {
            let s = Strip(id: "bench.\(k)", name: names[k % names.count], icon: nil, db: 0)
            s.sounding = true; m.strips.append(s); m.restoreRack(s)
        }
        m.findPanel(); outs(); m.apply(); play()
    }
    /// v57: what a scan does here: the Mac's devices are read, each strip says where it would play; no process, no tap
    static func outs() {
        let m = Mixer.shared; m.refreshOuts()
        for s in m.strips { s.builtOut = m.outFor(s, m.defaultOut) }
        m.apply()
    }

    // a 440 Hz sine in buffers of 512 through every rack, at the speed of real sound; what comes out is only looked at
    private static let q = DispatchQueue(label: "bench.audio", qos: .userInteractive)
    private static var timer: DispatchSourceTimer?
    private static var phase = 0.0
    static var blocks = 0, dry = 0, bad = 0, jump: Float = 0, loud: Float = 0, quiet: Float = 1, last: [String: Float] = [:], hasRack: Set<String> = [], longest = 0.0, before = 0.0
    private static func play() {
        let t = DispatchSource.makeTimerSource(flags: .strict, queue: q)
        t.schedule(deadline: .now() + 0.5, repeating: 512.0 / 48000, leeway: .microseconds(200))
        t.setEventHandler { turn() }
        t.resume(); timer = t
    }
    /// v56: strips that carry silence instead of the sine (POST /bench/quiet), and strips whose app "quit": no block at all
    private static var still: Set<String> = [], gone: Set<String> = []
    private static let flat: UnsafeMutablePointer<Float> = { let p = UnsafeMutablePointer<Float>.allocate(capacity: 512); p.initialize(repeating: 0, count: 512); return p }()
    /// v68: a strip's sine at another peak (POST /bench/feed {level}), and what left each strip after its fader: the loudest sample, the largest step
    private static var levels: [String: Double] = [:], left: [String: (out: Float, step: Float, seen: Float, last: Float?)] = [:]
    private static func list() -> UnsafeMutableAudioBufferListPointer {
        let l = AudioBufferList.allocate(maximumBuffers: 1), p = UnsafeMutablePointer<Float>.allocate(capacity: 1024); p.initialize(repeating: 0, count: 1024)
        l[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: 1024 * 4, mData: p); return l
    }
    private static let tapped = list(), played = list()
    private static func turn() {
        if real { return }
        let now = CACurrentMediaTime(); if before > 0 { longest = max(longest, now - before) }; before = now
        blocks += 1
        for s in Mixer.shared.strips {
            if gone.contains(s.id) { continue }
            let level = still.contains(s.id) ? 0 : levels[s.id] ?? 0.1
            if let k = s.dsp.rec {                                     // v110: what a tap would hand over
                let into = tapped[0].mData!.assumingMemoryBound(to: Float.self)
                for i in 0..<512 { let v = Float(level * sin(phase + Double(i) * 2 * .pi * 440 / 48000)); into[i * 2] = v; into[i * 2 + 1] = v }
                RecordTap.write(k, tapped.unsafePointer, skip: 0)
            }
            guard let c = s.dsp.chain else {
                if hasRack.contains(s.id) { dry += 1 }
                s.dsp.peakL = max(s.dsp.peakL, Float(level)); s.dsp.peakR = s.dsp.peakL          // v57: a strip without plugins has a meter too
                if let k = s.dsp.key { for i in 0..<512 { flat[i] = Float(level * sin(phase + Double(i) * 2 * .pi * 440 / 48000)) }; k.write(flat, flat, frames: 512) }
                continue
            }
            hasRack.insert(s.id)
            let was = c.bad
            // v68: through the app's own render, tap to speakers, on buffers of the bench; the meter stays the rack's own sound
            let into = tapped[0].mData!.assumingMemoryBound(to: Float.self), from = played[0].mData!.assumingMemoryBound(to: Float.self)
            for i in 0..<512 { let v = Float(level * sin(phase + Double(i) * 2 * .pi * 440 / 48000)); into[i * 2] = v; into[i * 2 + 1] = v }
            s.dsp.metered = false; Mixer.renderFX(s.dsp, c, tapped.unsafePointer, played.unsafeMutablePointer); bad += c.bad - was
            var o = left[s.id] ?? (0, 0, 0, nil); o.seen = max(o.seen, s.dsp.place.seen)
            for i in 0..<512 { let x = from[i * 2]; o.out = max(o.out, abs(x)); if let z = o.last { o.step = max(o.step, abs(x - z)) }; o.last = x }
            left[s.id] = o
            if let k = s.dsp.key { k.write(c.res0, c.res1, frames: 512) }
            var p = last[s.id] ?? c.res0[0], top: Float = 0
            for i in 0..<512 { jump = max(jump, abs(c.res0[i] - p)); p = c.res0[i]; top = max(top, abs(p)) }
            last[s.id] = p; loud = max(loud, top); quiet = min(quiet, top)
            s.dsp.peakL = max(s.dsp.peakL, top); s.dsp.peakR = s.dsp.peakL
        }
        phase = (phase + 512 * 2 * .pi * 440 / 48000).truncatingRemainder(dividingBy: 2 * .pi)
    }

    /// v64: what the next right-click menu does: nil = open it, "" = only be read, else the entry to choose
    private static var pick: String? = ""
    static var menu: [String] = [], menuMore: [String: [String]] = [:]
    /// v65: the output MASTER's menu asked for
    static var askedOut = "", askedIn = ""                          // v83: and the input
    static func took(_ m: NSMenu) -> Bool {
        menu = m.items.map { $0.isSeparatorItem ? "-" : $0.title }
        let sub = m.items.first { $0.title == "Output" }?.submenu
        menuMore = ["off": m.items.filter { !$0.isSeparatorItem && !$0.isEnabled }.map(\.title),
                    "output": sub?.items.map { $0.isSeparatorItem ? "-" : ($0.state == .on ? "* " : "") + $0.title } ?? []]
        guard let t = pick else { return false }
        if t.hasPrefix("Output/"), let sub {                       // v65: "Output/<device>"
            if let k = sub.items.firstIndex(where: { $0.title == t.dropFirst(7) }) { sub.performActionForItem(at: k) }
        } else if let k = m.items.firstIndex(where: { $0.title == t && !$0.isSeparatorItem }) { m.performActionForItem(at: k) }
        return true
    }
    private static func event(_ t: NSEvent.EventType, _ p: NSPoint, _ w: NSWindow, _ n: Int, _ f: NSEvent.ModifierFlags = []) {
        if let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: f, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: n, pressure: t == .leftMouseUp ? 0 : 1) { NSApp.postEvent(e, atStart: false) }
    }
    /// x, y from the top left of the window's content; win "pop" = the popover on the screen, v82: "plugin" = the plugin window that is open
    static func route(_ path: String, _ b: [String: Any]) -> [String: Any] {
        func num(_ k: String, _ d: Double = 0) -> Double { (b[k] as? NSNumber)?.doubleValue ?? d }
        let pop = NSApp.windows.last { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        guard let w = b["win"] as? String == "pop" ? pop : b["win"] as? String == "plugin" ? PluginWindows.shared.units.first.flatMap(PluginWindows.shared.window) : Shell.shared.window, let cv = w.contentView else { return ["ok": false, "error": "no such window"] }
        func at(_ x: Double, _ y: Double) -> NSPoint { cv.convert(NSPoint(x: x, y: cv.isFlipped ? y : Double(cv.bounds.height) - y), to: nil) }
        let p = at(num("x"), num("y"))
        switch path {
        case "/bench/windows":
            return ["main": Shell.shared.window?.windowNumber ?? 0, "pop": pop?.windowNumber ?? 0, "pop_size": NSStringFromSize(pop?.frame.size ?? .zero), "active": NSApp.isActive]
        case "/bench/size":
            let f = w.frameRect(forContentRect: NSRect(x: 0, y: 0, width: num("w"), height: num("h")))
            w.setFrame(NSRect(x: w.frame.minX, y: w.frame.maxY - f.height, width: f.width, height: f.height), display: true)
            return ["ok": true, "content": NSStringFromSize(w.contentRect(forFrameRect: w.frame).size)]
        case "/bench/press":                                       // v61: {name: a button's title or identifier, win?: pop}
            let n = b["name"] as? String ?? ""
            return ["ok": DrawnButtons.of(w, press: n).contains { $0["id"] as? String == n || $0["title"] as? String == n }]
        case "/bench/click":
            let f: NSEvent.ModifierFlags = b["cmd"] as? Bool == true ? .command : b["shift"] as? Bool == true ? .shift : []        // v98
            for k in 1...max(1, Int(num("count", 1))) { event(.leftMouseDown, p, w, k, f); event(.leftMouseUp, p, w, k, f) }
            return ["ok": true, "view": cv.hitTest(cv.superview?.convert(p, from: nil) ?? p).map { String(describing: type(of: $0)) } ?? ""]
        case "/bench/menu":                                        // the right-click menu of the chip at x, y: its titles; pick = choose one
            guard let v = cv.hitTest(cv.superview?.convert(p, from: nil) ?? p) as? ChipMouseView, let mn = v.makeMenu() else { return ["ok": false] }
            if let k = (b["pick"] as? NSNumber)?.intValue, mn.items.indices.contains(k) { mn.performActionForItem(at: k) }
            let sub = mn.items.first { $0.title == "SIDECHAIN" }?.submenu
            if let t = b["sidechain"] as? String, let sub, let k = sub.items.firstIndex(where: { $0.title == t }) { sub.performActionForItem(at: k) }
            return ["ok": true, "items": mn.items.map(\.title), "sidechain": sub?.items.filter { !$0.isSeparatorItem }.map { ($0.state == .on ? "* " : "") + $0.title } ?? []]
        case "/bench/right":                                       // v64: a right click at x, y; pick = an entry, open = really open the menu
            pick = b["open"] as? Bool == true ? nil : (b["pick"] as? String ?? ""); menu = []; menuMore = [:]
            event(.rightMouseDown, p, w, 1); event(.rightMouseUp, p, w, 1); return ["ok": true]
        case "/bench/iconmenu":                                    // v83: the right-click menu of the menu-bar icon (the bench has no icon): its rows; pick = a row, open = open it over the window
            let mn = Shell.shared.deviceMenu()
            let rows = mn.items.map { ["title": $0.isSeparatorItem ? "-" : $0.title, "on": $0.state == .on, "enabled": $0.isEnabled && !$0.isSeparatorItem, "kind": $0.action.map(NSStringFromSelector) ?? ""] as [String: Any] }
            askedOut = ""; askedIn = ""
            if let k = (b["pick"] as? NSNumber)?.intValue, mn.items.indices.contains(k), ["pickInput:", "pickOutput:"].contains(rows[k]["kind"] as? String) { mn.performActionForItem(at: k) }
            if b["open"] as? Bool == true { RunLoop.main.perform(inModes: [.common]) { mn.popUp(positioning: nil, at: cv.convert(p, from: nil), in: cv) } }
            return ["ok": true, "rows": rows, "asked_output": askedOut, "asked_input": askedIn]
        case "/bench/master":                                      // v65: MASTER's stand-in: {settable?, can_mute?}
            let ms = Master.shared
            if let on = b["settable"] as? Bool { ms.settable = on }
            if let on = b["can_mute"] as? Bool { ms.canMute = on }
            return ["ok": true, "asked_output": askedOut]
        case "/bench/rivals":                                      // v75: {names: programs of the test itself, aamrival...}: the only "other processing" the bench knows
            rivals = (b["names"] as? [String] ?? []).filter { $0.hasPrefix("aamrival") }.map { Rival(id: "daemon." + $0, name: $0, detail: "a test's own program", kind: .daemon($0)) }
            return ["ok": true]
        case "/bench/record": Recorder.folder = URL(fileURLWithPath: b["folder"] as? String ?? NSTemporaryDirectory()); return ["ok": true, "folder": Recorder.folder.path]      // v110: a stand-in for ~/Music
        case "/bench/forward": forward = b["on"] as? Bool ?? false; return ["ok": true, "on": forward]        // v94
        case "/bench/owner": return ["ok": true, "file": E16Owner.file]        // v75: the bench's own E16 owner file
        case "/bench/light": return ["ok": true, "file": E16Light.file]        // v78: and its own light file
        case "/bench/level":                                       // v90: {db}: what the input's level line is fed, the bench has no microphone
            InputLevel.shared.meter.feed(db: Float(num("db", -54)))
            return ["ok": true]
        case "/bench/input":
            let u = b["uid"] as? String ?? ""; input = u.isEmpty ? nil : u; Inputs.shared.refresh(); Mixer.shared.applyRememberedRates()
            return ["ok": true, "input": Inputs.shared.def]
        case "/bench/look":
            look = Set((b["pids"] as? [NSNumber] ?? []).map { $0.int32Value }); Mixer.shared.scan()
            return ["ok": true]
        case "/bench/live":                                        // v71: {pids, out: device uid, frames?: a block that is no setting, stall_ms?}
            if let ms = b["stall_ms"] as? NSNumber { IOWatch.stall = ms.uint32Value * 1000; return ["ok": true] }
            let m = Mixer.shared
            if let u = b["readout"] as? String { Latency.shared.readFrom = u; Latency.shared.read(); return ["ok": true] }
            if let u = b["master"] as? String, u.isEmpty || maySet(u) { master = u; MasterBus.shared.sync(); return ["ok": true, "bus": MasterBus.shared.running] }      // v92
            if let f = b["frames"] as? NSNumber { Latency.shared.trial = f.uint32Value }
            if let u = b["out"] as? String {
                real = true; out = u; look = Set((b["pids"] as? [NSNumber] ?? []).map { $0.int32Value }); m.scan()
                for s in m.strips where s.outUID != u && !s.objects.isEmpty { m.setOut(s, uid: u) }
            }
            Latency.shared.apply()
            return ["ok": !m.strips.isEmpty, "error": m.strips.first?.error ?? "no strip", "block": m.strips.map { DevRate.block($0.aggID) }]
        case "/bench/state":                                       // v86: {app, index}: the plug-in's settings as they are saved, a property list
            guard let fx = Mixer.shared.find(b["app"] as? String ?? "")?.fx, fx.indices.contains(Int(num("index"))), let st = fx[Int(num("index"))].au.fullState,
                  let d = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0) else { return ["ok": false] }
            return ["ok": true, "state": d.base64EncodedString()]
        case "/bench/feed":                                        // v56: {app, sound: on | silent | gone}
            guard let s = Mixer.shared.find(b["app"] as? String ?? "") else { return ["ok": false, "error": "no such strip"] }
            let how = b["sound"] as? String ?? "on"
            q.sync { still.remove(s.id); gone.remove(s.id); if let v = (b["level"] as? NSNumber)?.doubleValue { levels[s.id] = max(0, min(1, v)) }; if how == "silent" { still.insert(s.id) } else if how == "gone" { gone.insert(s.id) } }
            return ["ok": true]
        case "/bench/drag":
            let z = at(num("to_x"), num("to_y"))
            event(.leftMouseDown, p, w, 1)
            for k in 1...12 { let f = CGFloat(k) / 12; event(.leftMouseDragged, NSPoint(x: p.x + (z.x - p.x) * f, y: p.y + (z.y - p.y) * f), w, 1) }
            event(.leftMouseUp, z, w, 1); return ["ok": true]
        case "/bench/key":
            let c = b["chars"] as? String ?? ""
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: b["cmd"] as? Bool == true ? .command : [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: UInt16(num("code"))) {
                    // v82: the bench is never active, so its queue gives every key to the mixer's window; a list hanging from a plugin window gets them itself
                    if w === pop, !PluginWindows.shared.units.isEmpty { w.sendEvent(e) } else { NSApp.postEvent(e, atStart: false) }
                }
            }
            return ["ok": true]
        case "/bench/wheel":
            guard let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(num("dy")), wheel2: Int32(num("dx")), wheel3: 0), let e = NSEvent(cgEvent: c) else { return ["ok": false] }
            let v = cv.hitTest(cv.superview?.convert(p, from: nil) ?? p)
            let fader = Selection.shared.id != nil && Selection.faderTakes(at: p, in: w, dx: num("dx"), dy: num("dy"))
            if !fader { v?.scrollWheel(with: e) }
            return ["ok": true, "view": v.map { String(describing: type(of: $0)) } ?? "", "fader_takes_it": fader]
        case "/bench/views":                                       // a plugin's view tree, to see how it is built
            func tree(_ v: NSView, _ d: Int) -> [String] { [String(repeating: "  ", count: d) + "\(type(of: v)) \(NSStringFromRect(v.frame))"] + (d > 4 ? [] : v.subviews.flatMap { tree($0, d + 1) }) }
            return ["trees": (Mixer.shared.panelStrip?.fx ?? []).compactMap { $0.vc.map { tree($0.view, 0) } }]
        case "/bench/resize":                                      // as if the plugin changed its own size
            guard let fx = Mixer.shared.panelStrip?.fx, fx.indices.contains(Int(num("index"))), let v = fx[Int(num("index"))].vc?.view else { return ["ok": false] }
            v.setFrameSize(NSSize(width: num("w"), height: num("h"))); return ["ok": true]
        case "/bench/audio":
            return q.sync {
                let o: [String: Any] = ["blocks": blocks, "dry": dry, "bad": bad, "largest_step": Double(jump), "loudest_block": Double(loud), "quietest_block": Double(quiet), "longest_gap_ms": longest * 1000,
                                        "strips": left.mapValues { ["out": Double($0.out), "step": Double($0.step), "seen": Double($0.seen)] }]
                if b["reset"] as? Bool == true { blocks = 0; dry = 0; bad = 0; jump = 0; loud = 0; quiet = 1; longest = 0; last = [:]; left = [:] }
                return o
            }
        default: return ["ok": false, "error": "unknown"]
        }
    }
}
