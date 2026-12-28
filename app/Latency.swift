// Latency.swift (v71): how many frames the sound is worked on at a time. Marko, 25.12.2026: "I need to have 3 settings right in UI next to
// AAM version ... low, mid, high. Low latency is something you found that can be so low that it doesn't make dropouts ... And if I want to
// use less power and I don't care about buffer, then I can have high latency, no problem." Until v70 nothing set it: 512, the Mac's default,
// which is Mid. The block is a setting of THIS app on its own devices (kAudioDevicePropertyBufferFrameSize is kept per program): no other
// app's block changes. It changes under the running tap: the strip, its plug-ins and the fader stay as they are, and no sound of
// the app gets past the mixer, as it would if the tap were taken away and built again. Measurements: docs/v71/TABLE.md.
import SwiftUI
import CoreAudio

enum LatencyMode: String, CaseIterable {
    case low, mid, high
    var frames: UInt32 { switch self { case .low: return 128; case .mid: return 512; case .high: return 2048 } }
}

/// what one audio callback sees of its own clock: blocks that never came, blocks that took longer than they last. Written by the audio
/// thread, read by the screen: plain numbers, no lock.
final class IOWatch {
    var fresh = true                       // set on the main thread at a change: the next block starts the count anew
    private(set) var gaps = 0, lost = 0, late = 0, busiest = 0.0, frames = 0
    private var next = -1.0, t0: UInt64 = 0
    private let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    static var stall: UInt32 = 0           // the bench only: microseconds the next block is held up
    @inline(__always) func begin(_ t: UnsafePointer<AudioTimeStamp>, _ out: UnsafeMutablePointer<AudioBufferList>) {
        t0 = mach_absolute_time()
        let b = UnsafeMutableAudioBufferListPointer(out)
        let n = b.count > 0 ? Int(b[0].mDataByteSize) / (4 * max(1, Int(b[0].mNumberChannels))) : 0
        let at = t.pointee.mSampleTime
        // a jump of more than 24000 frames, or back, is a device that was stopped and started, not a dropout
        if fresh || n != frames { fresh = false } else if next >= 0, at - next > 0.5, at - next < 24000 { gaps &+= 1; lost &+= Int(at - next) }
        frames = n; next = at + Double(n)
        if IOWatch.stall > 0 { usleep(IOWatch.stall); IOWatch.stall = 0 }
    }
    @inline(__always) func end(_ rate: Double) {
        guard frames > 0, rate > 0 else { return }
        let share = Double(mach_absolute_time() &- t0) * tick * rate / Double(frames)
        if share > busiest { busiest = share }
        if share > 1 { late &+= 1 }
    }
    func zero() { gaps = 0; lost = 0; late = 0; busiest = 0; fresh = true }
}

/// v91: how much later a sound is heard because it goes through the mixer. Measured with a click on BlackHole at 44.1, 48, 88.2 and 96 kHz,
/// player blocks 64 to 4096, mixer blocks 64 to 4096 (docs/v91/TABLE.md); every part but the tap's is read from CoreAudio:
///   the mixer's device: one block in and one out, and its safety offset on each side (21.3 ms each, only because a tap is in it)
///   the tap: 1072 samples and 1 ms from the moment the player hands its block over (CoreAudio reports no number for it)
///   less what the player's sound waits without the mixer too: its own block and the output's own safety offset
/// The player's block cannot be read from outside: 512, the Mac's default, is taken. MASTER's bus, plug-ins and the converter come on top (Latency.way, v92).
enum Through {
    static let player = 512
    static func frames(block: Int, rate: Double, offsets: Int, device: Int) -> Int {
        2 * block + offsets + 1072 + Int((rate / 1000).rounded()) - player - device
    }
    static func usual(_ rate: Double, device: Int) -> Int { 2 * Int((1024 * rate / 48000).rounded()) + device }
    static func safety(_ d: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertySafetyOffset, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        var v = UInt32(0), z = UInt32(4)
        return AudioObjectGetPropertyData(d, &a, 0, nil, &z, &v) == noErr ? Int(v) : 0
    }
}

