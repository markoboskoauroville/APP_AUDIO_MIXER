// Rack.swift: an effect rack for every app. Marko, 12.12.2026: "build in effect rack for each app and also for master
// output, basically replacing SoundSource forever ... small representation of each effect ... in a big view we go to the
// Blue Cat Audio ... PatchWork." Every Audio Unit effect on this Mac can sit in a strip's rack (Blue Cat PatchWork first
// in the list: it is a rack of its own). The app's sound goes tap -> rack -> fader -> speakers (v68: or tap -> fader -> rack, Place.swift).
// v52: MASTER has the same rack (MasterBus.swift): its rack is a Strip too, and its sound is one bus on the Mac's output.
import AVFoundation
import AudioToolbox
import CoreAudioKit
import AppKit
import SwiftUI

final class FXUnit: ObservableObject, Identifiable {
    let id = UUID()
    let desc: AudioComponentDescription
    let name: String
    let av: AVAudioUnit
    var au: AUAudioUnit { av.auAudioUnit }        // the window and the settings
    var unit: AudioUnit { av.audioUnit }          // the render side (plain AudioUnitRender: the bridge's pull block gave -10876, 12.12.2026)
    let input = FXInput()
    let key = FXKey()                             // v56: its sidechain input, when it has one
    @Published var keyFrom = ""                   // v56: the id of the strip it listens to ("" = none); remembered with the rack
    var keyName = ""                              // and that strip's name, for when its app is not running
    var inited = false
    var asleep = false                            // v86: off, and uninitialized: formats, callbacks and settings stay in it, its render resources are gone
    var nap = 0, wakeMs = 0.0                     // v86: every change of the switch counts, so an older wish to sleep is void; how long the last start took
    var vc: NSViewController?
    weak var old: NSView?                         // v70: the interface let go last, until it is really gone (Mixer.loadView)
    var fresh = false                             // v69: `vc` came from the unit's own view factory, which makes a new one for every opening
    @Published var viewSize = CGSize(width: 480, height: 300)
    @Published var bypass = false
    @Published var rackOff = false                // v65: its strip's whole rack is bypassed (Strip.rackOff)
    var silent: Bool { bypass || rackOff }        // what is heard, and drawn by the slot and the drawer (OnOff, v87); `bypass` alone is its own switch: saved, and back when In comes in
    @Published var preset = ""                    // the snapshot last saved or recalled in this plugin (v9)
    @Published var presetNames: [String] = []
    @Published var open = false                   // v50: its interface is shown under its stripe; remembered with the rack
    var byRoute = false                            // v94: its window was asked for by a route of the API: it does not take the front
    @Published var floating = false               // v53: its interface is in a window of its own (not remembered)
    @Published var changed = false                // v50: the settings are no longer those of `preset` (Snapshots.swift, watch)
    @Published var note = ""                      // a short word in the stripe ("Snapshot 3 taken")
    @Published var undo: SnapUndo?
    var noteBad = false, noteKey = UUID(), base: NSDictionary?
    var loading = false, gone = false             // its interface is being asked for; removed from the rack
    var rate: Double = 0                          // the sample rate it was started at
    init(desc: AudioComponentDescription, name: String, av: AVAudioUnit) { self.desc = desc; self.name = name; self.av = av }
    var short: String {
        let n = name.components(separatedBy: ": ").last ?? name
        return n.replacingOccurrences(of: "BC ", with: "")
    }
}

extension Mixer {
    static var graveyard: [FXChain] = []          // chains the audio thread may still hold: never freed while the app runs
    static let fxList: [AVAudioUnitComponent] = {
        let m = AVAudioUnitComponentManager.shared()
        var d = AudioComponentDescription(); d.componentType = kAudioUnitType_Effect
        var e = AudioComponentDescription(); e.componentType = kAudioUnitType_MusicEffect
        let all = m.components(matching: d) + m.components(matching: e)
        return all.sorted { ($0.manufacturerName + $0.name).localizedCaseInsensitiveCompare($1.manufacturerName + $1.name) == .orderedAscending }
    }()
    static var patchWork: AVAudioUnitComponent? { fxList.first { $0.name.lowercased().contains("patchwork") && !$0.name.lowercased().contains("synth") } }
    static func findEffect(_ q: String) -> AVAudioUnitComponent? {
        let l = q.lowercased()
        return fxList.first { $0.name.lowercased() == l } ?? fxList.first { ($0.manufacturerName + " " + $0.name).lowercased().contains(l) }
    }

