// v68: the fader before or after the rack (app/Place.swift), run by main.swift: 1. a rack that only delays; 2. a real limiter, on a strip and on MASTER.
import Foundation
import AudioToolbox

private func buf(_ n: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }
private let N = 512

/// a constant 1 through a rack that is `late` frames late; returns the smallest and largest whole gain HEARD over all blocks after the first sound
private func delayed(_ p: Place, late: Int, _ each: (Int) -> Void) -> (Float, Float) {
    let x = buf(N), y = buf(N); defer { x.deallocate(); y.deallocate() }
    var line = [Float](repeating: 0, count: late), lo: Float = 9, hi: Float = 0
    for k in 0..<120 {
        each(k)
        for i in 0..<N { x[i] = 1; y[i] = 1 }
        let e = p.begin(N, late: late); p.before(x, y)
        line += (0..<N).map { x[$0] }
        let g = p.after()
        for i in 0..<N {
            let dev = p.device ? (e.0 + (e.1 - e.0) * Float(i) / Float(N)) : 1      // MASTER: the Mac's volume comes after
            let h = line[i] * g[i] * dev; if k * N > late + N { lo = min(lo, h); hi = max(hi, h) }
        }
        line.removeFirst(N)
    }
    return (lo, hi)
}

func placeTests() {
    for late in [0, 300, 4096] {
        for f in [Float(0.25), 0.001, 4] {
            for device in [false, true] where !(device && f > 1) {
                let p = Place(device: device); p.fader = f; p.settle()
                let r = delayed(p, late: late) { k in if k == 30 { p.post = true }; if k == 70 { p.post = false } }
                yes(r.0 > f * 0.98 && r.1 < f * 1.02, "place: \(device ? "MASTER" : "a strip") at gain \(f), rack \(late) frames late: PRE to POST and back, the level never moves (\(r.0) ... \(r.1))")
            }
        }
        let p = Place(device: true); p.post = true; p.settle()                       // MASTER's fader moves while POST: never louder than its two ends
        let r = delayed(p, late: late) { k in p.fader = k < 40 ? 1 : k < 80 ? 0.01 : 1 }
        yes(r.1 < 1.02 && r.0 > 0.0098, "place: MASTER in POST, the fader down and up, rack \(late) frames late: what is heard follows it (\(r.0) ... \(r.1))")
    }
    let m = Place(); m.fader = 0; m.settle(); m.post = true
    let s = delayed(m, late: 4096) { _ in }; eq(s.1, 0, "place: a fader at the bottom, switched to POST, 4096 frames late: silence all the time")
    let q = Place(); q.post = true; q.rest = 0; q.fader = 0.5; q.settle()
    eq(delayed(q, late: 0) { _ in }.1, 0, "place: muted in POST: silence")
    eq(Place.master(db: -12, settable: true), powf(10, -0.6), "place: MASTER at -12 dB"); eq(Place.master(db: -60, settable: true), 0.001, "place: MASTER at the bottom"); eq(Place.master(db: 6, settable: true), 1, "place: MASTER's boost is not in it"); eq(Place.master(db: -20, settable: false), 1, "place: a device without a volume")

    // Apple's peak limiter, 18 dB of gain in front of its ceiling, in the app's own chain
    func limited(_ level: Float, fader: Float, post: Bool, device: Bool) -> (Float, Float) {      // seen by the unit, heard
        var d = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_PeakLimiter, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0), u: AudioUnit?
        guard let c = AudioComponentFindNext(nil, &d), AudioComponentInstanceNew(c, &u) == noErr, let unit = u else { return (-1, -1) }
        let input = FXInput(), key = FXKey(); guard FXStart.start(unit, input, key, 48000) == noErr else { return (-1, -1) }
        AudioUnitSetParameter(unit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, 18, 0)
        var t = 0.0, z = UInt32(8); if AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &t, &z) == noErr { input.late = Int((t * 48000).rounded()) }
        let chain = FXChain([unit], [input], 48000), p = Place(device: device); p.fader = fader; p.post = post; p.settle()
        var top: Float = 0
        for k in 0..<200 {
            for i in 0..<N { let v = level * Float(sin(Double(k * N + i) * 2 * .pi * 440 / 48000)); chain.a0[i] = v; chain.a1[i] = v }
            p.begin(N, late: chain.late); p.before(chain.a0, chain.a1); chain.run(N); let g = p.after()
            if k > 100 { for i in 0..<N { top = max(top, abs(chain.res0[i] * g[i]) * (device ? fader : 1)) } }
        }
        AudioUnitUninitialize(unit); AudioComponentInstanceDispose(unit)
        return (p.seen, top)
    }
    func near(_ a: Float, _ b: Float) -> Bool { abs(20 * log10f(a / b)) < 0.1 }
    let g = powf(10, -0.6), full = limited(0.5, fader: 1, post: false, device: false).1, low = limited(0.5 * g, fader: 1, post: false, device: false).1
    yes(full > 0 && low > 0 && !near(full * g, low), "place: the limiter answers 0.5 with \(full) and 0.5 at -12 dB with \(low)")
    for device in [false, true] {
        let a = limited(0.5, fader: g, post: false, device: device), b = limited(0.5, fader: g, post: true, device: device), w = device ? "MASTER" : "a strip"
        yes(near(a.0, 0.5) && near(a.1, full * g), "place: \(w), limiter, PRE at -12 dB: it sees \(a.0), heard \(a.1)")
        yes(near(b.0, 0.5 * g) && near(b.1, low), "place: \(w), limiter, POST at -12 dB: it sees \(b.0), heard \(b.1)")
    }
}
