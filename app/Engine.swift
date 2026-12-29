// Engine.swift: one fader and one meter for every app that makes sound on this Mac.
// How: a CoreAudio process tap per app (macOS 14.2+, no driver). The tap takes the app's sound away from the speakers
// (CATapMuteBehavior .mutedWhenTapped) and this app plays it again on the same speakers at the fader's level, measuring it
// on the way for the meter. If this app quits or crashes, macOS removes the taps and every app sounds as before.
// Permission: System Audio Recording (asked by macOS at the first tap).
import Foundation
import CoreAudio
import AudioToolbox
import AppKit
import Darwin
import QuartzCore

/// what the audio thread reads and writes; plain numbers, no locks
/// v33: gain above 0 dB can push a sample past full scale. Only while the gain is above unity (so every channel at or below 0 dB
/// stays bit for bit as it was) a soft limiter takes the peaks: straight to 0.9, then a tanh knee that never passes 1.0.
@inline(__always) func softLimit(_ x: Float, _ hit: inout Bool) -> Float {
    let a = x < 0 ? -x : x
    if a <= 0.9 { return x }
    hit = true
    let y = 0.9 + 0.1 * tanhf((a - 0.9) / 0.1)
    return x < 0 ? -y : y
}

final class DSP {
    var metered = true             // false on the bench: there the meter shows the rack's own sound (Bench.swift)
    let place: Place               // v68: the fader, mute and duck, before or after the rack (Place.swift)
    var cur: Float { place.gain }  // linear gain now (ramped)
    init(master: Bool = false) { place = Place(device: master) }
    var peakL: Float = 0, peakR: Float = 0
    var chain: FXChain?            // the app's effect rack (Rack.swift); nil = straight through
    var feed: BusFeed?             // v52: set while MASTER has plugins: the sound goes to the master bus (MasterBus.swift), not out
    var key: KeyRing?              // v56: set while a plugin on another strip listens to this one (Sidechain.swift)
    var rec: KeyRing?              // v110: set while the channel is recorded (Record.swift)
    // v15, to see where a tap stops: how often the audio thread called, what it was handed, the loudest sample ever
    var calls = 0, inBufs = 0, inBytes = 0, outBufs = 0, outBytes = 0
    var rawPeak: Float = 0
    let watch = IOWatch()          // v71: dropouts and load of its audio callback (Latency.swift)
    var clips = 0                  // v33: buffers whose gain-boosted samples went past full scale (the limiter held them)
    /// v29: the input buffers that belong to the OUTPUT device, before the tap's own. An aggregate built on a device that also
    /// has inputs (BlackHole 2ch, Mantra VirtualCam, ZoomAudioDevice) hands the IOProc that device's input first and the tap
    /// after it; up to v28 render read buffer 0 = BlackHole's own input (silence, or our own sound again), never the app.
    var inSkip = 0
}

