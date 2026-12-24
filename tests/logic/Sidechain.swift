// v56: the sidechain, run by main.swift. 1. the key feed alone (numbers); 2. real Audio Units through the app's own chain.
import Foundation
import AudioToolbox

private func buf(_ n: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }

/// the known signal: frame k carries k + 1 on the left and -(k + 1) on the right (exact in a Float up to 2^24)
private final class Clocked {
    let ring = KeyRing(), reader: KeyReader
    let l = buf(16384), r = buf(16384)
    var sent = 0, out: [Float] = [], mirror = true, ages = Set<Int>()
    init(_ inRate: Double = 48000, _ rate: Double = 48000) { reader = KeyReader(ring: ring, inRate: inRate, rate: rate) }
    deinit { l.deallocate(); r.deallocate() }
    func write(_ n: Int) { for i in 0..<n { l[i] = Float(sent + i + 1); r[i] = -l[i] }; ring.write(l, r, frames: n); sent += n }
    func read(_ n: Int) {
        reader.read(l, r, frames: n)
        if l[0] > 0 { ages.insert(sent - Int(l[0]) + 1) }              // how old the first frame of this block is
        for i in 0..<n { out.append(l[i]); if r[i] != -l[i] { mirror = false } }
    }
    /// both sides on one clock, each at the end of its own block
    func run(_ w: Int, _ rd: Int, frames: Int) { for t in 1...frames { if t % w == 0 { write(w) }; if t % rd == 0 { read(rd) } } }
    /// everything after the first sound: one unbroken count, nothing lost, nothing doubled
    var unbroken: Bool {
        guard let a = out.firstIndex(where: { $0 != 0 }) else { return false }
        for i in (a + 1)..<out.count where out[i] != out[i - 1] + 1 { return false }
        return true
    }
}