    func addEffect(_ s: Strip, _ c: AVAudioUnitComponent, state: [String: Any]? = nil, bypass: Bool = false, open: Bool = false, preset: String = "", trusted: Bool = false, key: (String, String)? = nil, save: Bool = true, window: Bool = false, then: (() -> Void)? = nil) {
        let desc = c.audioComponentDescription, name = c.name, route = Front.route
        AVAudioUnit.instantiate(with: desc, options: []) { av, _ in
            DispatchQueue.main.async {
                guard let av = av else { s.fxError = "effect would not load: " + name; then?(); return }
                let u = FXUnit(desc: desc, name: name, av: av)
                if let st = state { u.au.fullState = st }
                if let k = key { u.keyFrom = k.0; u.keyName = k.1 }
                if save { self.firstIn(s) }
                u.bypass = bypass; u.rackOff = s.rackOff; Self.setBypass(u); u.input.wet = u.input.want; u.open = open || save        // v50: a new plugin opens by itself
                s.fx.append(u); self.prepare(s)
                self.loadPresetNames(u)
                if !preset.isEmpty, u.presetNames.contains(preset) { u.preset = preset; self.watch(u, after: 0.5, trusted: trusted) }
                if save {
                    self.saveRack(s)
                    Front.during(route) {
                        if window { PluginWindows.shared.open(s, u) }           // v53: added from a slot: its window
                        else if self.drawerOpen { self.openEffect(s, u) }       // at the end of the chain, and brought into view
                    }
                }
                then?()
            }
        }
    }
    func removeEffect(_ s: Strip, _ u: FXUnit) {
        guard let i = s.fx.firstIndex(where: { $0 === u }) else { return }
        PluginWindows.shared.close(u)                            // v53: its window before everything else
        s.fx.remove(at: i)
        firstIn(s)                                               // v88: an emptied rack is not out
        s.removed.append(Removed(unit: u, index: i))             // v50: kept whole for eight seconds, for Undo
        prepare(s)                                               // the sound goes past it first
        RackHost.shared.refresh()                                // its card leaves the window
        saveRack(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            guard let k = s.removed.firstIndex(where: { $0.unit === u }) else { return }      // it came back meanwhile
            s.removed.remove(at: k); u.gone = true
            RackHost.shared.refresh()                            // its interface first, the plugin itself last
            u.vc = nil; u.nap += 1; u.asleep = false
            if u.inited { AudioUnitUninitialize(u.unit); u.inited = false }
        }
    }
    /// the plugin removed last, back in its place as it was: the same one, with its settings, its interface and its bypass
    @discardableResult func undoRemove(_ s: Strip) -> Bool {
        guard let r = s.removed.popLast() else { return false }
        if r.unit.inited { AudioUnitReset(r.unit.unit, kAudioUnitScope_Global, 0) }      // no old echo left in it
        firstIn(s)
        r.unit.rackOff = s.rackOff; Self.setBypass(r.unit)                               // v65: the rack may have been switched meanwhile
        s.fx = Put.back(r.unit, at: r.index, in: s.fx)
        prepare(s); saveRack(s); RackHost.shared.show(r.unit); RackHost.shared.refresh()
        return true
    }
    /// a plug-in's own switch: the slot, the drawer's card and POST /fx. v87 (Marko, 27.12.2026: "I can still click on any plug-in and enable
    /// only that one ... it automatically comes on"): while the rack is out, the clicked one goes on alone and the rack comes in.
    func toggleBypass(_ s: Strip, _ u: FXUnit) {
        guard s.rackOff else { u.bypass.toggle(); Self.setBypass(u); saveRack(s); return }
        for x in s.fx { x.bypass = x !== u }
        saveRack(s); setRackOff(s, false)
    }
    /// v87: the rack out again with the switches it had: the second click of a double click takes the first one back
    func rackOutAgain(_ s: Strip, on: Set<UUID>) {
        setRackOff(s, true)
        for x in s.fx { x.bypass = !on.contains(x.id) }
        saveRack(s)
    }
    /// v86 (Marko, 27.12.2026: "They are not just bypassed. They are basically sleeping."): off = faded out, then not rendered, then without
    /// its render resources; on = all of it back, and heard once its delay is filled (FXInput).
    static func setBypass(_ u: FXUnit) {
        u.nap += 1
        if !u.silent { wake(u) }
        if !u.asleep { readLatency(u) }                       // a sleeping unit may answer 0: its delay stays as it was
        OSMemoryBarrier()                                     // the audio thread sees a started unit before it sees the switch
        u.input.want = u.silent ? 0 : 1
        if u.silent { u.input.shut = u.input.shut || u.asleep; sleep(u) } else { u.input.shut = false }
    }
    /// main thread, a moment after the fade: the audio thread is kept out first, then the unit gives its resources back
    private static func sleep(_ u: FXUnit) {
        guard u.inited else { return }
        let k = u.nap
        func still() -> Bool { u.nap == k && u.silent && u.inited }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard still() else { return }
            u.input.shut = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {        // longer than any block (8192 frames at 44.1 kHz)
                guard still() else { return }
                AudioUnitUninitialize(u.unit); u.inited = false; u.asleep = true
            }
        }
    }
    private static func wake(_ u: FXUnit) {
        if u.asleep {
            let t = CACurrentMediaTime(), st = AudioUnitInitialize(u.unit)
            u.wakeMs = (CACurrentMediaTime() - t) * 1000
            u.asleep = false; u.inited = st == noErr           // refused: its render fails, the sound goes past it and the rack counts it as bad
        } else if u.inited, u.input.resting, u.input.want == 0 { AudioUnitReset(u.unit, kAudioUnitScope_Global, 0) }     // no old echo left in it
    }
    private static func readLatency(_ u: FXUnit) {
        var t: Float64 = 0, z = UInt32(MemoryLayout<Float64>.size)
        if AudioUnitGetProperty(u.unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &t, &z) == noErr, t > 0 {
            u.input.late = min(FXInput.ring - 2 * FXChain.cap, Int((t * max(u.rate, 1)).rounded()))
        } else { u.input.late = 0 }
    }
    /// v65: the ids of the strips whose whole rack is bypassed, MASTER's too; kept in the settings file
    static var racksOff: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "rackOff") ?? []) }
    /// the whole rack of a strip out of the sound, or back in: the menu and POST /rack. The plugins sleep and keep their own bypass.
    func setRackOff(_ s: Strip, _ on: Bool) {
        s.rackOff = on
        var ids = Self.racksOff; if on { ids.insert(s.id) } else { ids.remove(s.id) }
        UserDefaults.standard.set(ids.sorted(), forKey: "rackOff")
        for u in s.fx { u.rackOff = on; Self.setBypass(u) }
    }

    /// v88 (AAM-I2), Marko 26.12.2026: "When first effect comes, it automatically is activated": a rack with no effect is never left out
    func firstIn(_ s: Strip) { if s.fx.isEmpty && s.rackOff { setRackOff(s, false) } }

    /// v68: the ids of the strips whose rack stands after the fader, MASTER's too; kept in the settings file
    static var racksPost: Set<String> { Set(UserDefaults.standard.stringArray(forKey: "rackPost") ?? []) }
    /// the whole rack after the fader, or before it: the button, the menu and POST /rack {fader}
    func setRackPost(_ s: Strip, _ on: Bool) {
        s.rackPost = on; s.dsp.place.post = on
        var ids = Self.racksPost; if on { ids.insert(s.id) } else { ids.remove(s.id) }
        UserDefaults.standard.set(ids.sorted(), forKey: "rackPost")
    }

    /// (re)builds what the audio thread runs for this strip. v50: a plugin that already runs at the rack's rate is left running,
    /// and the new chain replaces the old one in one step. v52: the rack's rate is the channel's when every plugin takes it, else
    /// the first rate they all take (RackRate.candidates) and the chain converts in and out. Until v51 a plugin that refused the
    /// channel's rate (Waves at 16 kHz on Bluetooth: -10868) was left out with an exclamation mark that never went away.
    func prepare(_ s: Strip) {
        defer { ParamWatch.shared.sync() }                       // v101: map mode listens to the plug-ins that are there
        func swap(_ c: FXChain?) { if let o = s.dsp.chain { Self.graveyard.append(o) }; s.dsp.chain = c }
        func says(_ t: String) { if s.fxError != t { s.fxError = t } }
        guard !s.fx.isEmpty else { swap(nil); says(""); s.rackRate = 0; return }
        var stopped = false
        func quiet() { if !stopped { if s.dsp.chain != nil { swap(nil); usleep(40_000) }; stopped = true } }     // the audio thread leaves first
        func runAt(_ u: FXUnit, _ r: Double) -> OSStatus {
            if (u.inited || u.asleep) && u.rate == r { return noErr }           // v86: a sleeping one keeps its formats
            if u.inited { quiet(); AudioUnitUninitialize(u.unit); u.inited = false }
            return Self.start(u, r)
        }
        var rate = s.rate
        var refused: [(String, OSStatus)] = []
        if let r = RackRate.choose(s.rate, takes: { r in s.fx.allSatisfy { runAt($0, r) == noErr } }) {
            rate = r
        } else {
            for u in s.fx { let st = runAt(u, rate); if st != noErr { refused.append((u.name, st)) } }      // the others still play
        }
        var units: [AudioUnit] = [], inputs: [FXInput] = [], keys: [FXKey?] = []
        for u in s.fx where (u.inited || u.asleep) && u.rate == rate { units.append(u.unit); inputs.append(u.input); keys.append(FXStart.inputs(u.unit) >= 2 ? u.key : nil) }
        says(refused.map { Self.refusal($0.0, $0.1, rate: rate) }.joined(separator: "; "))
        s.rackRate = rate
        let c = units.isEmpty ? nil : FXChain(units, inputs, rate, stripRate: s.rate, keys: keys)
        if let o = s.dsp.chain, abs(o.rate - rate) < 0.5 { c?.sampleTime = o.sampleTime }      // the plugins' clock goes on
        swap(c)
        syncKeys()                                                                        // v56: Sidechain.swift
        if s === masterRack { DispatchQueue.main.async { MasterBus.shared.sync() } }      // the bus on or off with MASTER's rack
    }
    /// one plugin set up and started at a rate (FXStart, Chain.swift)
    static func start(_ u: FXUnit, _ r: Double) -> OSStatus {
        let st = FXStart.start(u.unit, u.input, u.key, r)
        if st == noErr { u.inited = true; u.asleep = false; u.rate = r; setBypass(u) }
        return st
    }
    /// a plugin that would not start, in plain words
    static func refusal(_ name: String, _ st: OSStatus, rate: Double) -> String {
        st == kAudioUnitErr_FormatNotSupported ? "\(name) takes no rate this rack can run at (\(Rates.label(rate)), stereo or mono)" : "\(name) would not start (\(st))"
    }

    func moveEffect(_ s: Strip, _ u: FXUnit, by d: Int) {
        guard let i = s.fx.firstIndex(where: { $0.id == u.id }), let n = Order.moved(s.fx, from: i, by: d) else { return }
        s.fx = n; prepare(s); saveRack(s)
        RackHost.shared.show(u); RackHost.shared.refresh()
    }
    func saveAllRacks() { for s in rackStrips where !s.fx.isEmpty { saveRack(s) } }

    // the rack of an app is remembered: which effects, in which order, with their settings
    func saveRack(_ s: Strip) {
        guard !s.restoring else { return }        // v50: a rack still being filled at the start was written half empty (the djay Pro rack lost on 12.12.2026 fits this)
        let rows: [[String: Any]] = s.fx.map { u in
            var r: [String: Any] = ["type": Int(u.desc.componentType), "sub": Int(u.desc.componentSubType), "manu": Int(u.desc.componentManufacturer), "bypass": u.bypass, "open": u.open]
            if !u.preset.isEmpty { r["preset"] = u.preset; r["trusted"] = u.base != nil }
            if !u.keyFrom.isEmpty { r["key"] = u.keyFrom; r["keyName"] = u.keyName }
            if let st = u.au.fullState, let d = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0) { r["state"] = d }
            return r
        }
        UserDefaults.standard.set(rows, forKey: "rack." + s.id)
    }
    func restoreRack(_ s: Strip) {
        guard let rows = UserDefaults.standard.array(forKey: "rack." + s.id) as? [[String: Any]], !rows.isEmpty else { return }
        func next(_ i: Int) {
            guard i < rows.count else { s.restoring = false; return }
            let r = rows[i]
            let t = UInt32(r["type"] as? Int ?? 0), sub = UInt32(r["sub"] as? Int ?? 0), manu = UInt32(r["manu"] as? Int ?? 0)
            guard let c = Self.fxList.first(where: { let d = $0.audioComponentDescription; return d.componentType == t && d.componentSubType == sub && d.componentManufacturer == manu }) else { next(i + 1); return }
            var state: [String: Any]?
            if let d = r["state"] as? Data { state = (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any] }
            addEffect(s, c, state: state, bypass: r["bypass"] as? Bool ?? false, open: r["open"] as? Bool ?? (i == 0),
                      preset: r["preset"] as? String ?? "", trusted: r["trusted"] as? Bool ?? false, key: (r["key"] as? String).map { ($0, r["keyName"] as? String ?? $0) }, save: false) { next(i + 1) }
        }
        s.restoring = true; next(0)
    }
}