final class Strip: ObservableObject, Identifiable {
    let id: String                 // bundle identifier, or the process name
    let name: String
    let icon: NSImage?
    /// the fader, -60 (off) ... +6. v26: not published; the cap and the dB readout watch `live` only (a glide changes it every
    /// frame and the whole column redrew with it in v25)
    var db: Float { didSet { if live.v != db { live.v = db } } }
    let live: Live
    @Published var mute = false
    @Published var clip = false                 // v33: red clip light (held 1.5 s)
    var clipSeen = 0, clipUntil = Date.distantPast
    @Published var sounding = false
    /// 0...1, for the screen. v26: the meter in its own small object, so 25 updates a second redraw two bars, not the column
    let levels = Levels()
    var meterL: Float = 0 { didSet { if levels.l != meterL { levels.l = meterL } } }
    var meterR: Float = 0 { didSet { if levels.r != meterR { levels.r = meterR } } }
    @Published var error = ""                   // the tap and its device (build)
    @Published var recording = false            // v110: Record.swift
    @Published var recordError = ""
    @Published var fxError = ""                 // v52: the rack (prepare); cleared by the next prepare that starts every plugin
    var rackRate: Double = 0                    // v52: the rate the plugins run at (0 = no rack); differs from `rate` when the rack converts
    var problem: String { [error, fxError].filter { !$0.isEmpty }.joined(separator: "; ") }   // the exclamation mark shows this
    @Published var fx: [FXUnit] = [] { didSet { Mixer.shared.countRows() } }        // the rack, in order
    @Published var removed: [Removed] = [] { didSet { Mixer.shared.countRows() } }  // v50: plugins taken out in the last eight seconds, still whole, for Undo
    var restoring = false                   // v50: its plugins are still being loaded at the start; nothing is saved meanwhile
    var rate: Double = 48000
    // v51: sample rates. inRate = the device the app plays into, outRate = the device it is heard on; converting = the bridge runs
    @Published var inRate: Double = 0
    @Published var outRate: Double = 0
    @Published var converting = false
    @Published var delayMs: Double = 0
    @Published var underruns = 0
    @Published var rateText = ""
    var bridge: RateBridge?
    var builtInRate: Double = 0, builtOutRate: Double = 0
    var inUID = ""                          // the device the application really plays into (read each scan); "" = the Mac's default
    var playsUID = ""                       // the last non-empty answer of CoreAudio, kept while the app is merely silent ("" = it followed the default)
    var builtInUID = "", builtDirect = true
    var rateApplied = false                  // the rate Marko chose for this channel is asked for once per run
    var objects: [AudioObjectID] = []
    var pids: [pid_t] = []
    var test = false                        // v66: every process of it is a test player: the strip goes when they do
    let dsp: DSP
    let feed = BusFeed()                     // v52: its way into the master bus
    var tapID = AudioObjectID(kAudioObjectUnknown), aggID = AudioObjectID(kAudioObjectUnknown)
    var procID: AudioDeviceIOProcID?
    var builtFor: [AudioObjectID] = [], builtOut = ""
    var lastSound = Date.distantPast
    @Published var outUID: String           // "" = the Mac's default output; else the UID of the strip's own device (v16)
    @Published var rackOff: Bool            // v65: the whole rack bypassed (Mixer.setRackOff); every plugin keeps its own bypass
    @Published var rackPost: Bool           // v68: the whole rack after the fader (Mixer.setRackPost)
    @Published var colour: [Int]?           // v21: the colour Marko chose (0-127 each, the E16's numbers); nil = the app's default
    init(id: String, name: String, icon: NSImage?, db: Float) {
        self.id = id; self.name = name; self.icon = icon; self.db = db; self.live = Live(db)
        self.outUID = UserDefaults.standard.string(forKey: "out." + id) ?? ""
        self.rackOff = Mixer.racksOff.contains(id)
        self.rackPost = Mixer.racksPost.contains(id)
        self.dsp = DSP(master: id == Master.id)
        dsp.place.post = rackPost; dsp.place.settle()
        self.colour = UserDefaults.standard.array(forKey: "colour." + id) as? [Int]
    }
}

final class Mixer: ObservableObject {
    static let shared = Mixer()
    @Published var strips: [Strip] = [] { didSet { countRows() } }
    @Published private(set) var rackRows = 2             // v60: the rows of the longest rack: its slots, the empty one, UNDO, the In row
    /// v64: the strips Marko hid, by id, and whether the window draws them all the same (Hide.swift)
    @Published var hidden = Set(UserDefaults.standard.stringArray(forKey: "hidden") ?? [])
    @Published var showHidden = false
    func countRows() { let n = (front + [masterRack]).map { $0.fx.count + ($0.removed.isEmpty ? 0 : 1) + 2 }.max() ?? 2; if n != rackRows { rackRows = n } }
    @Published var outs: [OutDev] = []          // every device that can play (v16)
    @Published var defaultOut = ""              // the UID of the Mac's default output
    @Published var rateLine = ""                // v51: one plain line when a rate change was refused
    var ratesApplied = Set<String>()            // v51: devices whose remembered rate was asked for already
    @Published var duckDb: Float = 0            // 0 = no duck; negative while someone speaks
    @Published var duckDepth: Float = UserDefaults.standard.object(forKey: "duckDepth") as? Float ?? -30
    @Published var permission = ""
    /// the plugin side: Mantra PatchWork. v50: remembered, with the app it shows
    @Published var drawerOpen = false { didSet { if drawerOpen != oldValue { UserDefaults.standard.set(drawerOpen, forKey: "drawerOpen") } } }
    @Published var panelStrip: Strip?
    /// another per-app mixer is running (SoundSource taps and replays every app through arkaudiod): two mixers double the sound,
    /// so while it runs this app holds NO taps and says so. (Found 12.12.2026: djay Pro was tapped by both.)
    @Published var conflict = ""
    /// v26: the part of `conflict` about another per-app mixer, the banner over the strips (the volume part is shown under
    /// MASTER's fader, so the strips never move down while a fader glides)
    @Published var rivalConflict = ""
    static let rivals = ["com.rogueamoeba.soundsource": "SoundSource", "com.rogueamoeba.audiohijack": "Audio Hijack",
                         "com.rogueamoeba.Loopback": "Loopback", "com.bitgapp.eqmac": "eqMac", "com.bgmfirefox.BackgroundMusic": "Background Music"]
    /// Marko, 12.12.2026: "add the button which says close all other audio processing, and then it will be only app which
    /// is controlling output of this computer." Quits every other per-app sound processor we know, stops the router daemon
    /// they leave behind, and switches off the Voice Engine's own duck (it now asks this mixer). Returns what it did.
    @discardableResult func takeOver() -> [String] {
        var did: [String] = []
        for a in NSWorkspace.shared.runningApplications { if let n = Self.rivals[a.bundleIdentifier ?? ""] { a.terminate(); did.append("quit " + n) } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
            for a in NSWorkspace.shared.runningApplications where Self.rivals[a.bundleIdentifier ?? ""] != nil { a.forceTerminate() }
            let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/killall"); k.arguments = ["arkaudiod"]; try? k.run()
        }
        CFPreferencesSetAppValue("duckOthers" as CFString, kCFBooleanFalse, "community.auroville.voiceengine" as CFString)
        CFPreferencesAppSynchronize("community.auroville.voiceengine" as CFString); did.append("Voice Engine: its own duck off")
        return did
    }
    static let routers: Set<String> = ["arkaudiod", "coreaudiod", "audiomxd", "AirPlayXPCHelper"]
    var duckExceptPids: Set<pid_t> = []
    var duckExceptNames: [String] = []
    var duckUntil = Date.distantPast
    private var scanTimer: Timer?, meterTimer: Timer?
    private var restored = false                // v30: the first scan has brought back the strips of the last run
    private let io = DispatchQueue(label: "mixer.io", qos: .userInteractive)

