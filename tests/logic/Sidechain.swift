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

func sidechainTests() {
    listTwoInputUnits()
    keyFeedTests()
}