/// v60: where things stand in a strip as it is drawn, for GET /ui `racks` (main thread only)
enum RackSizes {
    static var at: [String: [String: CGRect]] = [:]              // strip id -> part -> its frame in the strip
    private static func foot(_ l: RackFoot.Look, _ on: Bool) -> [String: Any] { ["on": on, "fill": l.lamp, "ink": l.ink, "ground": l.ground, "solid": l.solid, "works": l.works] }
    /// v107: where a header control's label, value and MIDI number are drawn, all in the control's own space
    static func header(_ id: String) -> [String: [Double]] {
        (at[id] ?? [:]).mapValues { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] }
    }
    /// the slots from the fader up, with the heights of the strip, its fader and its meter
    static func json(_ s: Strip) -> [String: Any] {
        let a = at[s.id] ?? [:]
        func h(_ k: String) -> Double { Double(a[k]?.height ?? 0) }
        let slots = a.filter { $0.key.hasPrefix("slot.") }.sorted { $0.value.minY > $1.value.minY }.map { k, r -> [String: Any] in
            let n = s.fx.firstIndex { "slot." + $0.id.uuidString == k }, u = n.map { s.fx[$0] }      // SB1: where its name and its MIDI number are drawn
            func box(_ k: String) -> [Double] { a[k].map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] } ?? [] }
            return ["empty": k == "slot.empty", "name": u?.short ?? "", "y": Double(r.minY), "w": Double(r.width), "h": Double(r.height),
                    "name_box": u.map { box("name." + $0.id.uuidString) } ?? [], "name_ideal": Double(u.map { FXSlot.nameWidth($0.short) } ?? 0),
                    "number_box": n.map { box("number" + MidiMap.fx + String($0)) } ?? []]
        }
        func part(_ k: String, _ more: [String: Any]) -> [String: Any] {            // v67: the row under the slots; empty = not drawn
            guard let r = a[k] else { return [:] }
            return ["x": Double(r.minX), "y": Double(r.minY), "w": Double(r.width), "h": Double(r.height)].merging(more) { x, _ in x }
        }
        return ["app": s.name, "strip": h("strip"), "fader": h("fader"), "meter": h("meter"), "slots": slots,
                "in": part("in", foot(RackFoot.inLook(s), !s.rackOff)), "place": part("place", foot(RackFoot.placeLook(s), s.rackPost)), "arrow": part("arrow", ["points": "up"])]
    }
}
extension View {
    /// this view's place in its strip, noted whenever it changes
    func noted(_ strip: String, _ part: String) -> some View {
        background(GeometryReader { g in
            let r = g.frame(in: .named("strip"))
            Color.clear.onAppear { RackSizes.at[strip, default: [:]][part] = r }.onChange(of: r) { _, n in RackSizes.at[strip, default: [:]][part] = n }
                .onDisappear { RackSizes.at[strip]?[part] = nil }
        })
    }
}