    private var lookTimer: Timer?
    func start() {
        lookTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in self?.lookAtShown() }
        MasterBus.shared.boot()
        if Bench.on { Bench.strips() } else {
            scan()
            scanTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.scan() }
        }
        // v57: in the common modes, so the meters (here and on a remote) do not stop while a menu is open or the window is resized
        let mt = Timer(timeInterval: 1.0 / 25, repeats: true) { [weak self] _ in self?.meters(); Push.shared.turn() }
        RunLoop.main.add(mt, forMode: .common); meterTimer = mt
    }

    // MARK: levels
    static func lin(_ db: Float) -> Float { db <= -59.5 ? 0 : powf(10, db / 20) }
    func ducked(_ s: Strip) -> Bool {
        guard duckDb < 0 else { return false }
        if s.pids.contains(where: { duckExceptPids.contains($0) }) { return false }
        let n = s.name.lowercased()
        return !duckExceptNames.contains { n.contains($0.lowercased()) }
    }
    // the bottom of the fader (-60) is silence, not a quiet -60 dB (v14)
    // v68: in two parts, because the fader may stand before the rack; mute, duck and MASTER's boost never do
    func apply() {
        for s in strips {
            s.dsp.place.fader = s.db <= -59.9 ? 0 : Self.lin(s.db)
            s.dsp.place.rest = s.mute ? 0 : Self.lin(Master.shared.boost) * (ducked(s) ? Self.lin(duckDb) : 1)
        }
        MasterBus.shared.follow()
    }

    func set(_ s: Strip, db: Float? = nil, mute: Bool? = nil) {
        if let d = db { s.db = max(-60, min(12, d)); saveLater("db." + s.id, s.db) }
        if let m = mute { s.mute = m }
        apply()
    }
    /// v32 (Marko, 14.12.2026: "the upper left button should have reset ... all faders come to their default values, basically not
    /// gaining and not reducing"): every app strip to unity, 0 dB, and un-muted (mute = channel off, so unity means on). MASTER (the
    /// Mac's own volume), the duck, outputs, colours and racks are not touched. Returns how many strips were not at unity before.
    @discardableResult func resetAll() -> Int {
        var changed = 0
        for s in strips {
            stopGlide(s)
            if s.db != 0 || s.mute { changed += 1 }
            s.db = 0; s.mute = false; saveLater("db." + s.id, 0)
        }
        let ms = Master.shared
        if ms.settable { if abs(ms.live.v) > 0.05 || ms.boost > 0 { changed += 1 }; ms.set(db: 0) }
        if ms.mute && ms.canMute { ms.set(mute: false); changed += 1 }
        apply()
        return changed
    }
    // v26: a fader is saved once, half a second after it stopped moving (v25 wrote UserDefaults on every frame of a glide)
    private static var saves: [String: (Float, DispatchWorkItem)] = [:]
    func saveLater(_ key: String, _ v: Float) {
        Mixer.saves[key]?.1.cancel()
        let w = DispatchWorkItem { UserDefaults.standard.set(v, forKey: key); Mixer.saves[key] = nil }
        Mixer.saves[key] = (v, w)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
    func flushSaves() { for (k, e) in Mixer.saves { e.1.cancel(); UserDefaults.standard.set(e.0, forKey: k) }; Mixer.saves = [:] }

    // v26: another app moved the Mac's volume while MASTER was moving (Master.heardVolume). The fader keeps AAM's value and
    // the window says so for four seconds, instead of jumping (MIDI to Key Stroke on E16 knob 1 was such an app).
    static var volumeConflictUntil: CFTimeInterval = 0
    static var volumeConflicts = 0
    static var lastOutsideVolume: Float = -1
    func volumeConflict(_ v: Float) {
        Mixer.volumeConflictUntil = CACurrentMediaTime() + 4; Mixer.volumeConflicts += 1; Mixer.lastOutsideVolume = v
        updateConflict(rival: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.1) { [weak self] in self?.updateConflict(rival: nil) }
    }
    private static var rivalText = ""
    func updateConflict(rival: String?) {
        if let r = rival { Mixer.rivalText = r; if r != rivalConflict { rivalConflict = r } }
        var parts: [String] = []
        if !Mixer.rivalText.isEmpty { parts.append(Mixer.rivalText) }
        if CACurrentMediaTime() < Mixer.volumeConflictUntil {
            parts.append("Another app is changing the volume (it set \(Int((Mixer.lastOutsideVolume * 100).rounded())) % while MASTER was moving). MASTER keeps its own value. Volume keys, Control Centre or MIDI to Key Stroke?")
        }
        let w = CACurrentMediaTime() < Mixer.volumeConflictUntil ? "another app is changing the volume" : ""
        if Master.shared.warning != w { Master.shared.warning = w }
        let c = parts.joined(separator: "  ")
        if c != conflict { conflict = c }
    }
    /// how deep a duck goes, -60 ... -3 dB; kept (v74: one way for the stepper and the API)
    func setDuckDepth(_ v: Float) { duckDepth = max(-60, min(-3, v)); UserDefaults.standard.set(duckDepth, forKey: "duckDepth") }
    func duck(db: Float?, exceptPids: [pid_t], exceptNames: [String], seconds: Double) {
        duckDb = min(0, db ?? duckDepth); duckExceptPids = Set(exceptPids); duckExceptNames = exceptNames
        duckUntil = Date().addingTimeInterval(seconds); apply()
    }
    func unduck() { duckDb = 0; apply() }
    /// the gear's Test duck and its MIDI button: on for 5 seconds, or off
    func testDuck() { if duckDb < 0 { unduck() } else { duck(db: nil, exceptPids: [], exceptNames: [], seconds: 5) } }
    func find(_ q: String) -> Strip? {
        let l = q.lowercased()
        return strips.first { $0.id.lowercased() == l || $0.name.lowercased() == l } ?? strips.first { $0.name.lowercased().contains(l) }
    }

    private func meters() {
        if duckDb < 0 && Date() > duckUntil { unduck() }         // a duck nobody took back ends by itself
        func show(_ p: Float, _ old: Float) -> Float {
            let v = p <= 0.00001 ? 0 : max(0, min(1, (20 * log10f(p) + 60) / 60))      // -60 dB ... 0 dB
            return v >= old ? v : max(v, old - 0.04)                                    // falls back slowly
        }
        var ml: Float = 0, mr: Float = 0
        for s in strips {
            if s.dsp.clips != s.clipSeen { s.clipSeen = s.dsp.clips; s.clipUntil = Date().addingTimeInterval(1.5) }
            let c = Date() < s.clipUntil; if c != s.clip { s.clip = c }
            let l = s.dsp.peakL, r = s.dsp.peakR
            s.dsp.peakL = 0; s.dsp.peakR = 0
            let nl = show(l, s.meterL), nr = show(r, s.meterR)
            if nl != s.meterL { s.meterL = nl }; if nr != s.meterR { s.meterR = nr }
            if l > 0.0005 || r > 0.0005 { s.lastSound = Date() }
            // v21: MASTER's meter is the loudest app after its fader: what this mixer hands the output (nothing is captured
            // for it; the system volume comes after it)
            ml = max(ml, l * s.dsp.cur); mr = max(mr, r * s.dsp.cur)
        }
        let ms = Master.shared
        let ql = show(ml, ms.meterL), qr = show(mr, ms.meterR)
        if ql != ms.meterL { ms.meterL = ql }; if qr != ms.meterR { ms.meterR = qr }
    }

    // MARK: who makes sound
    private static func sys<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ zero: T) -> T? {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v = zero, size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    private static func str(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var u: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &u) == noErr, let s = u else { return "" }
        return s.takeRetainedValue() as String
    }
    static func processObjects() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var list = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &list) == noErr else { return [] }
        return list
    }
    static func defaultOutputUID() -> String {
        guard let dev = sys(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), dev != 0 else { return "" }
        return str(dev, kAudioDevicePropertyDeviceUID)
    }
    private static func parent(_ pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        return n > 0 ? pid_t(info.pbi_ppid) : 0
    }
    static func procNameOf(_ pid: pid_t) -> String { procName(pid) }
    static func ownerName(_ pid: pid_t) -> String { owner(pid).name }
    private static func procName(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 1024)
        return proc_name(pid, &buf, 1024) > 0 ? String(cString: buf) : ""
    }
    /// the app a sounding process belongs to: itself, or the app above its helpers (Chrome Helper -> Google Chrome)
    private static func owner(_ pid: pid_t) -> (id: String, name: String, icon: NSImage?) {
        var p = pid
        for _ in 0..<6 {
            if let a = NSRunningApplication(processIdentifier: p), a.activationPolicy != .prohibited || p == pid,
               !Naming.interpreter(a.executableURL?.lastPathComponent ?? ""),         // v63: Python.app is not a name
               let n = a.localizedName, a.bundleURL?.pathExtension == "app", !(a.bundleURL?.path.contains(".app/Contents/") ?? false) {
                return (a.bundleIdentifier ?? n, n, a.icon)
            }
            let up = parent(p); if up <= 1 { break }; p = up
        }
        return Naming.of(pid, proc: procName(pid))
    }

    /// no strip has sounded for ten seconds: a restart (an update) cuts nobody's music
    var silent: Bool { !Recorder.shared.any && !strips.contains { Date().timeIntervalSince($0.lastSound) < 10 } }

    func scan() {
        if Bench.on && Bench.look.isEmpty { Bench.outs(); return }            // v57: the bench never looks at a real app (until v56 POST /set {out} brought them in and tapped them)
        let me = getpid()
        let rival = NSWorkspace.shared.runningApplications.compactMap { Self.rivals[$0.bundleIdentifier ?? ""] }.first
        let c = rival.map { "\($0) is running. It is a per-app mixer too: two mixers double the sound. Quit \($0) and this mixer takes over; until then it holds no taps." } ?? ""
        updateConflict(rival: c)
        if rival != nil { for s in strips where s.tapID != kAudioObjectUnknown { teardown(s); s.builtFor = [] }; return }
        var groups: [String: (name: String, icon: NSImage?, objs: [AudioObjectID], pids: [pid_t], running: Bool)] = [:]
        for o in Self.processObjects() {
            guard let pid = Self.sys(o, kAudioProcessPropertyPID, pid_t(0)), pid != me, pid > 0, !Bench.on || Bench.look.contains(pid) else { continue }
            if Self.routers.contains(Self.procName(pid)), !Bench.on { continue }      // a router daemon is never a strip
            let out = (Self.sys(o, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 0) != 0
            let own = Self.owner(pid)
            var g = groups[own.id] ?? (own.name, own.icon, [], [], false)
            g.objs.append(o); g.pids.append(pid); g.running = g.running || out
            groups[own.id] = g
        }
        refreshOuts()
        applyRememberedRates()
        let out = Self.defaultOutputUID()
        var changed = false
        // v30: the strips shown when AAM last ran come back at its start, sounding or not (their app still has audio objects),
        // so the E16 knobs are the same after a restart; until v29 only the apps sounding at that moment got a strip back and
        // every knob after a missing one moved left.
        let shown = Set(UserDefaults.standard.stringArray(forKey: "shown") ?? [])
        for (id, g) in groups {
            var s = strips.first { $0.id == id }
            if s == nil {
                let back = !restored && shown.contains(id)
                guard g.running || back || Bench.on else { continue }        // a strip appears when the app first makes sound
                let st = Strip(id: id, name: g.name, icon: g.icon, db: UserDefaults.standard.object(forKey: "db." + id) as? Float ?? 0)
                if back { st.lastSound = Date() }                 // the ten minutes before it goes count from now
                strips.append(st); s = st; changed = true; restoreRack(st)
            }
            guard let strip = s else { continue }
            if strip.pids != g.pids { strip.pids = g.pids; strip.test = g.pids.allSatisfy(Naming.isTest) }
            if strip.sounding != g.running { strip.sounding = g.running }
            let objs = g.objs.sorted()
            strip.inUID = playsInto(strip, objs: objs, def: out)
            let want = outFor(strip, out)
            if !strip.rateApplied { strip.rateApplied = true; applyChannelRate(strip, out) }
            if objs != strip.builtFor || want != strip.builtOut || ratesMoved(strip, out, want) { teardown(strip); strip.objects = objs; build(strip, want) }
        }
        for s in strips where groups[s.id] == nil && !Bench.on {
            if s.sounding { s.sounding = false }
            if s.tapID != kAudioObjectUnknown { teardown(s) }
            if s.test || Date().timeIntervalSince(s.lastSound) > 600 { Latency.shared.left(s); s.fx.forEach { PluginWindows.shared.close($0) }; strips.removeAll { $0.id == s.id }; changed = true }      // gone for ten minutes; a test player at once
        }
        // v14: every app keeps its place (and so its E16 knob) for good: a new app goes to the end, nothing shifts when
        // another app starts or stops sounding. Until v13 the strips were sorted by name, so a new app pushed the others
        // one knob to the right (Marko, 12.12.2026: "these apps are somehow mixed").
        if changed {
            var order = UserDefaults.standard.stringArray(forKey: "order") ?? []
            for st in strips where !st.test && !order.contains(st.id) { order.append(st.id) }      // a test takes no place
            UserDefaults.standard.set(order, forKey: "order")
            strips.sort { (order.firstIndex(of: $0.id) ?? 9999) < (order.firstIndex(of: $1.id) ?? 9999) }
            UserDefaults.standard.set(strips.map { $0.id }, forKey: "shown")
        }
        restored = true
        for s in strips { updateRateInfo(s, out) }
        Recorder.shared.sweep()
        findPanel()
        MasterBus.shared.sync()
        syncKeys()
        apply()
    }

    /// v50: the plugin side shows the app it showed before; an app that has gone is no longer shown
    func findPanel() {
        if let p = panelStrip, !rackStrips.contains(where: { $0 === p }) { panelStrip = nil }
        if panelStrip == nil, let id = UserDefaults.standard.string(forKey: "panelStrip"), let s = rackStrips.first(where: { $0.id == id }) { panelStrip = s }
    }

    // MARK: the tap of one app
    private func build(_ s: Strip, _ uid: String) {
        guard !Bench.on || Bench.real, !uid.isEmpty, !s.objects.isEmpty else { return }
        // v51: the app plays into the device its process objects name (rate IN); this strip is heard on `uid` (rate OUT). Same rate, or the
        // same device: today's path, untouched. Else the tap runs on the device the app plays into and a bridge converts.
        let inUID = s.inUID.isEmpty ? Self.defaultOutputUID() : s.inUID      // v51: read from the app's own process objects (playsInto), not the Mac's default
        let (inR, outR, direct) = path(inUID, uid)
        let clockUID = Rates.clock(direct: direct, inUID: inUID, outUID: uid)
        let desc = CATapDescription(__stereoMixdownOfProcesses: s.objects.map { NSNumber(value: $0) })
        desc.uuid = UUID(); desc.name = "Application Audio Mixer: " + s.name; desc.isPrivate = true; desc.muteBehavior = .mutedWhenTapped
        var t = AudioObjectID(kAudioObjectUnknown)
        var st = AudioHardwareCreateProcessTap(desc, &t)
        guard st == noErr, t != kAudioObjectUnknown else { fail(s, "tap refused (\(st))"); return }
        s.tapID = t
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Application Audio Mixer", kAudioAggregateDeviceUIDKey: "mantra.appmixer." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: clockUID, kAudioAggregateDeviceClockDeviceKey: clockUID,
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: clockUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: false, kAudioSubTapUIDKey: desc.uuid.uuidString]]]
        var a = AudioObjectID(kAudioObjectUnknown)
        st = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &a)
        guard st == noErr, a != kAudioObjectUnknown else { fail(s, "device refused (\(st))"); return }
        s.aggID = a
        Latency.give(a, Latency.shared.want); s.dsp.watch.fresh = true      // v71
        var rate = Float64(48000), rsz = UInt32(MemoryLayout<Float64>.size)
        var ra = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(a, &ra, 0, nil, &rsz, &rate) != noErr || rate <= 0 { rate = 48000 }
        Recorder.shared.rate(s, rate)               // v110
        if s.rate != rate { s.rate = rate; if !s.fx.isEmpty { prepare(s) } }
        let d = s.dsp
        d.inSkip = Self.inputBuffers(Self.device(uid: clockUID))      // v29: the tap's buffers come after the device's own inputs
        apply(); d.place.step = 1 / Float(rate * 0.05); d.place.settle()
        var br: RateBridge?
        if !direct {
            Latency.give(Self.device(uid: uid), Latency.shared.want)
            br = RateBridge(inRate: rate, outRate: outR, outDev: Self.device(uid: uid), inBlock: DevRate.block(a))
            guard let b = br else { fail(s, "no converter (\(Rates.label(rate)) to \(Rates.label(outR)))"); return }
            let bs = b.start()
            guard bs == noErr else { fail(s, "the output device would not start (\(bs))"); return }
            s.bridge = b
        }
        let bridge = br
        var p: AudioDeviceIOProcID?
        let hz = rate
        st = AudioDeviceCreateIOProcIDWithBlock(&p, a, io) { _, inData, _, outData, outTime in
            d.watch.begin(outTime, outData); defer { d.watch.end(hz) }
            if let k = d.rec { RecordTap.write(k, inData, skip: d.inSkip) }      // v110: before the rack, the fader and the mute
            let c = d.chain
            if let c = c { Mixer.renderFX(d, c, inData, outData) } else { Mixer.render(d, inData, outData) }
            if let k = d.key { KeyTap.write(k, c, inData, outData, skip: d.inSkip) }
            if let f = d.feed { f.write(outData, outTime, hz) }
            if let b = bridge { b.push(outData, outTime) }
        }
        guard st == noErr, let pp = p else { fail(s, "no IOProc (\(st))"); return }
        s.procID = pp
        st = AudioDeviceStart(a, pp)
        guard st == noErr else { fail(s, "would not start (\(st)). System Audio Recording allowed?"); return }
        s.builtFor = s.objects; s.builtOut = uid; s.builtInRate = inR; s.builtOutRate = outR; s.builtInUID = inUID; s.builtDirect = direct
        if !s.error.isEmpty { s.error = "" }
        if !permission.isEmpty { permission = "" }
    }
    /// v29: a device's id from its UID
    static func device(uid: String) -> AudioObjectID {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var u: CFString = uid as CFString, d = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        let st = withUnsafePointer(to: &u) { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &d) }
        return st == noErr ? d : AudioObjectID(kAudioObjectUnknown)
    }
    /// v29: how many input buffers a device hands an IOProc (its input streams); 0 for a device with no input
    static func inputBuffers(_ d: AudioObjectID) -> Int {
        guard d != kAudioObjectUnknown else { return 0 }
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(d, &a, 0, nil, &size) == noErr, size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16); defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(d, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return Int(raw.assumingMemoryBound(to: AudioBufferList.self).pointee.mNumberBuffers)
    }
    private func fail(_ s: Strip, _ why: String) {
        teardown(s); s.builtFor = s.objects; s.builtOut = outFor(s, Self.defaultOutputUID())       // not tried again until something changes
        s.error = why
        permission = "A tap was refused. Allow this app under System Settings, Privacy & Security, Screen & System Audio Recording (System Audio Recording Only)."
    }
    func teardown(_ s: Strip) {
        s.bridge?.stop(); s.bridge = nil
        if let p = s.procID, s.aggID != kAudioObjectUnknown { AudioDeviceStop(s.aggID, p); AudioDeviceDestroyIOProcID(s.aggID, p) }
        s.procID = nil
        if s.aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(s.aggID); s.aggID = AudioObjectID(kAudioObjectUnknown) }
        if s.tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(s.tapID); s.tapID = AudioObjectID(kAudioObjectUnknown) }
        s.builtFor = []; s.builtOut = ""
    }
    func teardownAll() { for s in strips { teardown(s) } }

    /// the app's sound in, the same sound out at the fader's level; the peak before the fader goes to the meter.
    /// Runs on the audio thread: no allocation, no locks.
    static func render(_ g: DSP, _ inData: UnsafePointer<AudioBufferList>, _ outData: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        let outs = UnsafeMutableAudioBufferListPointer(outData)
        let skip = g.inSkip            // v29: the tap's buffers start after the output device's own inputs
        g.calls &+= 1; g.inBufs = ins.count; g.inBytes = ins.count > skip ? Int(ins[skip].mDataByteSize) : 0; g.outBufs = outs.count; g.outBytes = outs.count > 0 ? Int(outs[0].mDataByteSize) : 0
        var frames = 0
        for b in outs { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0 else { return }
        let (g0, g1) = g.place.begin(frames, late: 0); defer { g.place.skip() }
        let lim = g0 > 1.0001 || g1 > 1.0001; var hit = false
        var ib = skip, ic = 0, ch = 0
        var pl = g.peakL, pr = g.peakR
        for b in outs {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)); let fr = Int(b.mDataByteSize) / (4 * n)
            for c in 0..<n {
                while ib < ins.count && ic >= max(1, Int(ins[ib].mNumberChannels)) { ib += 1; ic = 0 }
                if ib < ins.count, let src = ins[ib].mData?.assumingMemoryBound(to: Float.self) {
                    let st = max(1, Int(ins[ib].mNumberChannels)), sf = Int(ins[ib].mDataByteSize) / (4 * st)
                    let m = min(fr, sf)
                    var pk: Float = 0
                    for i in 0..<m {
                        let x = src[i * st + ic]; let ax = x < 0 ? -x : x
                        if ax > pk { pk = ax }
                        let y = x * (g0 + (g1 - g0) * Float(i) / Float(fr))
                        d[i * n + c] = lim ? softLimit(y, &hit) : y
                    }
                    if pk > g.rawPeak { g.rawPeak = pk }
                    if m < fr { for i in m..<fr { d[i * n + c] = 0 } }
                    if ch == 0 { if pk > pl { pl = pk } } else if ch == 1 { if pk > pr { pr = pk } }
                    ic += 1
                } else {
                    for i in 0..<fr { d[i * n + c] = 0 }
                }
                ch += 1
            }
        }
        if hit { g.clips &+= 1 }
        g.peakL = pl; g.peakR = ch > 1 ? pr : pl
    }
    /// the same with a rack: tap -> two plain channels (meter here) -> the effects -> fader -> speakers; v68: or the fader before them
    static func renderFX(_ g: DSP, _ c: FXChain, _ inData: UnsafePointer<AudioBufferList>, _ outData: UnsafeMutablePointer<AudioBufferList>) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        let outs = UnsafeMutableAudioBufferListPointer(outData)
        let skip = g.inSkip
        g.calls &+= 1; g.inBufs = ins.count; g.inBytes = ins.count > skip ? Int(ins[skip].mDataByteSize) : 0; g.outBufs = outs.count; g.outBytes = outs.count > 0 ? Int(outs[0].mDataByteSize) : 0
        var frames = 0
        for b in outs { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0, frames <= FXChain.cap else { render(g, inData, outData); return }
        var ch = 0
        var pl = g.peakL, pr = g.peakR
        for (bi, b) in ins.enumerated() where bi >= skip {
            guard let src = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let st = max(1, Int(b.mNumberChannels)), sf = min(frames, Int(b.mDataByteSize) / (4 * st))
            for k in 0..<st where ch < 2 {
                let dst = ch == 0 ? c.a0 : c.a1
                var pk: Float = 0
                for i in 0..<sf { let x = src[i * st + k]; dst[i] = x; let ax = x < 0 ? -x : x; if ax > pk { pk = ax } }
                if sf < frames { for i in sf..<frames { dst[i] = 0 } }
                if ch == 0 { if pk > pl { pl = pk } } else { if pk > pr { pr = pk } }
                ch += 1
            }
        }
        if ch == 0 { for i in 0..<frames { c.a0[i] = 0; c.a1[i] = 0 } } else if ch == 1 { for i in 0..<frames { c.a1[i] = c.a0[i] }; pr = pl }
        if g.metered { g.peakL = pl; g.peakR = pr }
        g.place.begin(frames, late: c.late); g.place.before(c.a0, c.a1)      // v68: POST = the fader is in here
        c.run(frames)
        let lim = g.place.loud, gain = g.place.after(); var hit = false
        var oc = 0
        defer { if hit { g.clips &+= 1 } }
        for b in outs {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)); let fr = min(frames, Int(b.mDataByteSize) / (4 * n))
            for k in 0..<n {
                if oc < 2 {
                    let src = oc == 0 ? c.res0 : c.res1
                    for i in 0..<fr { let y = src[i] * gain[i]; d[i * n + k] = lim ? softLimit(y, &hit) : y }
                } else { for i in 0..<fr { d[i * n + k] = 0 } }
                oc += 1
            }
        }
    }
}
