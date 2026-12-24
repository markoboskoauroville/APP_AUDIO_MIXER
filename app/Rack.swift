// Rack.swift: an effect rack for every app. Marko, 12.12.2026: "build in effect rack for each app and also for master
// output, basically replacing SoundSource forever ... small representation of each effect ... in a big view we go to the
// Blue Cat Audio ... PatchWork." Every Audio Unit effect on this Mac can sit in a strip's rack (Blue Cat PatchWork first
// in the list: it is a rack of its own). The app's sound goes tap -> rack -> fader -> speakers.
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
    var inited = false
    var vc: NSViewController?
    @Published var viewSize = CGSize(width: 480, height: 300)
    @Published var bypass = false
    @Published var preset = ""                    // the snapshot last saved or recalled in this plugin (v9)
    @Published var presetNames: [String] = []
    @Published var open = false                   // v50: its interface is shown under its stripe; remembered with the rack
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

/// where an effect takes its input from: the chain points these at the buffers before each render.
/// v50: and how much of it is heard. The bypass is AAM's own, the same for every plugin: the plugin keeps running, and within 20 ms
/// its sound is faded into the sound that went in, delayed by the plugin's own latency, so nothing clicks or jumps in time.
final class FXInput {
    static let ring = 65536
    var in0: UnsafeMutablePointer<Float>?, in1: UnsafeMutablePointer<Float>?
    var want: Float = 1, wet: Float = 1            // 1 = the plugin, 0 = bypassed; wet follows want
    var late = 0                                   // the plugin's latency in samples
    private let r0: UnsafeMutablePointer<Float>, r1: UnsafeMutablePointer<Float>
    private var at = 0
    init() {
        r0 = .allocate(capacity: FXInput.ring); r0.initialize(repeating: 0, count: FXInput.ring)
        r1 = .allocate(capacity: FXInput.ring); r1.initialize(repeating: 0, count: FXInput.ring)
    }
    deinit { r0.deallocate(); r1.deallocate() }
    /// audio thread: what goes into the plugin is kept, before the plugin runs
    @inline(__always) func keep(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) {
        let m = FXInput.ring - 1
        for i in 0..<n { r0[(at + i) & m] = a[i]; r1[(at + i) & m] = b[i] }
        at = (at + n) & m
    }
    /// audio thread: the plugin's output, faded with what was kept
    @inline(__always) func mix(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ n: Int, _ rate: Double) {
        let w0 = wet, w1 = Fade.next(w0, to: want, frames: n, rate: rate)
        wet = w1
        if w0 == 1 && w1 == 1 { return }
        let m = FXInput.ring - 1, from = at - n - late + 2 * FXInput.ring
        for i in 0..<n {
            let w = w0 + (w1 - w0) * Float(i) / Float(n), j = (from + i) & m
            a[i] = a[i] * w + r0[j] * (1 - w); b[i] = b[i] * w + r1[j] * (1 - w)
        }
    }
}
let fxInputProc: AURenderCallback = { refCon, _, _, _, frames, ioData in
    guard let io = ioData else { return noErr }
    let inp = Unmanaged<FXInput>.fromOpaque(refCon).takeUnretainedValue()
    let l = UnsafeMutableAudioBufferListPointer(io)
    let bytes = Int(frames) * 4
    for c in 0..<min(2, l.count) {
        guard let s = c == 0 ? inp.in0 : inp.in1 else { continue }
        if let p = l[c].mData { memcpy(p, s, bytes) } else { l[c].mData = UnsafeMutableRawPointer(s) }
        l[c].mDataByteSize = UInt32(bytes)
    }
    return noErr
}