func keyFeedTests() {
    for (w, rd) in [(512, 512), (512, 128), (128, 512), (480, 512), (441, 1024), (1024, 137)] {
        let c = Clocked(); c.run(w, rd, frames: 60000)
        yes(c.unbroken && c.mirror, "key feed: written in \(w), read in \(rd): sample-equal, both channels")
        eq(c.reader.delay, w + rd, "key feed: written in \(w), read in \(rd): the stated delay is one block of each")
        // on one clock frame k of the source comes out this many frames after it was sent
        let a = c.out.firstIndex { $0 != 0 } ?? 0, late = a + 1 - Int(c.out[a])
        yes(late >= w && late < 2 * w, "key feed: written in \(w), read in \(rd): \(late) frames late, between one and two blocks of the source")
        eq(c.reader.underruns + c.reader.overruns, 0, "key feed: written in \(w), read in \(rd): never dry, never full")
    }
    do {
        let c = Clocked(); c.run(512, 512, frames: 51200)
        for _ in 0..<20 { c.read(512) }                                 // the source app quits
        eq(c.reader.underruns, 1, "key feed: the source stops: one underrun, waiting is not counted again")
        yes(c.out.suffix(10000).allSatisfy { $0 == 0 }, "key feed: and silence")
        c.out = []; c.run(512, 512, frames: 51200)
        yes(c.unbroken, "key feed: the source is back: sound again, sample-equal")
        eq(c.reader.underruns, 1, "key feed: and no new underrun")
        c.ages = []; for _ in 0..<40 { c.write(512) }                   // the reader is held up for 40 blocks
        c.read(512)
        eq(c.reader.overruns, 1, "key feed: the reader is late: one overrun")
        eq(c.ages, [1024], "key feed: the OLDEST is dropped, the delay is back at 1024 frames")
        eq(c.reader.dropped, 39 * 512, "key feed: and the dropped frames are counted")
        for _ in 0..<600 { c.write(512) }                               // more than the ring holds
        c.ages = []; c.read(512)
        eq(c.ages, [1024], "key feed: more than the whole ring late: the newest is played, never a torn block")
    }
    do {
        let c = Clocked(); for _ in 0..<50 { c.read(512) }
        eq(c.reader.underruns, 0, "key feed: a source that never sounded is no underrun")
        yes(c.out.allSatisfy { $0 == 0 }, "key feed: it is silence")
    }
    do {                                                                // two real threads
        let ring = KeyRing(), rd = KeyReader(ring: ring, inRate: 48000, rate: 48000), end = DispatchSemaphore(value: 0)
        let total = 6_000_000
        Thread.detachNewThread {
            let l = buf(512), r = buf(512); var k = 0
            while k < total { for i in 0..<512 { l[i] = Float(k + i + 1); r[i] = -l[i] }; ring.write(l, r, frames: 512); k += 512; if k % 5120 == 0 { usleep(50) } }
            end.signal()
        }
        let l = buf(480), r = buf(480); var torn = 0, real = 0, last: Float = 0, back = 0
        while end.wait(timeout: .now()) == .timedOut {
            let n = rd.read(l, r, frames: 480); real += n
            if n > 0 { if l[0] <= last { back += 1 }; last = l[n - 1] }
            for i in 0..<n where r[i] != -l[i] || (i > 0 && l[i] != l[i - 1] + 1) { torn += 1 }
        }
        yes(real > 100_000, "key feed: two threads: sound came through (\(real) frames)")
        eq(torn + back, 0, "key feed: two threads: no torn block, never backwards")
        l.deallocate(); r.deallocate()
    }
    for (a, b) in [(48000.0, 44100.0), (44100.0, 48000.0), (16000.0, 48000.0), (96000.0, 48000.0)] {      // rates that differ: RackResampler
        let ring = KeyRing(), rd = KeyReader(ring: ring, inRate: a, rate: b), l = buf(8192), r = buf(8192)
        let wb = 512, rb = 512; var sent = 0, got: [Float] = [], tw = 0.0, tr = 0.0
        let on = Int(a)                                                 // one second of silence, then a 1 kHz tone at 0.5
        while got.count < Int(b * 3) {
            if tw <= tr {
                for i in 0..<wb { let k = sent + i; l[i] = k < on ? 0 : Float(0.5 * sin(2 * Double.pi * 1000 * Double(k - on) / a)); r[i] = -l[i] }
                ring.write(l, r, frames: wb); sent += wb; tw += Double(wb) / a
            } else { rd.read(l, r, frames: rb); got.append(contentsOf: UnsafeBufferPointer(start: l, count: rb)); tr += Double(rb) / b }
        }
        let tail = got.suffix(Int(b)), rms = sqrt(tail.reduce(0) { $0 + Double($1) * Double($1) } / Double(tail.count))
        yes(abs(20 * log10(max(1e-9, rms) / (0.5 / 2.0.squareRoot()))) < 0.5, "key feed \(Int(a)) to \(Int(b)): a 1 kHz tone at its level (\(rms))")
        eq(rd.underruns + rd.overruns, 0, "key feed \(Int(a)) to \(Int(b)): never dry, never full")
        let first = got.firstIndex { abs($0) > 0.1 } ?? -1
        let ms = (Double(first) / b - 1) * 1000
        yes(ms > 0 && ms < 60, "key feed \(Int(a)) to \(Int(b)), blocks of 512: the tone is \((ms * 100).rounded() / 100) ms late")
        l.deallocate(); r.deallocate()
    }
    for ppm in [100.0, -100.0] {                                        // two devices' clocks, ten minutes
        let c = Clocked(); var tw = 0.0, tr = 0.0, reads = 0, silent = 0
        while tr < 600 {
            if tw <= tr { c.write(512); if c.sent > 8_000_000 { c.sent = 0 }; tw += 512 / (48000 * (1 + ppm * 1e-6)) }
            else { let u = c.reader.read(c.l, c.r, frames: 512); reads += 1; if u < 512 { silent += 1 }; tr += 512.0 / 48000 }
        }
        yes(silent < 12 && c.reader.overruns < 12, "key feed: clocks \(Int(ppm)) ppm apart, 10 min: \(silent) of \(reads) blocks with a gap, \(c.reader.overruns) jumps")
    }
}

