// MasterBus.swift (v52): the MASTER rack. Marko, 17.12.2026: "the MASTER channel has no way to add audio plugins ... the master must
// have the same plugin slots, same add/remove/bypass behaviour, same rack, same UI." The master's rack is a Strip like an app's
// (id "master"), so RackView, RackHost, prepare, saveRack and the snapshots are the very same code. The sound: while MASTER has
// plugins, every channel that plays straight on the Mac's default output hands its sound after its fader to this bus (one ring per
// channel); the bus runs on that output, sums them, runs MASTER's rack and plays. With no plugins the bus is off and nothing changes.
import Foundation
import CoreAudio
import AudioToolbox

/// one channel's way into the bus: the channel's audio thread writes, the bus's audio thread reads
final class BusFeed {
    let ring = FrameRing(capacity: 32768)
    private let wtmp: UnsafeMutablePointer<Float>, rtmp: UnsafeMutablePointer<Float>
    var fresh = true                       // set on the main thread: the reader empties the ring before it plays again
    private var playing = false            // reader side
    let clock = RingClock()                // v92: what the bus adds to this channel's way
    init() {
        wtmp = .allocate(capacity: FXChain.cap * 2); wtmp.initialize(repeating: 0, count: FXChain.cap * 2)
        rtmp = .allocate(capacity: FXChain.cap * 2); rtmp.initialize(repeating: 0, count: FXChain.cap * 2)
    }
    /// channel's audio thread: its output (first two channels) into the ring; the output itself becomes silence (the bus plays it)
    func write(_ outData: UnsafeMutablePointer<AudioBufferList>, _ t: UnsafePointer<AudioTimeStamp>, _ rate: Double) {
        let outs = UnsafeMutableAudioBufferListPointer(outData)
        var frames = 0
        for b in outs { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0, frames <= FXChain.cap else { return }
        for i in 0..<(frames * 2) { wtmp[i] = 0 }
        var ch = 0
        for b in outs {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)), fr = min(frames, Int(b.mDataByteSize) / (4 * n))
            for k in 0..<n {
                if ch < 2 { for i in 0..<fr { wtmp[i * 2 + ch] = d[i * n + k] } }
                ch += 1
            }
            for i in 0..<(fr * n) { d[i] = 0 }
        }
        if ch == 1 { for i in 0..<frames { wtmp[i * 2 + 1] = wtmp[i * 2] } }
        clock.wrote(ring.written, rate, t)
        ring.write(wtmp, frames: frames)
    }
    /// bus's audio thread: this channel's frames added into l and r
    func add(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int, _ at: UnsafePointer<AudioTimeStamp>, _ rate: Double) {
        if fresh { ring.clear(); playing = false; fresh = false }
        let t = MasterRoute.take(fill: ring.fill, need: frames, playing: playing, most: 4 * frames + 1024)
        playing = t.playing
        var drop = t.drop
        while drop > 0 { let k = min(drop, FXChain.cap); ring.read(rtmp, frames: k); drop -= k }
        guard t.take > 0 else { return }
        clock.sounds(Double(ring.taken), rate, at)
        let n = ring.read(rtmp, frames: min(t.take, FXChain.cap))
        for i in 0..<n { l[i] += rtmp[i * 2]; r[i] += rtmp[i * 2 + 1] }
    }
}

final class MasterBus {
    static let shared = MasterBus()
    let rack = Strip(id: Master.id, name: "MASTER", icon: nil, db: 0)
    final class List { let feeds: [BusFeed]; init(_ f: [BusFeed]) { feeds = f } }
    private(set) var list = List([])                 // what the audio thread reads; old lists are kept (the thread may hold one)
    private static var old: [List] = []
    private var members: [ObjectIdentifier] = []
    private(set) var running = false, uid = ""
    private var dev = AudioObjectID(kAudioObjectUnknown), proc: AudioDeviceIOProcID?
    private let q = DispatchQueue(label: "aam.masterbus", qos: .userInteractive)
    private let sumL: UnsafeMutablePointer<Float>, sumR: UnsafeMutablePointer<Float>
    private init() {
        sumL = .allocate(capacity: FXChain.cap); sumL.initialize(repeating: 0, count: FXChain.cap)
        sumR = .allocate(capacity: FXChain.cap); sumR.initialize(repeating: 0, count: FXChain.cap)
    }

