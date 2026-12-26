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

final class Latency: ObservableObject {
    static let shared = Latency()
    static let key = "latency"
    @Published private(set) var mode = LatencyMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .mid
    var trial: UInt32?                     // the bench only: a block that is no setting (tests/latency/table.py)
    private var since = Date(), gone = 0   // the dropouts of strips that have left
    var want: UInt32 { trial ?? mode.frames }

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
        zero()
    }
    private var watches: [IOWatch] { Mixer.shared.strips.map { $0.dsp.watch } + [MasterBus.shared.rack.dsp.watch] }
    func zero() { watches.forEach { $0.zero() }; dry0 = dry; gone = 0; since = Date() }
    /// a strip leaves: its dropouts stay in the sum
    func left(_ s: Strip) { gone += s.dsp.watch.gaps + (s.bridge?.underruns ?? 0) }
    private var dry0 = 0
    private var dry: Int { Mixer.shared.strips.reduce(0) { $0 + ($1.bridge?.underruns ?? 0) } }
    var dropouts: Int { watches.reduce(0) { $0 + $1.gaps } + max(0, dry - dry0) + gone }

    var short: [String: Any] { ["mode": mode.rawValue, "frames": Int(want), "dropouts": dropouts] }
    var json: [String: Any] {
        func one(_ name: String, _ w: IOWatch, _ rate: Double) -> [String: Any] {
            ["app": name, "frames": w.frames, "block_ms": (Double(w.frames) * 1000 / max(rate, 1)).rounded(toPlaces: 2), "dropouts": w.gaps, "lost_frames": w.lost, "late": w.late, "busiest": w.busiest.rounded(toPlaces: 3)]
        }
        var rows = Mixer.shared.strips.map { one($0.name, $0.dsp.watch, $0.rate) }
        let bus = MasterBus.shared
        if bus.running { rows.append(one("MASTER", bus.rack.dsp.watch, bus.rack.rate)) }
        return ["ok": true, "mode": mode.rawValue, "frames": Int(want), "modes": Dictionary(uniqueKeysWithValues: LatencyMode.allCases.map { ($0.rawValue, Int($0.frames)) }),
                "dropouts": dropouts, "late": watches.reduce(0) { $0 + $1.late }, "busiest": (watches.map(\.busiest).max() ?? 0).rounded(toPlaces: 3),
                "since_s": Date().timeIntervalSince(since).rounded(toPlaces: 1), "strips": rows]
    }
    /// how the three buttons are drawn, for GET /ui
    var drawn: [String: Any] { Dictionary(uniqueKeysWithValues: LatencyMode.allCases.map { m in (m.rawValue, ["on": m == mode, "fill": LatencySwitch.lamp(m == mode)] as [String: Any]) }) }
}

extension RateBridge {
    /// the setting changed while the bridge runs
    func follow(_ block: Double, out: UInt32) {
        Latency.give(outDev, out); inBlock = block; target = Self.wait(inRate, outRate, block, DevRate.block(outDev)); refit = true
    }
}

/// next to the version: the one in force is green, the others white (the look In and PRE/POST had until v71)
struct LatencySwitch: View {
    @ObservedObject var l = Latency.shared
    static func lamp(_ on: Bool) -> [Double] { on ? [0x33 / 255.0, 0xD1 / 255.0, 0x7A / 255.0] : [1, 1, 1] }
    private static let help: [LatencyMode: String] = [.low: "Low latency: the sound comes sooner. Not for heavy plug-ins such as Clarity Vx Pro: they need High", .mid: "Middle latency", .high: "High latency: the sound comes later, heavy plug-ins run without dropouts, the Mac works less"]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(LatencyMode.allCases, id: \.self) { m in
                let fill = Self.lamp(m == l.mode)
                Button { l.choose(m) } label: {
                    Text(m.rawValue.capitalized).font(.system(size: 9, weight: .bold)).foregroundStyle(FXSlot.colour(SlotInk.on(fill))).frame(width: 30, height: Split.slot)
                        .background(FXSlot.colour(fill), in: RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().pressHover().help(Self.help[m] ?? "")
                    .accessibilityLabel("Latency " + m.rawValue).accessibilityValue(m == l.mode ? "on" : "off").accessibilityIdentifier("latency." + m.rawValue)
            }
        }
    }
}