/// what this machine offers with two input busses (information for docs/V56_SIDECHAIN_FACTS.md)
func listTwoInputUnits() {
    var d = AudioComponentDescription(), c: AudioComponent? = nil, n = 0
    while let k = AudioComponentFindNext(c, &d) {
        c = k; n += 1
        var a = AudioComponentDescription(); AudioComponentGetDescription(k, &a)
        guard [kAudioUnitType_Effect, kAudioUnitType_MusicEffect, kAudioUnitType_Mixer, kAudioUnitType_Panner, kAudioUnitType_FormatConverter].contains(a.componentType) else { continue }
        var name: Unmanaged<CFString>?; AudioComponentCopyName(k, &name)
        var u: AudioUnit?
        guard AudioComponentInstanceNew(k, &u) == noErr, let unit = u else { print("INFO  unit \(name?.takeRetainedValue() as String? ?? "?"): would not open"); continue }
        var i = UInt32(0), z = UInt32(4)
        let st = AudioUnitGetProperty(unit, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &i, &z)
        let t = String(bytes: [24, 16, 8, 0].map { UInt8((a.componentType >> $0) & 255) }, encoding: .ascii) ?? "?"
        print("INFO  unit \(t) \(name?.takeRetainedValue() as String? ?? "?"): input busses \(st == noErr ? "\(i)" : "error \(st)")")
        AudioComponentInstanceDispose(unit)
    }
    print("INFO  \(n) components on this machine")
}

private func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
private func open(_ type: String, _ sub: String, _ manu: String) -> AudioUnit? {
    var d = AudioComponentDescription(componentType: code(type), componentSubType: code(sub), componentManufacturer: code(manu), componentFlags: 0, componentFlagsMask: 0)
    guard let c = AudioComponentFindNext(nil, &d) else { return nil }
    var u: AudioUnit?; return AudioComponentInstanceNew(c, &u) == noErr ? u : nil
}
/// a strip as an IOProc sees it: stereo buffers in and out, a rack or none
private final class TestStrip {
    let ins = AudioBufferList.allocate(maximumBuffers: 3), outs = AudioBufferList.allocate(maximumBuffers: 2)
    var chain: FXChain?, input = FXInput(), key = FXKey(), status: OSStatus = 0
    init(_ unit: AudioUnit?, _ rate: Double) {
        for b in [ins, outs] { for i in 0..<b.count { b[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: 2048, mData: buf(512)) } }
        guard let u = unit else { return }
        status = FXStart.start(u, input, key, rate)
        chain = status == noErr ? FXChain([u], [input], rate, keys: [FXStart.inputs(u) >= 2 ? key : nil]) : nil
    }
    var x: UnsafeMutablePointer<Float> { ins[1].mData!.assumingMemoryBound(to: Float.self) }      // buffer 0 is the output device's own input (v29)
    var y: UnsafeMutablePointer<Float> { ins[2].mData!.assumingMemoryBound(to: Float.self) }
    func run() { guard let c = chain else { return }; for i in 0..<512 { c.a0[i] = x[i]; c.a1[i] = y[i] }; c.run(512) }
}
private func rms(_ p: UnsafePointer<Float>, _ n: Int) -> Double { var s = 0.0; for i in 0..<n { s += Double(p[i]) * Double(p[i]) }; return sqrt(s / Double(n)) }

