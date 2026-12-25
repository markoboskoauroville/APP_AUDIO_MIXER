// Place.swift (v68): where a strip's fader stands against its rack. Marko, 25.12.2026: "chain can be pre-fader or post-fader, one toggle
// button." PRE (as it always was): sound -> rack -> fader. POST: sound -> fader -> rack. Mute, duck and MASTER's boost stay after the
// rack in both, so a muted strip is silent whatever its plug-ins still give. Needs nothing of the app: tests/logic runs it with real units.
import Foundation

/// the gain before the rack (a) and the gain after it (b). Their product is always the strip's whole gain, also while the switch moves:
/// the gain after the rack follows the gain before it by the rack's latency, so a look-ahead plug-in makes no loud moment.
final class Place {
    // main thread: what is wanted
    var fader: Float = 1                      // the fader alone, linear
    var rest: Float = 1                       // mute, duck, boost
    var post = false
    var step: Float = 1.0 / 2400              // per frame: full travel in 50 ms at 48 kHz
    /// MASTER: its fader is the Mac's own volume, after everything we do. POST lowers the sound before the rack and gives the same back
    /// after it: the plug-ins see the lowered sound, and what is heard has the fader once.
    let device: Bool
    // audio thread
    private(set) var f: Float = 1, r: Float = 1
    private(set) var seen: Float = 0          // the loudest sample of the last block handed to the first plug-in
    private var f0: Float = 1, r0: Float = 1, n = 0
    private var from: Float = 0, to: Float = 0, t = 0, late = 0      // the switch: 0 = PRE, 1 = POST, t frames ago
    private static let ring = 65536
    private let g: UnsafeMutablePointer<Float>, past: UnsafeMutablePointer<Float>?
    private var at = 0, since = 0             // MASTER: the gains given before the rack, and for how many frames they are written
    init(device: Bool = false) {
        self.device = device
        g = .allocate(capacity: FXChain.cap); g.initialize(repeating: 1, count: FXChain.cap)
        past = device ? .allocate(capacity: Place.ring) : nil; past?.initialize(repeating: 1, count: Place.ring)
    }
    deinit { g.deallocate(); past?.deallocate() }
    /// the strip's whole gain now
    var gain: Float { f * r }
    /// a block may pass full scale: the soft limiter is on
    var loud: Bool { max(max(f0, f), max(max(r0, r), max(f0 * r0, f * r))) > 1.0001 || (device && (from != 0 || to != 0)) }
    /// main thread, before the sound starts: there at once, no ramp
    func settle() { f = fader; r = rest; from = post ? 1 : 0; to = from; t = 0; since = 0 }

    /// audio thread, first in every block; the whole gain at its two ends
    @discardableResult @inline(__always) func begin(_ frames: Int, late l: Int) -> (Float, Float) {
        func go(_ x: Float, _ want: Float) -> Float { want < x ? max(want, x - step * Float(frames)) : min(want, x + step * Float(frames)) }
        n = frames; f0 = f; r0 = r; f = go(f, fader); r = go(r, rest)
        let want: Float = post ? 1 : 0
        if from == to, want != to { to = want; t = 0; late = max(0, l); if from == 0 { since = 0 } }      // one switch at a time, each to its end
        if from == to { late = max(0, l) }
        late = min(late, Place.ring - FXChain.cap)
        return (f0 * r0, f * r)
    }
    /// 0...1, the place of the fader k frames into the switch
    @inline(__always) private func place(_ k: Int) -> Float { from == to ? to : from + (to - from) * max(0, min(1, Float(k) * step)) }
    @inline(__always) private func fad(_ i: Int) -> Float { f0 + (f - f0) * Float(i) / Float(n) }
    /// audio thread: the sound on its way into the rack
    func before(_ x: UnsafeMutablePointer<Float>, _ y: UnsafeMutablePointer<Float>) {
        var pk: Float = 0
        let idle = from == 0 && to == 0
        for i in 0..<n {
            if !idle {
                let p = place(t + i), a = 1 - p + p * fad(i)
                x[i] *= a; y[i] *= a
                past?[(at + i) & (Place.ring - 1)] = a
            }
            pk = max(pk, max(abs(x[i]), abs(y[i])))
        }
        seen = pk
    }
    /// audio thread, last in every block: the gain of every frame after the rack
    func after() -> UnsafePointer<Float> {
        if from == 0 && to == 0 {
            let g0 = device ? 1 : f0 * r0, g1 = device ? 1 : f * r
            for i in 0..<n { g[i] = g0 + (g1 - g0) * Float(i) / Float(n) }
        } else if let past {
            for i in 0..<n { g[i] = since + i < late ? 1 : 1 / max(past[(at + i - late + Place.ring) & (Place.ring - 1)], 0.0001) }
        } else {
            for i in 0..<n {
                let p = place(t + i - late), q = fad(i), rr = r0 + (r - r0) * Float(i) / Float(n)
                g[i] = p >= 1 ? rr : rr * q / (1 - p + p * q)
            }
        }
        skip()
        return UnsafePointer(g)
    }
    /// audio thread: the block is over (also one that had no rack)
    @inline(__always) func skip() {
        if from != 0 || to != 0 { at = (at + n) & (Place.ring - 1); since = min(since + n, Place.ring) }
        if from != to { t += n; if Float(t - late) * step >= 1 { from = to } }
    }
}
extension FXChain {
    /// how late the rack's sound is, in frames of the strip: the plug-ins (a bypassed one is held back as long) and the two converters
    var late: Int {
        var k = 0
        for i in inputs { k += i.late }
        guard converts else { return k }
        return Int((Double(k + RackResampler.lead) * stripRate / rate).rounded()) + RackResampler.lead
    }
}

extension Place {
    /// MASTER's fader as its rack sees it: the number on the fader, never under -60 dB (what goes in must come back out)
    static func master(db: Float, settable: Bool) -> Float { settable ? max(0.001, powf(10, min(0, db) / 20)) : 1 }
}