/// what the audio thread runs: the render blocks in order and two pairs of buffers it plays ping-pong with. No allocation.
/// v52: `rate` is the rate the plugins run at. When it is not the channel's own (`stripRate`: Bluetooth at 16 kHz, a plugin that
/// takes 44.1 kHz and up), the sound is converted to it before the first plugin and back after the last (RackResampler, twice).
final class FXChain {
    static let cap = 8192
    let units: [AudioUnit]
    let inputs: [FXInput]
    let a0: UnsafeMutablePointer<Float>, a1: UnsafeMutablePointer<Float>, b0: UnsafeMutablePointer<Float>, b1: UnsafeMutablePointer<Float>
    var res0: UnsafeMutablePointer<Float>, res1: UnsafeMutablePointer<Float>
    let out: UnsafeMutableAudioBufferListPointer
    var sampleTime: Float64 = 0
    var ok = 0, bad = 0, lastErr: Int32 = 0, peakOut: Float = 0      // for GET /apps: does the rack really pass sound
    let rate: Double                                                   // the plugins' rate
    let stripRate: Double                                              // the channel's rate (the same as `rate` when nothing converts)
    let up: RackResampler?, down: RackResampler?
    private let c0: UnsafeMutablePointer<Float>, c1: UnsafeMutablePointer<Float>, o0: UnsafeMutablePointer<Float>, o1: UnsafeMutablePointer<Float>
    private let il: UnsafeMutablePointer<Float>
    private var done = 0
    var converts: Bool { up != nil }
    var shortBlocks: Int { (up?.short ?? 0) + (down?.short ?? 0) }
    init(_ units: [AudioUnit], _ inputs: [FXInput], _ rate: Double, stripRate: Double? = nil) {
        self.units = units; self.inputs = inputs; self.rate = rate
        let sr = stripRate ?? rate
        self.stripRate = sr
        func buf() -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: FXChain.cap); p.initialize(repeating: 0, count: FXChain.cap); return p }
        a0 = buf(); a1 = buf(); b0 = buf(); b1 = buf(); c0 = buf(); c1 = buf(); o0 = buf(); o1 = buf()
        il = .allocate(capacity: FXChain.cap * 2); il.initialize(repeating: 0, count: FXChain.cap * 2)
        res0 = a0; res1 = a1
        out = AudioBufferList.allocate(maximumBuffers: 2)
        if abs(sr - rate) >= 0.5, let u = RackResampler(inRate: sr, outRate: rate), let d = RackResampler(inRate: rate, outRate: sr) { up = u; down = d } else { up = nil; down = nil }
    }
    /// the sound is in a0/a1 (channel rate); after this it is in res0/res1 (channel rate)
    func run(_ frames: Int) {
        guard let up = up, let down = down else { runUnits(frames, a0, a1); peak(frames); return }
        let m = RackRate.frames(done: done, n: frames, from: stripRate, to: rate)
        done &+= frames
        guard frames <= FXChain.cap, m > 0, m <= FXChain.cap else { res0 = a0; res1 = a1; peak(frames); return }     // a block too long: dry
        for i in 0..<frames { il[i * 2] = a0[i]; il[i * 2 + 1] = a1[i] }
        up.push(il, frames: frames); up.pull(il, frames: m)
        for i in 0..<m { c0[i] = il[i * 2]; c1[i] = il[i * 2 + 1] }
        runUnits(m, c0, c1)
        for i in 0..<m { il[i * 2] = res0[i]; il[i * 2 + 1] = res1[i] }
        down.push(il, frames: m); down.pull(il, frames: frames)
        for i in 0..<frames { o0[i] = il[i * 2]; o1[i] = il[i * 2 + 1] }
        res0 = o0; res1 = o1
        peak(frames)
    }
    /// the plugins in order on `frames` frames that start in x0/x1; the result in res0/res1
    private func runUnits(_ frames: Int, _ x0: UnsafeMutablePointer<Float>, _ x1: UnsafeMutablePointer<Float>) {
        var s0 = x0, s1 = x1, d0 = b0, d1 = b1
        let bytes = frames * 4
        for k in 0..<units.count {
            inputs[k].in0 = s0; inputs[k].in1 = s1; inputs[k].keep(s0, s1, frames)
            out[0].mNumberChannels = 1; out[0].mDataByteSize = UInt32(bytes); out[0].mData = UnsafeMutableRawPointer(d0)
            out[1].mNumberChannels = 1; out[1].mDataByteSize = UInt32(bytes); out[1].mData = UnsafeMutableRawPointer(d1)
            var flags = AudioUnitRenderActionFlags()
            var ts = AudioTimeStamp(); ts.mSampleTime = sampleTime; ts.mFlags = .sampleTimeValid
            let st = AudioUnitRender(units[k], &flags, &ts, 0, UInt32(frames), out.unsafeMutablePointer)
            if st == noErr {
                if let p = out[0].mData, p != UnsafeMutableRawPointer(d0) { memcpy(d0, p, bytes) }
                if let p = out[1].mData, p != UnsafeMutableRawPointer(d1) { memcpy(d1, p, bytes) }
                inputs[k].mix(d0, d1, frames, rate)
                let t0 = s0, t1 = s1; s0 = d0; s1 = d1; d0 = t0; d1 = t1
                ok &+= 1
            } else { bad &+= 1; lastErr = st }
        }
        sampleTime += Float64(frames)
        res0 = s0; res1 = s1
    }
    private func peak(_ frames: Int) {
        var pk: Float = 0
        for i in stride(from: 0, to: frames, by: 8) { let x = res0[i]; let ax = x < 0 ? -x : x; if ax > pk { pk = ax } }
        peakOut = pk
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
    static var fxMakers: [String] { Array(Set(fxList.map { $0.manufacturerName })).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    static var patchWork: AVAudioUnitComponent? { fxList.first { $0.name.lowercased().contains("patchwork") && !$0.name.lowercased().contains("synth") } }
    static func findEffect(_ q: String) -> AVAudioUnitComponent? {
        let l = q.lowercased()
        return fxList.first { $0.name.lowercased() == l } ?? fxList.first { ($0.manufacturerName + " " + $0.name).lowercased().contains(l) }
    }

    func addEffect(_ s: Strip, _ c: AVAudioUnitComponent, state: [String: Any]? = nil, bypass: Bool = false, open: Bool = false, preset: String = "", trusted: Bool = false, save: Bool = true, window: Bool = false, then: (() -> Void)? = nil) {
        let desc = c.audioComponentDescription, name = c.name
        AVAudioUnit.instantiate(with: desc, options: []) { av, _ in
            DispatchQueue.main.async {
                guard let av = av else { s.fxError = "effect would not load: " + name; then?(); return }
                let u = FXUnit(desc: desc, name: name, av: av)
                if let st = state { u.au.fullState = st }
                u.bypass = bypass; Self.setBypass(u); u.input.wet = u.input.want; u.open = open || save        // v50: a new plugin opens by itself
                s.fx.append(u); self.prepare(s)
                self.loadPresetNames(u)
                if !preset.isEmpty, u.presetNames.contains(preset) { u.preset = preset; self.watch(u, after: 0.5, trusted: trusted) }
                if save {
                    self.saveRack(s)
                    if window { PluginWindows.shared.open(s, u) }           // v53: added from a slot: its window
                    else if self.drawerOpen { self.openEffect(s, u) }       // at the end of the chain, and brought into view
                }
                then?()
            }
        }
    }
    func removeEffect(_ s: Strip, _ u: FXUnit) {
        guard let i = s.fx.firstIndex(where: { $0 === u }) else { return }
        PluginWindows.shared.close(u)                            // v53: its window before everything else
        s.fx.remove(at: i)
        s.removed.append(Removed(unit: u, index: i))             // v50: kept whole for eight seconds, for Undo
        prepare(s)                                               // the sound goes past it first
        RackHost.shared.refresh()                                // its card leaves the window
        saveRack(s)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            guard let k = s.removed.firstIndex(where: { $0.unit === u }) else { return }      // it came back meanwhile
            s.removed.remove(at: k); u.gone = true
            RackHost.shared.refresh()                            // its interface first, the plugin itself last
            u.vc = nil
            if u.inited { AudioUnitUninitialize(u.unit); u.inited = false }
        }
    }
    /// the plugin removed last, back in its place as it was: the same one, with its settings, its interface and its bypass
    @discardableResult func undoRemove(_ s: Strip) -> Bool {
        guard let r = s.removed.popLast() else { return false }
        if r.unit.inited { AudioUnitReset(r.unit.unit, kAudioUnitScope_Global, 0) }      // no old echo left in it
        s.fx = Put.back(r.unit, at: r.index, in: s.fx)
        prepare(s); saveRack(s); RackHost.shared.show(r.unit); RackHost.shared.refresh()
        return true
    }
    func toggleBypass(_ s: Strip, _ u: FXUnit) { u.bypass.toggle(); Self.setBypass(u); saveRack(s) }
    static func setBypass(_ u: FXUnit) {
        var t: Float64 = 0, z = UInt32(MemoryLayout<Float64>.size)
        if AudioUnitGetProperty(u.unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &t, &z) == noErr, t > 0 {
            u.input.late = min(FXInput.ring - 2 * FXChain.cap, Int((t * max(u.rate, 1)).rounded()))
        } else { u.input.late = 0 }
        u.input.want = u.bypass ? 0 : 1
    }

    /// (re)builds what the audio thread runs for this strip. v50: a plugin that already runs at the rack's rate is left running,
    /// and the new chain replaces the old one in one step. v52: the rack's rate is the channel's when every plugin takes it, else
    /// the first rate they all take (RackRate.candidates) and the chain converts in and out. Until v51 a plugin that refused the
    /// channel's rate (Waves at 16 kHz on Bluetooth: -10868) was left out with an exclamation mark that never went away.
    func prepare(_ s: Strip) {
        func swap(_ c: FXChain?) { if let o = s.dsp.chain { Self.graveyard.append(o) }; s.dsp.chain = c }
        func says(_ t: String) { if s.fxError != t { s.fxError = t } }
        guard !s.fx.isEmpty else { swap(nil); says(""); s.rackRate = 0; return }
        var stopped = false
        func quiet() { if !stopped { if s.dsp.chain != nil { swap(nil); usleep(40_000) }; stopped = true } }     // the audio thread leaves first
        func runAt(_ u: FXUnit, _ r: Double) -> OSStatus {
            if u.inited && u.rate == r { return noErr }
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
        var units: [AudioUnit] = [], inputs: [FXInput] = []
        for u in s.fx where u.inited && u.rate == rate { units.append(u.unit); inputs.append(u.input) }
        says(refused.map { Self.refusal($0.0, $0.1, rate: rate) }.joined(separator: "; "))
        s.rackRate = rate
        let c = units.isEmpty ? nil : FXChain(units, inputs, rate, stripRate: s.rate)
        if let o = s.dsp.chain, abs(o.rate - rate) < 0.5 { c?.sampleTime = o.sampleTime }      // the plugins' clock goes on
        swap(c)
        if s === masterRack { DispatchQueue.main.async { MasterBus.shared.sync() } }      // the bus on or off with MASTER's rack
    }
    /// one plugin set up and started at a rate: its format on both sides, its input from FXInput
    static func start(_ u: FXUnit, _ r: Double) -> OSStatus {
        guard let fmt = AVAudioFormat(standardFormatWithSampleRate: r, channels: 2) else { return -1 }
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var asbd = fmt.streamDescription.pointee
        var st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd, size)
        if st == noErr { st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &asbd, size) }
        var maxF = UInt32(FXChain.cap)
        AudioUnitSetProperty(u.unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, 4)
        var cb = AURenderCallbackStruct(inputProc: fxInputProc, inputProcRefCon: Unmanaged.passUnretained(u.input).toOpaque())
        if st == noErr { st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) }
        if st == noErr { st = AudioUnitInitialize(u.unit) }
        if st == noErr { u.inited = true; u.rate = r; setBypass(u) }
        return st
    }
    /// a plugin that would not start, in plain words
    static func refusal(_ name: String, _ st: OSStatus, rate: Double) -> String {
        st == kAudioUnitErr_FormatNotSupported ? "\(name) takes no rate this rack can run at (\(Rates.label(rate)), stereo)" : "\(name) would not start (\(st))"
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
                      preset: r["preset"] as? String ?? "", trusted: r["trusted"] as? Bool ?? false, save: false) { next(i + 1) }
        }
        s.restoring = true; next(0)
    }
}