/// the small view of a rack inside a strip, MASTER too. v60 (Marko, 25.12.2026: "signal path is from the bottom up", "There will be
/// always one plugin empty slot available"): the slots stand from the fader up in the order of the signal, s.fx[0] nearest the fader,
/// and the empty one is the end of the chain, at the top.
struct RackView: View {
    @ObservedObject var s: Strip
    let tint: Color
    var body: some View {
        VStack(spacing: 2) {
            EmptySlot(s: s).noted(s.id, "slot.empty")
            ForEach(s.fx.reversed()) { u in FXSlot(s: s, u: u, tint: tint).noted(s.id, "slot." + u.id.uuidString)
                .mappable(s.id + MidiMap.fx + String(s.fx.firstIndex { $0 === u } ?? 0)) }          // v97
            if let r = s.removed.last {
                Button { Mixer.shared.undoRemove(s) } label: {
                    HStack(spacing: 3) { Image(systemName: "arrow.uturn.backward"); Text("UNDO") }.font(.system(size: 9, weight: .bold)).foregroundStyle(K.accent)
                        .frame(width: 70, height: 16).overlay(RoundedRectangle(cornerRadius: 3).stroke(K.accent.opacity(0.7), lineWidth: 1)).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().help("Put \(r.unit.short) back, with its settings")
            }
            RackFoot(s: s)
        }
    }
}
/// v67 (Marko, 25.12.2026: "the whole chain disable enable disable button like in DaVinci Resolve in/out button for the whole chain at
/// once"): the row under the slots, nearest the fader. v72 (26.12.2026, "In should look like this and should be centered, and pre should
/// be in a dark orange", "arrow should be on the left side"): the arrow (the signal runs from the bottom up) at the left; In in the middle
/// of the strip, a filled amber box with cream writing, as in his picture, while the chain is in, a white outline while it is out, the empty
/// orange outline while the rack holds no effect (v88);
/// PRE / POST right of it in dark orange, filled when the rack has something to switch, an outline when empty.
struct RackFoot: View {
    @ObservedObject var s: Strip
    struct Look { let lamp: [Double], works, solid: Bool, ground, ink: [Double] }      // the lamp's colour; filled or outline; what the word stands on and is written in
    private static func rgb(_ r: Int, _ g: Int, _ b: Int) -> [Double] { [Double(r) / 255, Double(g) / 255, Double(b) / 255] }
    private static let amber = rgb(0xA9, 0x84, 0x03), orange = rgb(0xD2, 0x69, 0x1E), cream = rgb(0xF3, 0xEE, 0xDB), white: [Double] = [1, 1, 1], dark: [Double] = [0.1, 0.1, 0.1]
    /// v88: an empty rack has nothing to switch (the menu entry is grey too): the empty face, as Low / Mid / High not chosen
    static func inLook(_ s: Strip) -> Look {
        if s.fx.isEmpty { return orangeLook(solid: false, works: false) }
        let on = !s.rackOff
        return Look(lamp: on ? amber : white, works: true, solid: on, ground: on ? amber : dark, ink: on ? cream : white)
    }
    static func placeLook(_ s: Strip) -> Look {
        return orangeLook(solid: false)          // v80 (AAM-P2): always an outline, always takes a click; only the word changes
    }
    /// v79 (AAM-L2), Marko 26.12.2026: "when the things are not selected, they are empty. When they are selected ... they get filled."
    /// PRE and Low / Mid / High take this one look and the one face below
    static func orangeLook(solid: Bool, works: Bool = true) -> Look {
        Look(lamp: orange, works: works, solid: solid, ground: solid ? orange : dark, ink: solid ? SlotInk.on(orange) : orange)
    }
    private func button(_ t: String, _ l: Look, _ w: CGFloat, _ part: String, _ id: String, _ help: String, _ value: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).footFace(l, w)
        }.buttonStyle(FootPress()).pressHover().allowsHitTesting(l.works).noted(s.id, part)
            .help(l.works ? help : "No plug-in in this rack").accessibilityLabel(t).accessibilityValue(value).accessibilityIdentifier(id + s.id)
    }
    /// no dimming of its own: a button that has nothing to switch stays readable
    private struct FootPress: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label } }
    var body: some View {
        let i = RackFoot.inLook(s), p = RackFoot.placeLook(s)
        // the two sides are equally wide, so In is in the middle of the strip
        HStack(spacing: 3) {
            Image(systemName: "arrow.up").font(.system(size: 9, weight: .bold)).foregroundStyle(K.dim).frame(width: 12, height: Split.slot).noted(s.id, "arrow")
                .help("The signal runs from the bottom up").accessibilityLabel("The signal runs from the bottom up")
                .frame(maxWidth: .infinity, alignment: .leading)
            button("In", i, Split.slot, "in", "rack-in.", s.rackOff ? "The whole rack is out. Click: in, with the plug-ins that were on. A click on one plug-in: in with that one alone" : "The whole rack is in. Click: out, every plug-in keeps its own bypass", s.rackOff ? "out" : "in") { if i.works { Mixer.shared.setRackOff(s, !s.rackOff) } }
                .mappable(s.id + MidiMap.rack)          // v97
            button(s.rackPost ? "POST" : "PRE", p, 34, "place", "rack-place.", s.rackPost ? "The rack stands after the fader. Click: before it" : "The rack stands before the fader. Click: after it", s.rackPost ? "post" : "pre") { Mixer.shared.setRackPost(s, !s.rackPost) }
                .mappable(s.id + MidiMap.place)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: Split.slot).padding(.horizontal, 6)
    }
}
extension View {
    /// the face of a small word button (In, PRE, Low / Mid / High): ground, outline, corner and writing
    func footFace(_ l: RackFoot.Look, _ w: CGFloat) -> some View {
        font(.system(size: 9, weight: .bold)).foregroundStyle(FXSlot.colour(l.ink)).frame(width: w, height: Split.slot)
            .background(FXSlot.colour(l.ground), in: RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(FXSlot.colour(l.lamp), lineWidth: 1)).contentShape(Rectangle())
    }
}
/// v60: the free place at the end of the chain: a slot like the others with a plus in its middle; a click opens the chooser
struct EmptySlot: View {
    @ObservedObject var s: Strip
    @State private var choosing = false
    var body: some View {
        let fill = FXSlot.fill(s)
        Button { choosing = true } label: {
            Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(FXSlot.colour(SlotInk.on(fill)))
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover().help("Add a plug-in").accessibilityLabel("Add a plug-in in the empty slot").accessibilityIdentifier("strip-empty-slot")
        .popover(isPresented: $choosing, arrowEdge: .trailing) {
            PluginChooser(strip: s, add: { Mixer.shared.addEffect(s, $0, window: true) }, close: { choosing = false })
        }
        .onReceive(ChooserModel.asked) { if $0 === s { choosing = true } }       // v81: POST /chooser
        .slotFrame(FXSlot.colour(fill))
    }
}
extension View {
    /// the size, frame and corner of a slot, filled or empty
    func slotFrame(_ fill: Color, edge: Color = .clear) -> some View {
        frame(height: Split.slot).background(fill).clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(edge, lineWidth: 1).allowsHitTesting(false)).padding(.horizontal, 6)
    }
}
/// v85 (AAM-D1): how a plug-in's own switch looks, the same in the strip's slot and on the drawer's card. Marko, 27.12.2026: "when I turn on
/// and off a plugin in my drawer ... I don't see that reflected in the channel." The slot was grey for every plug-in of a rack that is out.
enum OnOff {
    static let on = [Double(0xE9) / 255, Double(0x85) / 255, Double(0x3B) / 255], off = [0.55, 0.55, 0.55]
    /// v87 (AAM-IO3): a rack that is out shows every plug-in off
    static func lamp(_ u: FXUnit) -> [Double] { u.silent ? off : on }
    static func json(_ u: FXUnit) -> [String: Any] { ["on": !u.silent, "heard": !u.silent, "lamp": lamp(u)] }
}
/// v53: one effect's place in a strip: [window: open / close][name: click = bypass][x: remove, with UNDO]. All that can be done
/// with an effect is done here, with the plugin side closed (the Effects slot of a Fairlight strip, its controls always shown).
struct FXSlot: View {
    @ObservedObject var s: Strip
    @ObservedObject var u: FXUnit
    let tint: Color
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        let p = FXSlot.paint(s, u), ink = FXSlot.colour(p.ink)
        // v106: in map mode a mapped slot's number stands at its left; the name stands after it (window and x take no click there)
        let number = mm.mode ? s.fx.firstIndex { $0 === u }.flatMap { mm.map[s.id + MidiMap.fx + String($0)] } : nil
        HStack(spacing: 0) {
            if let number {
                Color.clear.frame(width: FXSlot.numberWidth(number.text) + 2)
            } else {
                end("macwindow", ink: FXSlot.colour(p.windowInk), fill: u.floating ? K.accent : .clear,
                    help: "\(u.floating ? "Close" : "Open") \(u.short) window") { PluginWindows.shared.toggle(s, u) }
            }
            // v50 (Marko, 15.12.2026: "When I click on it, it should go grey and bypass the plugin.")
            HStack(spacing: 2) {
                if !u.keyFrom.isEmpty { Image(systemName: "arrow.down.right").font(.system(size: 7, weight: .black)).foregroundStyle(ink) }      // v56: a sidechain source is set
                Text(u.short).font(.system(size: 9, weight: .semibold)).foregroundStyle(ink).lineLimit(1).noted(s.id, "name." + u.id.uuidString)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(ChipMouse(s: s, u: u, name: u.short, off: u.silent, from: u.keyFrom.isEmpty ? "" : u.keyName))
            if number == nil { end("xmark", ink: ink, fill: .clear, help: "Remove \(u.short)") { Mixer.shared.removeEffect(s, u) } }
            else { Color.clear.frame(width: 2) }
        }
        .slotFrame(FXSlot.colour(p.fill), edge: FXSlot.colour(p.edge))
    }
    /// the width of the number Mappable draws over a slot: 11 pt bold, 4 pt each side
    static func numberWidth(_ t: String) -> CGFloat { ((t as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)]).width + 8).rounded(.up) }
    static func nameWidth(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 9, weight: .semibold)]).width }
    /// v54: the colours a slot is painted with (the view and GET /ui take them from here). The fill is solid, so what the
    /// writing stands on is known.
    struct Paint { let fill, ink, edge, windowFill, windowInk: [Double] }
    private static func parts(_ c: Color) -> [Double] {
        let n = NSColor(c).usingColorSpace(.sRGB) ?? .gray
        return [Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent)]
    }
    /// the empty slot's colour: the strip's
    static func fill(_ s: Strip) -> [Double] {
        let m = Mixer.shared
        return SlotInk.over(parts(m.tint(s === m.masterRack ? Master.id : s.id)), parts(SkinStore.shared.skin.panelBottom), 0.75)
    }
    static func paint(_ s: Strip, _ u: FXUnit) -> Paint {
        // v85: on = orange, off = grey; v87: every one of a rack that is out is off
        let fill = u.silent ? [0.27, 0.27, 0.27] : OnOff.lamp(u), ink = u.silent ? [0.72, 0.72, 0.72] : SlotInk.on(fill), edge = fill
        guard u.floating else { return Paint(fill: fill, ink: ink, edge: edge, windowFill: fill, windowInk: ink) }
        let lit = parts(K.accent)
        return Paint(fill: fill, ink: ink, edge: edge, windowFill: lit, windowInk: SlotInk.on(lit))
    }
    static func colour(_ c: [Double]) -> Color { Color(.sRGB, red: c[0], green: c[1], blue: c[2]) }
    private func end(_ symbol: String, ink: Color, fill: Color, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(ink).frame(width: 18, height: 18)
                .background(fill).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover().help(help).accessibilityLabel(help)
    }
}
struct Removed { let unit: FXUnit; let index: Int }

