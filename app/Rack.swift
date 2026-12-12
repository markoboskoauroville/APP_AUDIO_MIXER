// Rack.swift: an effect rack for every app. Marko, 12.12.2026: "build in effect rack for each app and also for master
// output, basically replacing SoundSource forever ... small representation of each effect ... in a big view we go to the
// Blue Cat Audio ... PatchWork." Every Audio Unit effect on this Mac can sit in a strip's rack (Blue Cat PatchWork first
// in the list: it is a rack of its own). The app's sound goes tap -> rack -> fader -> speakers.
// The master rack needs one bus for all apps (today each app plays on its own): that is the next version, said in the app.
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
    init(desc: AudioComponentDescription, name: String, av: AVAudioUnit) { self.desc = desc; self.name = name; self.av = av }
    var short: String {
        let n = name.components(separatedBy: ": ").last ?? name
        return n.replacingOccurrences(of: "BC ", with: "")
    }
}

/// where an effect takes its input from: the chain points these at the buffers before each render
final class FXInput { var in0: UnsafeMutablePointer<Float>?, in1: UnsafeMutablePointer<Float>? }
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
final class FXChain {
    static let cap = 8192
    let units: [AudioUnit]
    let inputs: [FXInput]
    let a0: UnsafeMutablePointer<Float>, a1: UnsafeMutablePointer<Float>, b0: UnsafeMutablePointer<Float>, b1: UnsafeMutablePointer<Float>
    var res0: UnsafeMutablePointer<Float>, res1: UnsafeMutablePointer<Float>
    let out: UnsafeMutableAudioBufferListPointer
    var sampleTime: Float64 = 0
    var ok = 0, bad = 0, lastErr: Int32 = 0, peakOut: Float = 0      // for GET /apps: does the rack really pass sound
    init(_ units: [AudioUnit], _ inputs: [FXInput]) {
        self.units = units; self.inputs = inputs
        func buf() -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: FXChain.cap); p.initialize(repeating: 0, count: FXChain.cap); return p }
        a0 = buf(); a1 = buf(); b0 = buf(); b1 = buf()
        res0 = a0; res1 = a1
        out = AudioBufferList.allocate(maximumBuffers: 2)
    }
    /// the sound is in a0/a1; after this it is in res0/res1
    func run(_ frames: Int) {
        var s0 = a0, s1 = a1, d0 = b0, d1 = b1
        let bytes = frames * 4
        for k in 0..<units.count {
            inputs[k].in0 = s0; inputs[k].in1 = s1
            out[0].mNumberChannels = 1; out[0].mDataByteSize = UInt32(bytes); out[0].mData = UnsafeMutableRawPointer(d0)
            out[1].mNumberChannels = 1; out[1].mDataByteSize = UInt32(bytes); out[1].mData = UnsafeMutableRawPointer(d1)
            var flags = AudioUnitRenderActionFlags()
            var ts = AudioTimeStamp(); ts.mSampleTime = sampleTime; ts.mFlags = .sampleTimeValid
            let st = AudioUnitRender(units[k], &flags, &ts, 0, UInt32(frames), out.unsafeMutablePointer)
            if st == noErr {
                if let p = out[0].mData, p != UnsafeMutableRawPointer(d0) { memcpy(d0, p, bytes) }
                if let p = out[1].mData, p != UnsafeMutableRawPointer(d1) { memcpy(d1, p, bytes) }
                let t0 = s0, t1 = s1; s0 = d0; s1 = d1; d0 = t0; d1 = t1
                ok &+= 1
            } else { bad &+= 1; lastErr = st }
        }
        sampleTime += Float64(frames)
        res0 = s0; res1 = s1
        var pk: Float = 0
        for i in stride(from: 0, to: frames, by: 8) { let x = s0[i]; let ax = x < 0 ? -x : x; if ax > pk { pk = ax } }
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

    func addEffect(_ s: Strip, _ c: AVAudioUnitComponent, state: [String: Any]? = nil, bypass: Bool = false, save: Bool = true, then: (() -> Void)? = nil) {
        let desc = c.audioComponentDescription, name = c.name
        AVAudioUnit.instantiate(with: desc, options: []) { av, _ in
            DispatchQueue.main.async {
                guard let av = av else { s.error = "effect would not load: " + name; then?(); return }
                let u = FXUnit(desc: desc, name: name, av: av)
                if let st = state { u.au.fullState = st }
                u.bypass = bypass; Self.setBypass(u)
                s.fx.append(u); self.prepare(s)
                if save { self.saveRack(s) }
                then?()
            }
        }
    }
    func removeEffect(_ s: Strip, _ u: FXUnit) {
        if panelUnit === u { panelUnit = nil }
        u.vc = nil
        s.fx.removeAll { $0.id == u.id }
        prepare(s)
        if u.inited { AudioUnitUninitialize(u.unit); u.inited = false }
        saveRack(s)
    }
    func toggleBypass(_ s: Strip, _ u: FXUnit) { u.bypass.toggle(); Self.setBypass(u); saveRack(s) }
    static func setBypass(_ u: FXUnit) {
        var b: UInt32 = u.bypass ? 1 : 0
        AudioUnitSetProperty(u.unit, kAudioUnitProperty_BypassEffect, kAudioUnitScope_Global, 0, &b, 4)
    }

    /// (re)builds what the audio thread runs for this strip, at the strip's sample rate
    func prepare(_ s: Strip) {
        if let o = s.dsp.chain { Self.graveyard.append(o) }
        s.dsp.chain = nil
        usleep(40_000)                                           // the audio thread leaves the old chain
        guard !s.fx.isEmpty, let fmt = AVAudioFormat(standardFormatWithSampleRate: s.rate, channels: 2) else { return }
        var units: [AudioUnit] = [], inputs: [FXInput] = []
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        for u in s.fx {
            if u.inited { AudioUnitUninitialize(u.unit); u.inited = false }
            var asbd = fmt.streamDescription.pointee
            var st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &asbd, size)
            if st == noErr { st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &asbd, size) }
            var maxF = UInt32(FXChain.cap)
            AudioUnitSetProperty(u.unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, 4)
            var cb = AURenderCallbackStruct(inputProc: fxInputProc, inputProcRefCon: Unmanaged.passUnretained(u.input).toOpaque())
            if st == noErr { st = AudioUnitSetProperty(u.unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) }
            if st == noErr { st = AudioUnitInitialize(u.unit) }
            if st == noErr { u.inited = true; Self.setBypass(u); units.append(u.unit); inputs.append(u.input) } else { s.error = u.name + " would not start (\(st))" }
        }
        if !units.isEmpty { s.dsp.chain = FXChain(units, inputs) }
    }

    /// the plugin's own window opens in the right drawer of the mixer, one at a time (Marko, 12.12.2026: "any plugin I'm
    /// opening, user interface is opening there, not around the screen ... a right drawer")
    func openEffect(_ s: Strip, _ u: FXUnit) {
        if let p = panelStrip { saveRack(p) }
        panelStrip = s; drawerOpen = true
        if u.vc != nil { panelUnit = u; return }
        u.au.requestViewController { vc in
            DispatchQueue.main.async {
                let c: NSViewController = vc ?? NSHostingController(rootView: Text("\(u.name) has no window of its own.").padding(30))
                _ = c.view
                var sz = c.view.frame.size
                if sz.width < 50 || sz.height < 50 { sz = c.preferredContentSize }
                if sz.width < 50 || sz.height < 50 { sz = CGSize(width: 480, height: 300) }
                u.viewSize = sz; u.vc = c; self.panelUnit = u
            }
        }
    }
    func showRack(_ s: Strip) { panelStrip = s; panelUnit = s.fx.first { $0.vc != nil }; drawerOpen = true }
    func moveEffect(_ s: Strip, _ u: FXUnit, by d: Int) {
        guard let i = s.fx.firstIndex(where: { $0.id == u.id }) else { return }
        let j = i + d
        guard j >= 0, j < s.fx.count else { return }
        s.fx.swapAt(i, j); prepare(s); saveRack(s)
    }
    func saveAllRacks() { for s in strips where !s.fx.isEmpty { saveRack(s) } }

    // the rack of an app is remembered: which effects, in which order, with their settings
    func saveRack(_ s: Strip) {
        let rows: [[String: Any]] = s.fx.map { u in
            var r: [String: Any] = ["type": Int(u.desc.componentType), "sub": Int(u.desc.componentSubType), "manu": Int(u.desc.componentManufacturer), "bypass": u.bypass]
            if let st = u.au.fullState, let d = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0) { r["state"] = d }
            return r
        }
        UserDefaults.standard.set(rows, forKey: "rack." + s.id)
    }
    func restoreRack(_ s: Strip) {
        guard let rows = UserDefaults.standard.array(forKey: "rack." + s.id) as? [[String: Any]], !rows.isEmpty else { return }
        func next(_ i: Int) {
            guard i < rows.count else { return }
            let r = rows[i]
            let t = UInt32(r["type"] as? Int ?? 0), sub = UInt32(r["sub"] as? Int ?? 0), manu = UInt32(r["manu"] as? Int ?? 0)
            guard let c = Self.fxList.first(where: { let d = $0.audioComponentDescription; return d.componentType == t && d.componentSubType == sub && d.componentManufacturer == manu }) else { next(i + 1); return }
            var state: [String: Any]?
            if let d = r["state"] as? Data { state = (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any] }
            addEffect(s, c, state: state, bypass: r["bypass"] as? Bool ?? false, save: false) { next(i + 1) }
        }
        next(0)
    }
}