/// the small view of a rack inside a strip, MASTER too: one slot per effect (v53) and the + menu
struct RackView: View {
    @ObservedObject var s: Strip
    let tint: Color
    var body: some View {
        VStack(spacing: 2) {
            ForEach(s.fx) { u in FXSlot(s: s, u: u, tint: tint) }
            if let r = s.removed.last {
                Button { Mixer.shared.undoRemove(s) } label: {
                    HStack(spacing: 3) { Image(systemName: "arrow.uturn.backward"); Text("UNDO") }.font(.system(size: 9, weight: .bold)).foregroundStyle(K.accent)
                        .frame(width: 70, height: 16).overlay(RoundedRectangle(cornerRadius: 3).stroke(K.accent.opacity(0.7), lineWidth: 1)).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().help("Put \(r.unit.short) back, with its settings")
            }
            Menu {
                if let p = Mixer.patchWork { Button("Blue Cat PatchWork (rack)") { Mixer.shared.addEffect(s, p, window: true) }; Divider() }
                ForEach(Mixer.fxMakers, id: \.self) { mk in
                    Menu(mk) { ForEach(Mixer.fxList.filter { $0.manufacturerName == mk }, id: \.self) { c in Button(c.name) { Mixer.shared.addEffect(s, c, window: true) } } }
                }
            } label: { Text("+ FX").font(.system(size: 9, weight: .bold)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 70, height: 16)
            .background(K.well, in: RoundedRectangle(cornerRadius: 3))
        }
    }
}
/// v53: one effect's place in a strip: [window: open / close][name: click = bypass][x: remove, with UNDO]. All that can be done
/// with an effect is done here, with the plugin side closed (the Effects slot of a Fairlight strip, its controls always shown).
struct FXSlot: View {
    @ObservedObject var s: Strip
    @ObservedObject var u: FXUnit
    let tint: Color
    var body: some View {
        let p = FXSlot.paint(s, u), ink = FXSlot.colour(p.ink)
        HStack(spacing: 0) {
            end("macwindow", ink: FXSlot.colour(p.windowInk), fill: u.floating ? K.accent : .clear,
                help: "\(u.floating ? "Close" : "Open") \(u.short) window") { PluginWindows.shared.toggle(s, u) }
            // v50 (Marko, 15.12.2026: "When I click on it, it should go grey and bypass the plugin.")
            Text(u.short).font(.system(size: 9, weight: .semibold)).foregroundStyle(ink).lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(ChipMouse(s: s, u: u, name: u.short, off: u.bypass))
            end("xmark", ink: ink, fill: .clear, help: "Remove \(u.short)") { Mixer.shared.removeEffect(s, u) }
        }
        .frame(height: 18)
        .background(FXSlot.colour(p.fill))
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .padding(.horizontal, 6)
    }
    /// v54: the colours a slot is painted with (the view and GET /ui take them from here). The fill is solid, so what the
    /// writing stands on is known.
    struct Paint { let fill, ink, windowFill, windowInk: [Double] }
    static func paint(_ s: Strip, _ u: FXUnit) -> Paint {
        func parts(_ c: Color) -> [Double] {
            let n = NSColor(c).usingColorSpace(.sRGB) ?? .gray
            return [Double(n.redComponent), Double(n.greenComponent), Double(n.blueComponent)]
        }
        let m = Mixer.shared, tint = parts(m.tint(s === m.masterRack ? Master.id : s.id))
        let fill = u.bypass ? [0.27, 0.27, 0.27] : SlotInk.over(tint, parts(SkinStore.shared.skin.panelBottom), 0.75)
        let ink = u.bypass ? [0.72, 0.72, 0.72] : SlotInk.on(fill)
        guard u.floating else { return Paint(fill: fill, ink: ink, windowFill: fill, windowInk: ink) }
        let lit = parts(K.accent)
        return Paint(fill: fill, ink: ink, windowFill: lit, windowInk: SlotInk.on(lit))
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
    let s: Strip, u: FXUnit, name: String, off: Bool
    func makeNSView(context: Context) -> ChipMouseView { ChipMouseView() }
    func updateNSView(_ v: ChipMouseView, context: Context) {
        v.s = s; v.u = u
        let t = "\(name)\(off ? " (bypassed)" : "")\nClick: bypass. Double click: open. Right click: remove."
        if v.toolTip != t { v.toolTip = t }
        v.setAccessibilityElement(true); v.setAccessibilityRole(.button); v.setAccessibilityLabel(name); v.setAccessibilityValue(off ? "bypassed" : "on")
    }
}
final class ChipMouseView: NSView {
    var s: Strip?, u: FXUnit?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { if e.modifierFlags.contains(.control) { popMenu() } }
    override func mouseUp(with e: NSEvent) {
        guard let s, let u, !e.modifierFlags.contains(.control), bounds.contains(convert(e.locationInWindow, from: nil)) else { return }
        let a = ChipClick.act(e.clickCount)
        if a.flip { Mixer.shared.toggleBypass(s, u) }
        if a.open { PluginWindows.shared.open(s, u) }
    }
    override func rightMouseDown(with e: NSEvent) { popMenu() }
    func makeMenu() -> NSMenu? {
        guard let u else { return nil }
        let m = NSMenu()
        for (t, a) in [("Remove \(u.short)", #selector(remove)), ("Open", #selector(open))] { let i = NSMenuItem(title: t, action: a, keyEquivalent: ""); i.target = self; m.addItem(i) }
        return m
    }
    private func popMenu() { makeMenu()?.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 3), in: self) }
    @objc func remove() { if let s, let u { Mixer.shared.removeEffect(s, u) } }
    @objc func open() { if let s, let u { PluginWindows.shared.open(s, u) } }
    override func accessibilityPerformPress() -> Bool { if let s, let u { Mixer.shared.toggleBypass(s, u); return true }; return false }
}