/// the chip's mouse: click = bypass, double click = open, right click = remove
struct ChipMouse: NSViewRepresentable {
    let s: Strip, u: FXUnit, name: String, off: Bool, from: String
    func makeNSView(context: Context) -> ChipMouseView { ChipMouseView() }
    func updateNSView(_ v: ChipMouseView, context: Context) {
        v.s = s; v.u = u
        let t = "\(name)\(off ? " (bypassed)" : "")\nClick: bypass. Double click: open. Right click: remove."
            + (from.isEmpty ? "" : "\nSidechain: \(from)")
        if v.toolTip != t { v.toolTip = t }
        v.setAccessibilityElement(true); v.setAccessibilityRole(.button); v.setAccessibilityLabel(name); v.setAccessibilityValue(off ? "bypassed" : "on")
    }
}
final class ChipMouseView: NSView {
    var s: Strip?, u: FXUnit?
    private var wasOut: Set<UUID>?                 // v87: the rack was out at the first click: the plug-ins whose own switch was on
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if e.modifierFlags.contains(.control) { popMenu() } }
    override func mouseUp(with e: NSEvent) {
        guard let s, let u, !e.modifierFlags.contains(.control), bounds.contains(convert(e.locationInWindow, from: nil)) else { return }
        let a = ChipClick.act(e.clickCount)
        if e.clickCount == 1 { wasOut = s.rackOff ? Set(s.fx.filter { !$0.bypass }.map(\.id)) : nil }
        if a.flip { if e.clickCount == 2, let on = wasOut { Mixer.shared.rackOutAgain(s, on: on) } else { Mixer.shared.toggleBypass(s, u) } }
        if a.open { PluginWindows.shared.open(s, u) }
    }
    override func rightMouseDown(with e: NSEvent) { popMenu() }
    func makeMenu() -> NSMenu? {
        guard let u else { return nil }
        let m = NSMenu()
        for (t, a) in [("Remove \(u.short)", #selector(remove)), ("Open", #selector(open))] { let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; m.addItem(i) }
        if let s, let k = KeyMenuItem.menu(s, u) { m.addItem(k) }          // v56
        return m
    }
    private func popMenu() { makeMenu()?.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 3), in: self) }
    @objc func remove() { if let s, let u { Mixer.shared.removeEffect(s, u) } }
    @objc func open() { if let s, let u { PluginWindows.shared.open(s, u) } }
    override func accessibilityPerformPress() -> Bool { if let s, let u { Mixer.shared.toggleBypass(s, u); return true }; return false }
}