final class Latency: ObservableObject {
    static let shared = Latency()
    static let key = "latency"
    @Published private(set) var mode = LatencyMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .mid
    var trial: UInt32?                     // the bench only: a block that is no setting (tests/latency/table.py)
    private var since = Date(), gone = 0   // the dropouts of strips that have left
    var want: UInt32 { trial ?? mode.frames }
    /// v89 (Marko, 26.12.2026: "how many samples are in the buffer and what is the latency. So make it slash"): what the OUTPUT device
    /// really granted this app (read back, never the number the mode asked for) and how long one such block lasts at its real rate
    /// v91 (AAM-N2; "those numbers should be tested and really be correct"): behind the slash stands the whole way through the mixer
    struct Readout: Equatable {
        var frames = 0, ms = 0.0, through = 0, throughMs = 0.0
        var text: String { frames > 0 ? String(format: "%d / %.1f ms", frames, throughMs) : "" }
    }
    @Published private(set) var readout = Readout()
    var readFrom = ""                      // the bench only: a BlackHole that stands in for the Mac's output
    var place = CGRect.zero                // where the window draws it, for GET /ui
    private var look: Timer?
    private init() {
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.read() }       // a new output device or a new rate shows by itself
        RunLoop.main.add(t, forMode: .common); look = t
        DispatchQueue.main.async { [weak self] in self?.read() }
    }
    func read() {
        let d = Mixer.device(uid: readFrom.isEmpty ? Mixer.defaultOutputUID() : readFrom)
        let frames = Int(Latency.give(d, want)), rate = DevRate.rate(d)
        var now = Readout()
        if frames > 0, rate > 0 {
            way = longest() ?? Way(app: "", strip: Double(Through.frames(block: frames, rate: rate, offsets: offsets(d, rate), device: Through.safety(d, kAudioObjectPropertyScopeOutput))) * 1000 / rate)
            now = Readout(frames: frames, ms: Double(frames) * 1000 / rate, through: Int((way.ms * rate / 1000).rounded()), throughMs: way.ms)
        }
        if now != readout { readout = now }
    }
    /// v92 (AAM-N3): the way of one strip's sound, in ms, part by part
    struct Way {
        var app = "", strip = 0.0, plugins = 0.0, converter = 0.0, bus = 0.0, master = 0.0, read = true
        var ms: Double { strip + plugins + converter + bus + master }
        var json: [String: Any] {
            func r(_ x: Double) -> Double { x.rounded(toPlaces: 2) }
            return ["app": app, "strip_ms": r(strip), "strip_plugins_ms": r(plugins), "converter_ms": r(converter), "master_bus_ms": r(bus), "master_plugins_ms": r(master), "read": read]
        }
    }
    private(set) var way = Way()
    /// the longest way of the strips that sound; while none does, of those that stand ready; nil = none is built
    private func longest() -> Way? {
        let up = Mixer.shared.strips.filter { $0.aggID != kAudioObjectUnknown && $0.procID != nil && $0.rate > 0 }, on = up.filter { $0.sounding }
        let ways = (on.isEmpty ? up : on).map(way), sure = ways.filter { $0.read }
        // v93: in silence a way whose bus was never read says nothing: the ones that were read stay
        return (on.isEmpty && !sure.isEmpty ? sure : ways).max { $0.ms < $1.ms }
    }
    private func way(_ s: Strip) -> Way {
        // on the device its tap is clocked by: the output, or with a converter the device the app plays into
        let d = Mixer.device(uid: Rates.clock(direct: s.builtDirect, inUID: s.builtInUID, outUID: s.builtOut)), own = Through.safety(d, kAudioObjectPropertyScopeOutput)
        let o = Through.safety(s.aggID, kAudioObjectPropertyScopeInput) + Through.safety(s.aggID, kAudioObjectPropertyScopeOutput)
        if o > 0 { known["\(d) \(s.rate)"] = o }
        offsetsRead = o > 0
        var w = Way(app: s.name)
        w.strip = Double(Through.frames(block: Int(DevRate.block(s.aggID)), rate: s.rate, offsets: o > 0 ? o : Through.usual(s.rate, device: own), device: own)) * 1000 / s.rate
        w.plugins = Double(s.dsp.chain?.late ?? 0) * 1000 / s.rate        // also of plug-ins that sleep and of a rack that is out: the sound is held back as long
        if let b = s.bridge { if let l = b.lateS { w.converter = steady(s.id, l * 1000) } else { w.read = false } }
        let m = MasterBus.shared
        if m.running, s.dsp.feed != nil {
            if let l = s.feed.clock.late { w.bus = steady(s.id, l * 1000) } else { w.read = false }
            w.master = Double(m.rack.dsp.chain?.late ?? 0) * 1000 / max(m.rack.rate, 1)
        }
        return w
    }
    /// what is read from running clocks moves by hundredths: the last number stays until it is 0.2 ms off
    private var held: [String: Double] = [:]
    private func steady(_ id: String, _ ms: Double) -> Double {
        if let h = held[id], abs(h - ms) < 0.2 { return h }
        held[id] = ms; return ms
    }
    /// no strip is built: both safety offsets of the mixer's own device on this output as last read, else as measured
    private func offsets(_ d: AudioObjectID, _ rate: Double) -> Int {
        let n = known["\(d) \(rate)"]; offsetsRead = n != nil
        return n ?? Through.usual(rate, device: Through.safety(d, kAudioObjectPropertyScopeOutput))
    }
    private var known: [String: Int] = [:]
    private(set) var offsetsRead = false   // true: CoreAudio said them; false: no strip has played on this device yet

    /// this app's block on a device; returns what the device then says it is
    @discardableResult static func give(_ d: AudioObjectID, _ frames: UInt32) -> UInt32 {
        guard d != kAudioObjectUnknown else { return 0 }
        var r = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSizeRange, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var range = AudioValueRange(mMinimum: 16, mMaximum: 4096), z = UInt32(MemoryLayout<AudioValueRange>.size)
        AudioObjectGetPropertyData(d, &r, 0, nil, &z, &range)
        var v = UInt32(max(range.mMinimum, min(range.mMaximum, Double(frames))))
        if UInt32(DevRate.block(d)) != v {
            r.mSelector = kAudioDevicePropertyBufferFrameSize
            AudioObjectSetPropertyData(d, &r, 0, nil, 4, &v)
        }
        return UInt32(DevRate.block(d))
    }
    func choose(_ m: LatencyMode) {
        guard m != mode || trial != nil else { return }
        trial = nil; mode = m; UserDefaults.standard.set(m.rawValue, forKey: Latency.key); apply()
    }
    /// every running device of this app gets the block; the numbers start anew, they belong to one setting
    func apply() {
        for s in Mixer.shared.strips where s.aggID != kAudioObjectUnknown {
            s.dsp.watch.fresh = true
            let was = UInt32(DevRate.block(s.aggID))
            Latency.give(s.aggID, want)
            if let b = s.bridge, was != want { b.follow(DevRate.block(s.aggID), out: want) }
        }
        MasterBus.shared.follow(block: want)
        zero(); read()
    }
    private var watches: [IOWatch] { Mixer.shared.strips.map { $0.dsp.watch } + [MasterBus.shared.rack.dsp.watch] }
    func zero() { watches.forEach { $0.zero() }; dry0 = dry; gone = 0; since = Date() }
    /// a strip leaves: its dropouts stay in the sum
    func left(_ s: Strip) { gone += s.dsp.watch.gaps + (s.bridge?.underruns ?? 0) }
    private var dry0 = 0
    private var dry: Int { Mixer.shared.strips.reduce(0) { $0 + ($1.bridge?.underruns ?? 0) } }
    var dropouts: Int { watches.reduce(0) { $0 + $1.gaps } + max(0, dry - dry0) + gone }

    var short: [String: Any] { ["mode": mode.rawValue, "frames": Int(want), "dropouts": dropouts] }
    /// the readout as the window shows it, for GET /ui
    var drawnReadout: [String: Any] {
        ["text": readout.text, "frames": readout.frames, "ms": readout.ms, "through_ms": readout.throughMs, "ink": RackFoot.orangeLook(solid: false).ink, "x": Double(place.midX), "y": Double(place.midY)]
    }
    var json: [String: Any] {
        func one(_ name: String, _ w: IOWatch, _ rate: Double) -> [String: Any] {
            ["app": name, "frames": w.frames, "block_ms": (Double(w.frames) * 1000 / max(rate, 1)).rounded(toPlaces: 2), "dropouts": w.gaps, "lost_frames": w.lost, "late": w.late, "busiest": w.busiest.rounded(toPlaces: 3)]
        }
        var rows = Mixer.shared.strips.map { one($0.name, $0.dsp.watch, $0.rate) }
        let bus = MasterBus.shared
        if bus.running { rows.append(one("MASTER", bus.rack.dsp.watch, bus.rack.rate)) }
        read()
        return ["ok": true, "mode": mode.rawValue, "frames": Int(want), "shown": readout.text, "shown_frames": readout.frames, "shown_ms": readout.ms,
                "through_frames": readout.through, "through_ms": readout.throughMs, "through_read": offsetsRead, "parts": way.json, "modes": Dictionary(uniqueKeysWithValues: LatencyMode.allCases.map { ($0.rawValue, Int($0.frames)) }),
                "dropouts": dropouts, "late": watches.reduce(0) { $0 + $1.late }, "busiest": (watches.map(\.busiest).max() ?? 0).rounded(toPlaces: 3),
                "since_s": Date().timeIntervalSince(since).rounded(toPlaces: 1), "strips": rows]
    }
    /// how the three buttons are drawn, for GET /ui
    var drawn: [String: Any] { Dictionary(uniqueKeysWithValues: LatencyMode.allCases.map { m in (m.rawValue, LatencySwitch.drawn(m == mode)) }) }
}