    /// v68: MASTER's fader (the Mac's volume) as its rack sees it when it stands after the fader; main thread, at every move
    func follow() { rack.dsp.place.fader = Place.master(db: Master.shared.dbValue(), settable: Master.shared.settable) }
    /// v71: the latency setting, on the device the bus plays on (this app's own block there)
    func follow(block: UInt32) { if running { rack.dsp.watch.fresh = true; Latency.give(dev, block); for s in Mixer.shared.strips where s.dsp.feed != nil { s.feed.fresh = true } } }
    /// at the start: MASTER's rack as it was, at the rate of the Mac's output
    func boot() {
        let r = DevRate.rate(uid: Mixer.defaultOutputUID()); if r > 0 { rack.rate = r }
        Mixer.shared.restoreRack(rack)
    }
    /// main thread, after every scan and every change of MASTER's rack: the bus on or off, and which channels feed it
    func sync() {
        let m = Mixer.shared
        let want = !rack.fx.isEmpty && (!Bench.on || !Bench.master.isEmpty)
        let def = Bench.on ? Bench.master : Mixer.defaultOutputUID()
        if running && (!want || def != uid || abs(DevRate.rate(dev) - rack.rate) >= 0.5) { stop() }
        if want && !running && !def.isEmpty { start(def) }
        var feeds: [BusFeed] = []
        for s in m.strips {
            let on = MasterRoute.feeds(rackOn: want, busRunning: running, tapped: s.tapID != kAudioObjectUnknown, direct: s.builtDirect, out: s.builtOut, busUID: uid)
            if on { feeds.append(s.feed); if s.dsp.feed !== s.feed { s.feed.fresh = true; s.dsp.feed = s.feed } }
            else if s.dsp.feed != nil { s.dsp.feed = nil }
        }
        let ids = feeds.map { ObjectIdentifier($0) }
        if ids != members { members = ids; Self.old.append(list); list = List(feeds) }
    }
    private func start(_ u: String) {
        let d = Mixer.device(uid: u)
        guard d != kAudioObjectUnknown else { return }
        let r = DevRate.rate(d)
        if r > 0, abs(r - rack.rate) >= 0.5 { rack.rate = r; Mixer.shared.prepare(rack) }
        follow(); rack.dsp.place.step = 1 / Float(max(rack.rate, 8000) * 0.05); rack.dsp.place.settle()
        Latency.give(d, Latency.shared.want); rack.dsp.watch.fresh = true
        let watch = rack.dsp.watch, hz = rack.rate
        var p: AudioDeviceIOProcID?
        var st = AudioDeviceCreateIOProcIDWithBlock(&p, d, q) { [unowned self] _, _, _, outData, outTime in watch.begin(outTime, outData); self.render(outData, outTime, hz); watch.end(hz) }
        guard st == noErr, let pp = p else { rack.fxError = "MASTER bus: no IOProc (\(st))"; return }
        st = AudioDeviceStart(d, pp)
        guard st == noErr else { AudioDeviceDestroyIOProcID(d, pp); rack.fxError = "MASTER bus would not start (\(st))"; return }
        dev = d; proc = pp; uid = u; running = true
    }
    private func stop() {
        for s in Mixer.shared.strips where s.dsp.feed != nil { s.dsp.feed = nil }       // the channels play straight again first
        members = []; Self.old.append(list); list = List([])
        if let p = proc, dev != kAudioObjectUnknown { AudioDeviceStop(dev, p); AudioDeviceDestroyIOProcID(dev, p) }
        proc = nil; dev = AudioObjectID(kAudioObjectUnknown); uid = ""; running = false
    }
    /// the bus's audio thread: the sum of the channels -> MASTER's rack -> the output. No allocation, no locks.
    private func render(_ outData: UnsafeMutablePointer<AudioBufferList>, _ t: UnsafePointer<AudioTimeStamp>, _ rate: Double) {
        let outs = UnsafeMutableAudioBufferListPointer(outData)
        var frames = 0
        for b in outs { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0 else { return }
        guard frames <= FXChain.cap else { for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }; return }
        let c = rack.dsp.chain
        let l = c?.a0 ?? sumL, r = c?.a1 ?? sumR
        for i in 0..<frames { l[i] = 0; r[i] = 0 }
        for f in list.feeds { f.add(l, r, frames: frames, t, rate) }
        var o0 = l, o1 = r
        let place = rack.dsp.place
        var lim = false, hit = false, gain: UnsafePointer<Float>?
        place.begin(frames, late: c?.late ?? 0)
        if let c = c { place.before(l, r); c.run(frames); o0 = c.res0; o1 = c.res1; if place.loud { lim = true; gain = place.after() } else { place.skip() } } else { place.skip() }
        var oc = 0
        for b in outs {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)), fr = min(frames, Int(b.mDataByteSize) / (4 * n))
            for k in 0..<n {
                if oc < 2 { let src = oc == 0 ? o0 : o1; if lim, let gain { for i in 0..<fr { d[i * n + k] = softLimit(src[i] * gain[i], &hit) } } else { for i in 0..<fr { d[i * n + k] = src[i] } } } else { for i in 0..<fr { d[i * n + k] = 0 } }
                oc += 1
            }
        }
        if hit { rack.dsp.clips &+= 1 }
    }
    var json: [String: Any] {
        ["fx": rack.fx.map { (["name": $0.name, "bypass": $0.bypass, "open": $0.open] as [String: Any]).merging($0.keyJson) { a, _ in a } }, "bypass": rack.rackOff, "fader": rack.rackPost ? "post" : "pre", "error": rack.fxError, "bus": running,
         "device": uid, "rate": Int(rack.rate), "rack_rate": Int(rack.rackRate), "feeds": members.count,
         "rack": ["latency": rack.dsp.chain?.late ?? 0, "renders": rack.fx.map { $0.input.renders }, "ok": rack.dsp.chain?.ok ?? 0, "bad": rack.dsp.chain?.bad ?? 0, "converts": rack.dsp.chain?.converts ?? false, "peak_in": Double(rack.dsp.place.seen), "peak_out": Double(rack.dsp.chain?.peakOut ?? 0)] as [String: Any]]
    }
}

extension Mixer {
    var masterRack: Strip { MasterBus.shared.rack }
    /// every rack: the apps' and MASTER's
    var rackStrips: [Strip] { strips + [masterRack] }
}