/// the small view of a rack inside a strip: one chip per effect (click = its window, right click = bypass / remove) and the + menu
struct RackView: View {
    @ObservedObject var s: Strip
    let tint: Color
    var body: some View {
        VStack(spacing: 2) {
            ForEach(s.fx) { u in FXChip(s: s, u: u, tint: tint) }
            Menu {
                if let p = Mixer.patchWork { Button("Blue Cat PatchWork (rack)") { Mixer.shared.addEffect(s, p) }; Divider() }
                ForEach(Mixer.fxMakers, id: \.self) { mk in
                    Menu(mk) { ForEach(Mixer.fxList.filter { $0.manufacturerName == mk }, id: \.self) { c in Button(c.name) { Mixer.shared.addEffect(s, c) } } }
                }
            } label: { Text("+ FX").font(.system(size: 9, weight: .bold)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 70, height: 16)
            .background(K.well, in: RoundedRectangle(cornerRadius: 3))
        }
    }
}
struct FXChip: View {
    @ObservedObject var s: Strip
    @ObservedObject var u: FXUnit
    let tint: Color
    var body: some View {
        Text(u.short).font(.system(size: 9, weight: .semibold)).lineLimit(1).frame(width: 70, height: 16)
            .background(u.bypass ? K.well : tint.opacity(0.75), in: RoundedRectangle(cornerRadius: 3))
            .foregroundStyle(u.bypass ? K.dim : .white)
            .onTapGesture { Mixer.shared.openEffect(s, u) }
            .contextMenu {
                Button("Open") { Mixer.shared.openEffect(s, u) }
                Button(u.bypass ? "Switch on" : "Bypass") { Mixer.shared.toggleBypass(s, u) }
                Button("Remove") { Mixer.shared.removeEffect(s, u) }
            }
            .help(u.name)
    }
}