extension RateBridge {
    /// the setting changed while the bridge runs
    func follow(_ block: Double, out: UInt32) {
        Latency.give(outDev, out); inBlock = block; target = Self.wait(inRate, outRate, block, DevRate.block(outDev)); refit = true
    }
}

/// next to the version: the one in force is filled like PRE, the others are an outline only (v79)
struct LatencySwitch: View {
    @ObservedObject var l = Latency.shared
    static func drawn(_ on: Bool) -> [String: Any] {
        let l = RackFoot.orangeLook(solid: on)
        return ["on": on, "solid": l.solid, "lamp": l.lamp, "ground": l.ground, "ink": l.ink]
    }
    private static let help: [LatencyMode: String] = [.low: "Low latency: the sound comes sooner. Not for heavy plug-ins such as Clarity Vx Pro: they need High", .mid: "Middle latency", .high: "High latency: the sound comes later, heavy plug-ins run without dropouts, the Mac works less"]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(LatencyMode.allCases, id: \.self) { m in
                Button { l.choose(m) } label: {
                    Text(m.rawValue.capitalized).footFace(RackFoot.orangeLook(solid: m == l.mode), 30)
                }.buttonStyle(.plain).focusEffectDisabled().pressHover().help(Self.help[m] ?? "")
                    .accessibilityLabel("Latency " + m.rawValue).accessibilityValue(m == l.mode ? "on" : "off").accessibilityIdentifier("latency." + m.rawValue)
            }
            // v89: one readout behind High, the letters and the orange of the buttons, no box
            Text(l.readout.text).font(.system(size: 9, weight: .bold)).foregroundStyle(FXSlot.colour(RackFoot.orangeLook(solid: false).ink))
                .monospacedDigit().padding(.leading, 3)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { l.place = $0 }
                .help("Samples in the output's buffer / how much later the sound is heard through the mixer (the longest way sounding now, with its plug-ins, MASTER's rack and the converter)").accessibilityLabel("Buffer and latency").accessibilityValue(l.readout.text).accessibilityIdentifier("latency.readout")
        }
    }
}
