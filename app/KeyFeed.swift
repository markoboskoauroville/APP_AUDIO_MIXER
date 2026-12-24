// KeyFeed.swift (v56): the sidechain's way from one strip to a plugin on another. Marko, 24.12.2026: "add the side chain to AAM ...
// when you speak, I can hear you through loud music because of side chaining."
// KeyRing: the source strip's audio thread writes its sound (after its own plugins, before its fader) and never waits for anybody.
// KeyReader: one per plugin that listens; it keeps its own place in the ring, so one strip can key several plugins.
// No window and no device in here: tests/logic compiles it. After init nothing is allocated and no lock is taken.
import Foundation

/// one writer; the oldest frames are overwritten. The position only grows; a barrier sits between the data and the position.
final class KeyRing {
    static let cap = 131072                                  // stereo frames, a power of two
    static let maxWrite = 16384
    private let data: UnsafeMutablePointer<Float>
    private let pos: UnsafeMutablePointer<Int>               // [0] frames written so far, [8] the writer's block
    init() {
        data = .allocate(capacity: Self.cap * 2); data.initialize(repeating: 0, count: Self.cap * 2)
        pos = .allocate(capacity: 16); pos.initialize(repeating: 0, count: 16)
    }
    deinit { data.deallocate(); pos.deallocate() }
    var written: Int { let w = pos[0]; OSMemoryBarrier(); return w }
    var block: Int { pos[8] }
    /// writer: one block, both channels; `stride` = the distance between two samples of one channel
    func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int, stride: Int = 1) {
        guard frames > 0, frames <= Self.maxWrite else { return }
        let w = pos[0], m = Self.cap - 1
        for i in 0..<frames { let k = ((w + i) & m) * 2; data[k] = l[i * stride]; data[k + 1] = r[i * stride] }
        let b = pos[8]
        pos[8] = frames >= b ? frames : b - max(1, (b - frames) / 64)      // the largest block of late: blocks that vary do not run dry
        OSMemoryBarrier(); pos[0] = w + frames
    }
    /// a reader: `frames` interleaved frames from its own place
    func copy(from at: Int, _ dst: UnsafeMutablePointer<Float>, frames: Int) {
        let m = Self.cap - 1
        for i in 0..<frames { let k = ((at + i) & m) * 2; dst[i * 2] = data[k]; dst[i * 2 + 1] = data[k + 1] }
    }
}

/// one plugin's place in a ring, at the plugin's rate. It starts one block of the source and one of its own behind the writer
/// (`delay`, frames of the source: the smallest distance that never runs dry on one clock). Empty: silence, counted, and it waits for
/// that distance again. Too far behind (a held-up reader, a faster source clock): the oldest is dropped, counted.
final class KeyReader {
    static let most = 40960                                  // source frames in one block: 8192 at 44.1 kHz from a 192 kHz source fit
    let ring: KeyRing
    let inRate: Double, rate: Double                         // the source's and the plugin's
    private let conv: RackResampler?                         // the rack's own converter (Resample.swift)
    private let il: UnsafeMutablePointer<Float>
    private var at = 0, begun = false, waiting = true, done = 0
    // plain numbers, written by the audio thread, read by the screen
    private(set) var underruns = 0, overruns = 0, dropped = 0, delay = 0
    init(ring: KeyRing, inRate: Double, rate: Double) {
        self.ring = ring; self.inRate = inRate; self.rate = rate
        conv = abs(inRate - rate) >= 0.5 ? RackResampler(inRate: inRate, outRate: rate) : nil
        il = .allocate(capacity: Self.most * 2); il.initialize(repeating: 0, count: Self.most * 2)
    }
    deinit { il.deallocate() }
    /// audio thread: the next `frames` frames at the plugin's rate; returns how many frames of the source are in them (the rest is silence)
    @discardableResult func read(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        var real = 0
        if let c = conv {
            let n = RackRate.frames(done: done, n: frames, from: rate, to: inRate)
            done &+= frames
            real = take(n)
            if n > 0, n <= Self.most { c.push(il, frames: n) }
            if frames <= Self.most { c.pull(il, frames: frames) }
        } else { real = take(frames) }
        let n = min(frames, Self.most)
        for i in 0..<n { l[i] = il[i * 2]; r[i] = il[i * 2 + 1] }
        if n < frames { for i in n..<frames { l[i] = 0; r[i] = 0 } }
        return real
    }
    /// n frames of the source into il; what is missing is silence
    private func take(_ n: Int) -> Int {
        guard n > 0, n <= Self.most else { return 0 }
        let w = ring.written, b = ring.block, hold = n + b
        if !begun { at = w; begun = true }
        var k = 0
        if waiting, b > 0, w - at >= hold { waiting = false; at = w - hold; delay = hold }
        if !waiting {
            if w - at > min(2 * hold + 1024, KeyRing.cap / 2) { overruns &+= 1; dropped &+= w - at - hold; at = w - hold; delay = hold }
            k = min(n, w - at)
            ring.copy(from: at, il, frames: k)
            at += k
            if k < n { underruns &+= 1; waiting = true }
        }
        if k < n { for i in (k * 2)..<(n * 2) { il[i] = 0 } }
        return k
    }
}
