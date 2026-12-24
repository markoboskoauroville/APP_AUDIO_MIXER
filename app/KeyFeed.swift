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
    func write(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, frames: Int, stride: Int = 1) {
    }
    func copy(from at: Int, _ dst: UnsafeMutablePointer<Float>, frames: Int) {
    }
}

final class KeyReader {
    let ring: KeyRing
    let inRate: Double, rate: Double
    private(set) var underruns = 0, overruns = 0, dropped = 0, delay = 0
    init(ring: KeyRing, inRate: Double, rate: Double) { self.ring = ring; self.inRate = inRate; self.rate = rate }
    @discardableResult func read(_ l: UnsafeMutablePointer<Float>, _ r: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        for i in 0..<frames { l[i] = 0; r[i] = 0 }
        return 0
    }
}