/// music on one strip, a gated tone on another as its key: 60 blocks tone, 60 silence, 60 tone, 60 silence
private func duckRun(_ music: TestStrip, _ voice: TestStrip, from ring: KeyRing?, rate: Double) -> (open: Float, shut: Float, loud: Double, soft: Double, first: Int) {
    var seed: UInt32 = 1, open: Float = 1, shut: Float = 0, loud: [Double] = [], soft: [Double] = [], first = -1
    for b in 0..<240 {
        let on = (b / 60) % 2 == 0
        for i in 0..<512 {
            seed = seed &* 1664525 &+ 1013904223
            music.x[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * 0.2; music.y[i] = music.x[i]
            voice.x[i] = on ? Float(0.5 * sin(2 * Double.pi * 440 * Double(b * 512 + i) / rate)) : 0; voice.y[i] = voice.x[i]
        }
        voice.run(); if let r = ring { KeyTap.write(r, voice.chain, voice.ins.unsafePointer, voice.outs.unsafeMutablePointer, skip: 1) }
        music.run()
        guard let c = music.chain else { return (0, 0, 0, 0, -1) }
        if first < 0 && music.key.peak > 0.05 { first = b }
        if b % 60 < 6 { continue }                                      // the block where the gate moves, the delay, the ring-out
        let out = rms(c.res0, 512) / rms(music.x, 512)
        if on { open = min(open, music.key.peak); soft.append(out) } else { shut = max(shut, music.key.peak); loud.append(out) }
    }
    return (open, shut, loud.reduce(0, +) / Double(loud.count), soft.reduce(0, +) / Double(soft.count), first)
}

func unitTests() {
    for (sub, what) in [("SdSt", "stereo key"), ("SdMo", "mono key")] {
        guard let u = open("aufx", sub, "MaTe") else { yes(false, "test unit \(sub) is installed on this machine (tests/probe/install.sh)"); continue }
        let m = TestStrip(u, 48000), v = TestStrip(open("aufx", "lpas", "appl"), 48000), dry = TestStrip(nil, 48000)
        eq(m.status, noErr, "\(what): the unit starts")
        var r = duckRun(m, v, from: nil, rate: 48000)
        eq(m.chain?.bad ?? -1, 0, "\(what), no source: the unit asked for its key and the host lives")
        eq(max(r.open, r.shut), 0, "\(what), no source: its key input receives silence")
        yes(abs(r.loud - 1) < 1e-6 && abs(r.soft - 1) < 1e-6, "\(what), no source: the music is untouched")
        yes(m.key.able, "\(what): the unit is known to take a sidechain")
        for (name, from) in [("a strip with a plugin", v), ("a strip without plugins", dry)] {
            let ring = KeyRing(); m.key.reader = KeyReader(ring: ring, inRate: 48000, rate: 48000)
            r = duckRun(m, from, from: ring, rate: 48000)
            yes(r.open > 0.4 && r.shut < 0.01, "\(what) from \(name): sidechain_peak follows the gate (tone \(r.open), silence \(r.shut))")
            yes(abs(r.soft - 0.1) < 0.02 && abs(r.loud - 1) < 0.02, "\(what) from \(name): the music goes down with the tone (\(r.soft)) and comes back (\(r.loud))")
            yes(r.first >= 0 && r.first <= 2, "\(what) from \(name): the key arrives in block \(r.first)")
            eq(m.key.reader?.underruns ?? -1, 0, "\(what) from \(name): never dry")
        }
        m.key.reader = nil
        r = duckRun(m, dry, from: nil, rate: 48000)
        eq(max(r.open, r.shut), 0, "\(what), source taken away: silence again")
    }
    if let u = open("aufx", "SdSt", "MaTe") {
        let m = TestStrip(u, 48000), dry = TestStrip(nil, 44100), ring = KeyRing()
        m.key.reader = KeyReader(ring: ring, inRate: 44100, rate: 48000)
        // a block of 512 at 48 kHz takes 470 frames of this source and it gives 512: the two clocks are 9 % apart: the feed must live through it, drop and never crash
        let r = duckRun(m, dry, from: ring, rate: 48000)
        yes(r.open > 0.1 && (m.key.reader?.overruns ?? 0) > 0, "a source running far too fast: heard, the oldest dropped (\(m.key.reader?.overruns ?? 0) times)")
    }
    if let u = open("aumx", "mcmx", "appl") {                            // Apple's own unit with more than one input: it sums them
        let m = TestStrip(u, 48000), dry = TestStrip(nil, 48000), ring = KeyRing()
        eq(m.status, noErr, "Apple's AUMultiChannelMixer starts in our chain, \(FXStart.inputs(u)) input busses")
        m.key.reader = KeyReader(ring: ring, inRate: 48000, rate: 48000)
        let r = duckRun(m, dry, from: ring, rate: 48000)
        yes(m.key.able && r.open > 0.4 && r.shut < 0.001, "AUMultiChannelMixer: its second bus receives the tone (\(r.open)) and silence (\(r.shut))")
        yes(r.soft > r.loud + 1, "AUMultiChannelMixer: the tone is in its sum (\(r.soft) against \(r.loud))")
    }
    if let u = open("aufx", "lpas", "appl") {
        let m = TestStrip(u, 48000)
        yes(!m.key.able && m.chain?.keys[0] == nil, "a unit with one input: no sidechain, nothing added to its chain")
    }
}

func sidechainTests() {
    listTwoInputUnits()
    keyFeedTests()
    unitTests()
}
