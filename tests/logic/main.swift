// The sums of app/Logic.swift, run by the workflow before the build.
import Foundation
import CoreGraphics
import AudioToolbox
var bad = 0
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String) { if a == b { print("ok    \(what)") } else { bad += 1; print("FAIL  \(what): \(a), wanted \(b)") } }
func yes(_ c: Bool, _ what: String) { eq(c, true, what) }

eq(Snap.nextName([]), "Snapshot 1", "first snapshot")
eq(Snap.nextName(["Snapshot 1", "Snapshot 2"]), "Snapshot 3", "third")
eq(Snap.nextName(["Vocal", "Snapshot 2"]), "Snapshot 3", "1 renamed: no number again")
eq(Snap.nextName(["snapshot 9", "Snapshot 10"]), "Snapshot 11", "case, and ten after nine")
eq(Snap.nextName(["Snapshot", "Snapshot x", "Snapshot 2 b", "Snapshot -4"]), "Snapshot 1", "look-alikes do not count")
let many = (1...50).reduce(into: [String]()) { a, _ in a.append(Snap.nextName(a)) }
eq(Set(many).count, 50, "fifty in a row, all different")

eq(Snap.rename("Snapshot 1", to: " Vocal ", have: ["Snapshot 1"]), .ok("Vocal"), "rename trims")
eq(Snap.rename("A", to: "b", have: ["A", "B"]), .taken("B"), "a name in use is refused, whatever its case")
eq(Snap.rename("vocal", to: "Vocal", have: ["vocal"]), .ok("Vocal"), "the case of its own name may change")
eq(Snap.rename("A", to: "A", have: ["A"]), .same, "same name")
eq(Snap.rename("A", to: "   ", have: ["A"]), .empty, "empty name")
eq(Snap.rename("A", to: "x/y:z", have: ["A"]), .ok("x-y-z"), "no path in a name")
eq(Snap.sorted(["Snapshot 10", "Snapshot 9", "a"]), ["a", "Snapshot 9", "Snapshot 10"], "order of the list")

eq(Order.moved([1, 2, 3], from: 2, by: -1), [1, 3, 2], "up")
eq(Order.moved([1, 2, 3], from: 2, by: 1), nil, "last cannot go down")
eq(Order.moved([1, 2, 3], from: 0, by: -1), nil, "first cannot go up")

eq(Split.high(view: 900, rows: 8, over: false), 900, "v60: a window with room: the strips take its height")
eq(Split.high(view: 300, rows: 8, over: false), 220 + 158 + 120, "v60: a low one: six units, the empty slot, the In row and the least fader")
eq(Split.high(view: 300, rows: 8, over: true) - Split.high(view: 300, rows: 8, over: false), Split.bar + 4, "v60: and the lane of the scroller")
eq(Split.mixer(wish: 700, window: 1480), 700, "his width")
eq(Split.mixer(wish: 1400, window: 1480), 1480 - 11 - 340, "the plugin side keeps its minimum")
eq(Split.mixer(wish: 100, window: 1480), 520, "the mixer keeps its minimum")
eq(Split.mixer(wish: 700, window: Split.minWindow(sideOpen: true)), 520, "smallest window")
eq(Split.mixer(wish: 0, window: 1500), 600, "nothing chosen yet")
for n in 1...14 {
    let w = Split.allStrips(n)
    yes(!Split.strips(n, mixer: w).over, "double click: \(n) strips fit in \(Int(w))")
    if w > Split.minMixer { yes(Split.strips(n, mixer: w - 1).over, "one point less and \(n) strips run over") }
}
eq(Split.strips(2, mixer: 1400).each, 220, "a strip is never wider than 220")

typealias I = RackMath.Item
let g = CGSize(width: 911, height: 518)
var r = RackMath.place([I(open: true, size: g)], width: 930, view: 700)
yes(!r.vbar && !r.spots[0].hbar, "one plugin fits: no bars")
eq(r.spots[0].height, 36 + 518 + 5, "stripe and interface in one block")
r = RackMath.place([I(open: false, size: g), I(open: true, size: g), I(open: true, size: g)], width: 950, view: 700)
yes(r.vbar, "two open: the thick bar")
eq(r.spots[1].y, 36 + 6, "closed = its stripe only")
eq(r.spots[2].y, r.spots[1].y + r.spots[1].height + 6, "one under another")
eq(r.total, r.spots[2].y + r.spots[2].height, "total height")
r = RackMath.place([I(open: true, size: g)], width: 600, view: 900)
yes(r.spots[0].hbar && r.spots[0].pane == 518 + 15, "too wide: its own bar under it, nothing cut")
eq(RackMath.stripe(340), 66, "narrow: the snapshots on a second line")
let sp = RackMath.Spot(y: 500, height: 300, stripe: 36, pane: 250, hbar: false)
eq(RackMath.reveal(sp, at: 0, view: 400, total: 800), 400, "scroll down just enough")
eq(RackMath.reveal(sp, at: 450, view: 400, total: 1200), 450, "already there: no movement")
eq(RackMath.reveal(sp, at: 0, view: 200, total: 800), 500, "taller than the view: its stripe on top")

var by = false, opened = 0
func click(_ n: Int) { let a = ChipClick.act(n); if a.flip { by.toggle() }; if a.open { opened += 1 } }
click(1); yes(by && opened == 0, "chip: one click bypasses, at once")
click(1); yes(!by && opened == 0, "chip: another click switches it on again")
click(1); click(2); yes(!by && opened == 1, "chip: a double click opens and leaves an active plugin active")
by = true; click(1); click(2); yes(by && opened == 2, "chip: a double click leaves a bypassed plugin bypassed")
click(1); click(2); click(3); yes(by && opened == 3, "chip: a third click changes nothing")
eq(Put.back(9, at: 1, in: [1, 2]), [1, 9, 2], "undo: back in its place")
eq(Put.back(9, at: 5, in: [1]), [1, 9], "undo: the chain is shorter now")
var f: Float = 1, steps = 0
while f > 0 { let n = Fade.next(f, to: 0, frames: 64, rate: 48000); yes(n < f && f - n < 0.07, "fade goes down in small steps"); f = n; steps += 1 }
yes(steps == 15 || steps == 16, "the fade takes 20 ms")

eq(IconClick.act(shown: false, minimized: false, here: false, active: false), .show, "icon: closed -> shown")
eq(IconClick.act(shown: true, minimized: false, here: true, active: true), .hide, "icon: in front -> put away")
eq(IconClick.act(shown: true, minimized: false, here: true, active: false), .show, "icon: behind another app -> in front")
eq(IconClick.act(shown: true, minimized: false, here: false, active: true), .show, "icon: in another Space -> here")
eq(IconClick.act(shown: false, minimized: true, here: true, active: true), .show, "icon: minimized -> back")

let k = Bar.knob(track: 400, part: 0.5, value: 1)
eq(k.at + k.long, 400, "knob at the end")
eq(Bar.knob(track: 400, part: 0.01, value: 0).long, 36, "never too small to grab")
eq(Bar.value(at: 200, grab: k.long / 2, track: 400, long: k.long), 0.5, "a click in the middle goes to the middle")
eq(Bar.value(at: -50, grab: 10, track: 400, long: 100), 0, "past the end")

// ---------------------------------------------------------------- v51: sample rates, no sound
eq(Rates.expand([(8000, 48000)]), [32000, 44100, 48000], "a range gives the usual rates inside it (the ADAM D3V: 32 / 44.1 / 48)")
eq(Rates.expand([(44100, 44100), (48000, 48000), (96000, 96000)]), [44100, 48000, 96000], "single-value ranges")
eq(Rates.expand([(44100, 192000)]), [44100, 48000, 88200, 96000, 176400, 192000], "BlackHole: 44.1 to 192")
eq(Rates.expand([(47999.7, 48000.2)]), [48000], "a hair off still counts")
eq(Rates.expand([]), [], "no ranges, no rates")
eq(Rates.expand([(50000, 60000)]), [], "a range with no usual rate")

eq(Rates.label(48000), "48 kHz", "label 48")
eq(Rates.label(44100), "44.1 kHz", "label 44.1")
eq(Rates.label(96000), "96 kHz", "label 96")
eq(Rates.label(88200), "88.2 kHz", "label 88.2")
eq(Rates.label(176400), "176.4 kHz", "label 176.4")
eq(Rates.label(0), "? kHz", "label of nothing")
eq(Rates.strip(inRate: 96000, outRate: 48000), "96 kHz → 48 kHz", "strip text, two rates")
eq(Rates.strip(inRate: 48000, outRate: 48000), "48 kHz", "strip text, one rate")
eq(Rates.strip(inRate: 44100, outRate: 48000), "44.1 kHz → 48 kHz", "strip text, 44.1")
eq(Rates.delayText(converting: true, ms: 23.6), "converting, 24 ms", "delay text")
eq(Rates.delayText(converting: false, ms: 23.6), "", "no delay text on the direct path")
eq(Rates.alsoUsed([]), "", "used by nobody")
eq(Rates.alsoUsed(["Chrome", "Chrome"]), "also used by Chrome", "one app, listed twice")
eq(Rates.alsoUsed(["Chrome", "Live"]), "also used by Chrome and Live", "two apps")
eq(Rates.alsoUsed(["A", "B", "C", "D", "E"]), "also used by A, B and 3 more", "five apps")
eq(Rates.refused("ADAM", want: 96000, now: 48000), "ADAM would not switch to 96 kHz; it runs at 48 kHz.", "refused line")

yes(Rates.direct(inRate: 48000, outRate: 48000, inUID: "a", outUID: "b"), "same rate, two devices: direct")
yes(Rates.direct(inRate: 96000, outRate: 48000, inUID: "a", outUID: "a"), "same device: direct")
yes(!Rates.direct(inRate: 96000, outRate: 48000, inUID: "bh", outUID: "adam"), "96 to 48 on two devices: converting")
yes(Rates.direct(inRate: 48000.2, outRate: 48000, inUID: "a", outUID: "b"), "rates equal within half a hertz: direct")
let dl = Rates.delayMs(fillFrames: 1920, inRate: 96000, inBlock: 512, outBlock: 256, outRate: 48000)
yes(dl > 20 && dl < 40, "the delay of the converting path stays under 40 ms (\(Int(dl)) ms)")

// the ring: what goes in comes out, in order, over many wraps
do {
    let r = FrameRing(capacity: 1000)
    var src = [Float](repeating: 0, count: 1000), dst = [Float](repeating: 0, count: 800)
    var next = 0, expect = 0, good = true, total = 0
    for round in 0..<200 {
        let n = 100 + (round * 37) % 400
        for i in 0..<n { src[i * 2] = Float((next + i) % 4096); src[i * 2 + 1] = -Float((next + i) % 4096) }
        let w = r.write(src, frames: n); next += w
        let m = r.read(&dst, frames: 50 + (round * 53) % 350)
        for i in 0..<m { if dst[i * 2] != Float(expect % 4096) || dst[i * 2 + 1] != -Float(expect % 4096) { good = false }; expect += 1 }
        total += m
    }
    yes(good && total > 20000, "ring: frames come out in order over many wraps (\(total) frames)")
    let full = FrameRing(capacity: 100)
    let big = [Float](repeating: 1, count: 400)
    eq(full.write(big, frames: 200), 100, "ring: a full ring takes no more")
    eq(full.fill, 100, "ring: fill")
    var one = [Float](repeating: 0, count: 400)
    eq(full.read(&one, frames: 300), 100, "ring: reads only what is there")
    eq(full.read(&one, frames: 10), 0, "ring: empty gives nothing")
}

// the drift controller with a simulated ring: two clocks that are not the same, ten minutes each, no sound.
// The producer pushes 512-frame blocks at inRate × (1 + ppm); the consumer takes a block every 480 frames of its own clock,
// as many input frames as the ratio says (an ideal converter). No block may run dry, the ring never overflows, the fill stays in bounds.
func drift(_ inR: Double, _ outR: Double, ppm: Double, secs: Double = 600, startFill: Int? = nil) -> (under: Int, over: Int, minFill: Int, maxFill: Int, maxStep: Double, ordered: Bool) {
    let cap = Int(inR * 0.2), target = Int(inR * 0.020)
    let ring = FrameRing(capacity: cap)
    var pi = DriftPI()
    var blk = [Float](repeating: 0, count: 512 * 2), dst = [Float](repeating: 0, count: 4096 * 2)
    var made = 0, expect = 0, ordered = true
    func produce(_ n: Int) { for i in 0..<n { blk[i * 2] = Float((made + i) % 4096); blk[i * 2 + 1] = blk[i * 2] }; made += n }
    let pre = startFill ?? target
    var left = pre
    while left > 0 { let n = min(512, left); produce(n); ring.write(blk, frames: n); left -= n }
    let dt = 480 / outR, prodDt = 512 / (inR * (1 + ppm * 1e-6))
    var pw = 0.0, frac = 0.0, under = 0, over = 0, mn = Int.max, mx = 0, lastAdj = 0.0, maxStep = 0.0
    let blocks = Int(secs / dt)
    for b in 0..<blocks {
        let t = Double(b + 1) * dt
        while pw + prodDt <= t { pw += prodDt; produce(512); if ring.write(blk, frames: 512) < 512 { over += 1; } }
        let adj = pi.update(fill: Double(ring.fill), target: Double(target), rate: inR, dt: dt)
        maxStep = max(maxStep, abs(adj - lastAdj)); lastAdj = adj
        let need = 480 * (inR / outR) * (1 + adj) + frac
        let n = Int(need); frac = need - Double(n)
        if ring.fill < n { under += 1; continue }
        let got = ring.read(&dst, frames: n)
        for i in 0..<got { if dst[i * 2] != Float(expect % 4096) { ordered = false }; expect += 1 }
        mn = min(mn, ring.fill); mx = max(mx, ring.fill)
    }
    return (under, over, mn, mx, maxStep, ordered)
}
for (name, a, b, p) in [("48000 vs 48005", 48000.0, 48000.0, 5.0 / 48000 * 1e6), ("48000 vs 47995", 48000.0, 48000.0, -5.0 / 48000 * 1e6),
                        ("96000 to 48000", 96000.0, 48000.0, 0.0), ("96000 to 48000, +105 ppm", 96000.0, 48000.0, 105),
                        ("96000 to 48000, -150 ppm", 96000.0, 48000.0, -150), ("44100 to 48000, +100 ppm", 44100.0, 48000.0, 100),
                        ("192000 to 44100, -150 ppm", 192000.0, 44100.0, -150)] {
    let r = drift(a, b, ppm: p)
    let cap = Int(a * 0.2)
    yes(r.under == 0 && r.over == 0, "drift \(name), 10 minutes: no drop, no overflow (under \(r.under), over \(r.over))")
    yes(r.minFill > 0 && r.maxFill < cap, "drift \(name): fill stays in bounds (\(r.minFill) ... \(r.maxFill) of \(cap))")
    yes(r.maxStep < 100e-6, "drift \(name): the ratio never moves 100 ppm in one step (\(r.maxStep * 1e6) ppm)")
    yes(r.ordered, "drift \(name): no sample dropped or doubled, the order holds")
}
do {
    var pi = DriftPI()
    var a = 0.0
    for _ in 0..<2000 { a = pi.update(fill: 10_000_000, target: 0, rate: 48000, dt: 0.01) }
    yes(abs(a) <= 200e-6 + 1e-12, "the controller never leaves ±200 ppm, even for an absurd fill")
    pi.reset(); eq(pi.adj, 0, "reset")
}

// when the ring runs dry: silence with a short fade, wait for the refill, a short fade in
do {
    var u = Underrun()
    yes(!u.play(fill: 100, need: 480, target: 1000), "at the start it waits for the ring to fill")
    yes(u.play(fill: 1000, need: 480, target: 1000), "filled to the target: plays")
    var blk = [Float](repeating: 1, count: 480 * 2)
    u.shape(&blk, got: 480, want: 480)
    yes(blk[0] < 0.1 && blk[2 * 63 + 1] > 0.9 && blk[2 * 100] == 1, "first block after a start fades in")
    var cut = [Float](repeating: 1, count: 480 * 2)
    u.ranDry(); u.shape(&cut, got: 200, want: 480)
    yes(cut[0] == 1 && cut[2 * 199] < 0.1 && cut[2 * 200] == 0 && cut[2 * 479 + 1] == 0, "the tail fades out and the rest is silence")
    eq(u.count, 1, "the dry run is counted")
    yes(!u.play(fill: 500, need: 480, target: 1000), "after a dry run it waits for the refill")
    yes(u.play(fill: 1100, need: 480, target: 1000), "and plays again")
    u.ranDry(); u.ranDry(); eq(u.count, 2, "a dry run is counted once, not once per block")
}

// the device an application really plays into (v51 correction): Live's own output is BlackHole, the Mac's default stays the ADAM
do {
    let bh = "BlackHole2ch_UID", adam = "AppleUSBAudioEngine:ADAM:D3V", chrome = "BuiltInSpeakerDevice", mine = "mantra.appmixer.0F3A"
    let inU = Rates.playsInto([(running: true, uids: [bh])], defaultUID: adam)
    eq(inU, bh, "Live on BlackHole, default ADAM: it plays into BlackHole")
    let path = (inU ?? adam, adam)       // (in, out): heard on the default
    yes(!Rates.direct(inRate: 96000, outRate: 48000, inUID: path.0, outUID: path.1), "Live on BlackHole 96, default ADAM 48, heard on default: converting")
    eq(Rates.clock(direct: false, inUID: path.0, outUID: path.1), bh, "converting: the clock is BlackHole")
    eq(Rates.clock(direct: true, inUID: path.0, outUID: path.1), adam, "direct: the clock is the speakers, as before")
    eq(Rates.playsInto([(running: true, uids: [adam])], defaultUID: adam), adam, "an app on the default plays into the default")
    eq(Rates.playsInto([(running: true, uids: [adam, bh])], defaultUID: adam), bh, "several devices: the default comes last")
    eq(Rates.playsInto([(running: false, uids: [adam]), (running: true, uids: [bh])], defaultUID: adam), bh, "the object that runs wins over a silent one")
    eq(Rates.playsInto([(running: false, uids: [bh]), (running: true, uids: [chrome])], defaultUID: adam), chrome, "the one that runs, not the silent one")
    eq(Rates.playsInto([(running: true, uids: [mine, bh])], defaultUID: adam), bh, "our own aggregate is ignored")
    eq(Rates.playsInto([(running: true, uids: [mine])], defaultUID: adam), nil, "only our own aggregate: nothing said")
    eq(Rates.playsInto([(running: false, uids: [bh])], defaultUID: adam), bh, "silent app that still lists a device: that device")
    eq(Rates.playsInto([], defaultUID: adam), nil, "no process objects: nothing said (the caller takes the default)")
    eq(Rates.playsInto([(running: true, uids: [])], defaultUID: adam), nil, "an empty list: nothing said")
    yes(!Rates.rebuild(builtDirect: false, builtIn: bh, builtInRate: 96000, builtOutRate: 48000, nowDirect: false, nowIn: bh, nowInRate: 96000, nowOutRate: 48000), "nothing moved: no rebuild")
    yes(Rates.rebuild(builtDirect: true, builtIn: adam, builtInRate: 48000, builtOutRate: 48000, nowDirect: false, nowIn: bh, nowInRate: 96000, nowOutRate: 48000), "Live moves to BlackHole at 96: rebuild")
    yes(Rates.rebuild(builtDirect: false, builtIn: bh, builtInRate: 96000, builtOutRate: 48000, nowDirect: false, nowIn: "Other", nowInRate: 96000, nowOutRate: 48000), "converting, another input device: rebuild")
    yes(Rates.rebuild(builtDirect: false, builtIn: bh, builtInRate: 96000, builtOutRate: 48000, nowDirect: false, nowIn: bh, nowInRate: 88200, nowOutRate: 48000), "the input rate moved: rebuild")
    yes(!Rates.rebuild(builtDirect: true, builtIn: adam, builtInRate: 48000, builtOutRate: 48000, nowDirect: true, nowIn: bh, nowInRate: 48000, nowOutRate: 48000), "direct on both sides, same rates: no rebuild")
}

// the micro-resampler and the whole chain, offline (no device): a pure sine must stay a pure sine while the ratio moves.
// A sine obeys x[n+1] - 2 cos(w) x[n] + x[n-1] = 0 whatever its amplitude and phase; a click breaks it by its own size.
func residual(_ x: [Float], _ steps: [Double], freq: Double, outRate: Double, from: Int, to: Int? = nil) -> Double {
    var worst = 0.0
    let end = min(to ?? (x.count - 1), x.count - 1)
    if from + 1 >= end { return 1 }
    for n in max(1, from)..<end {
        let c = 2 * cos(2 * Double.pi * freq / outRate * steps[n])
        worst = max(worst, abs(Double(x[n + 1]) - c * Double(x[n]) + Double(x[n - 1])))
    }
    return worst
}
func dB(_ v: Double) -> Double { 20 * log10(max(v, 1e-30)) }
func adjRamp(_ block: Int) -> Double { let k = (block / 8) % 80; return Double(k < 40 ? k : 80 - k) * 5e-6 }      // 5 ppm every 8 blocks, 0 ... 195 ppm and back
do {
    // step 1.0: a pure delay of `latency` frames, nothing else
    let mr = MicroResampler(maxBlock: 4096)
    var src = [Float](), made = 0
    for i in 0..<20000 { let v = Float((i * 7919) % 1000) / 1000 - 0.5; src.append(v); src.append(-v) }
    var out = [Float](), blockSizes = [64, 500, 480, 1000, 33]
    var round = 0
    while out.count < 2 * 15000 {
        let n = blockSizes[round % blockSizes.count]; round += 1
        var buf = [Float](repeating: 0, count: n * 2)
        let m = buf.withUnsafeMutableBufferPointer { b in
            mr.process(frames: n, step: 1.0, out: b.baseAddress!) { dst, k in
                let take = min(k, 20000 - made); for i in 0..<(take * 2) { dst[i] = src[made * 2 + i] }; made += take; return take }
        }
        out.append(contentsOf: buf[0..<(m * 2)])
        if m < n { break }
    }
    var same = out.count >= 2 * 10000
    for j in 8..<min(10000, out.count / 2) { if abs(out[j * 2] - src[(j - 8) * 2]) > 1e-6 || abs(out[j * 2 + 1] - src[(j - 8) * 2 + 1]) > 1e-6 { same = false } }
    yes(same, "micro-resampler at step 1.0 is a pure delay of \(MicroResampler.latency) frames, in blocks of any size")
    var big = [Float](repeating: 0, count: 9000 * 2)
    eq(big.withUnsafeMutableBufferPointer { b in mr.process(frames: 9000, step: 1.0, out: b.baseAddress!) { _, _ in 0 } }, 0, "a block bigger than the buffer is refused, not written")
}
for freq in [1000.0, 10000.0] {
    // our stage alone, on a 48 kHz sine, the ratio moved 5 ppm every 8 blocks of 512
    let mr = MicroResampler(maxBlock: 4096)
    var n = 0, x = [Float](), steps = [Double]()
    for b in 0..<940 {
        var buf = [Float](repeating: 0, count: 512 * 2)
        let adj = adjRamp(b)
        let m = buf.withUnsafeMutableBufferPointer { p in
            mr.process(frames: 512, step: 1 + adj, out: p.baseAddress!) { dst, k in
                for i in 0..<k { let v = Float(0.5 * sin(2 * Double.pi * freq / 48000 * Double(n + i))); dst[i * 2] = v; dst[i * 2 + 1] = v }; n += k; return k }
        }
        for i in 0..<m { x.append(buf[i * 2]); steps.append(1 + adj) }
        if m < 512 { break }
    }
    let r = residual(x, steps, freq: freq, outRate: 48000, from: 2000)
    yes(x.count >= 940 * 512 && dB(r) < -80, "micro-resampler, \(Int(freq)) Hz, ratio moving ±195 ppm: no click, worst deviation \(Int(dB(r))) dBFS (limit -80)")
}
for freq in [1000.0, 10000.0] {
    // the whole chain as RateBridge runs it: ring at 96 kHz -> Apple's converter (fixed) -> micro-resampler -> 48 kHz, ten seconds
    let ring = FrameRing(capacity: 19200)
    guard let chain = RateChain(ring: ring, inRate: 96000, outRate: 48000) else { bad += 1; print("FAIL  chain: no converter"); continue }
    var inN = 0, x = [Float](), steps = [Double](), shortBlocks = 0
    var blk = [Float](repeating: 0, count: 512 * 2), outb = [Float](repeating: 0, count: 512 * 2)
    for b in 0..<940 {
        while ring.fill < 6000 {
            for i in 0..<512 { let v = Float(0.5 * sin(2 * Double.pi * freq / 96000 * Double(inN + i))); blk[i * 2] = v; blk[i * 2 + 1] = v }
            inN += 512; ring.write(blk, frames: 512)
        }
        let adj = adjRamp(b)
        let m = chain.render(frames: 512, adj: adj, out: &outb)
        if m < 512 { shortBlocks += 1 }
        for i in 0..<m { x.append(outb[i * 2]); steps.append(1 + adj) }
    }
    let r = residual(x, steps, freq: freq, outRate: 48000, from: 9600)
    eq(shortBlocks, 0, "chain 96 to 48 kHz, \(Int(freq)) Hz: every block full")
    yes(dB(r) < -80, "chain 96 to 48 kHz, \(Int(freq)) Hz, ratio moving ±195 ppm: no click, worst deviation \(Int(dB(r))) dBFS (limit -80)")
    var huge = [Float](repeating: 0, count: 9000 * 2)
    eq(chain.render(frames: 9000, adj: 0, out: &huge), 0, "chain: a block bigger than the limit gives nothing")
}
// INFORMATION ONLY, nothing depends on it any more: does Apple's own converter take a new input rate while it runs, and without a click?
// (RateBridge does not use it; if the line says refused or clicks, that is why the second stage is ours.)
final class ProbeGen {
    var n = 0; let w: Double; let buf = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2); var taken = 0
    init(w: Double) { self.w = w }
    deinit { buf.deallocate() }
}
enum Probe {
    static func input(_ c: AudioConverterRef, _ packets: UnsafeMutablePointer<UInt32>, _ data: UnsafeMutablePointer<AudioBufferList>,
                      _ d: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
        guard let user = user else { packets.pointee = 0; return noErr }
        let g = Unmanaged<ProbeGen>.fromOpaque(user).takeUnretainedValue()
        let n = min(Int(packets.pointee), 16384)
        for i in 0..<n { let v = Float(0.5 * sin(g.w * Double(g.n + i))); g.buf[i * 2] = v; g.buf[i * 2 + 1] = v }
        g.n += n; g.taken += n
        packets.pointee = UInt32(n)
        data.pointee.mNumberBuffers = 1
        data.pointee.mBuffers.mNumberChannels = 2
        data.pointee.mBuffers.mDataByteSize = UInt32(n * 8)
        data.pointee.mBuffers.mData = UnsafeMutableRawPointer(g.buf)
        return noErr
    }
}
do {
    func fmt(_ r: Double) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: r, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    }
    var i = fmt(96000), o = fmt(48000), c: AudioConverterRef?
    if AudioConverterNew(&i, &o, &c) == noErr, let cc = c {
        var cx = UInt32(kAudioConverterSampleRateConverterComplexity_Mastering)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterComplexity, 4, &cx)
        var ql = UInt32(kAudioConverterQuality_Max)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterQuality, 4, &ql)
        let freq = 1000.0, g = ProbeGen(w: 2 * Double.pi * freq / 96000)
        let me = Unmanaged.passUnretained(g).toOpaque()
        var x = [Float](), steps = [Double](), changeAt = [Int](), refused: OSStatus = 0, short = 0, k = 0, ratio = 96000.0
        let ob = UnsafeMutablePointer<Float>.allocate(capacity: 512 * 2); defer { ob.deallocate() }
        for b in 0..<940 {
            if b > 0 && b % 8 == 0 {
                k += 1; ratio = 96000 * (1 + 5e-6 * Double(k))
                var d = fmt(ratio)
                let st = AudioConverterSetProperty(cc, kAudioConverterCurrentInputStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &d)
                if st != noErr { refused = st; break }
                changeAt.append(x.count)
            }
            var n = UInt32(512)
            var abl = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 512 * 8, mData: UnsafeMutableRawPointer(ob)))
            let st = AudioConverterFillComplexBuffer(cc, { Probe.input($0, $1, $2, $3, $4) }, me, &n, &abl, nil)
            if st != noErr || n < 512 { short += 1 }
            for j in 0..<Int(n) { x.append(ob[j * 2]); steps.append(ratio / 96000) }      // phase step per output frame = w_in * ratio / 48000 = (2 pi f / 48000) * (ratio / 96000)
        }
        if refused != 0 { print("INFO  Apple's converter REFUSED a new input rate on a running converter (status \(refused)); not used, stage B is ours") }
        else {
            // x holds the converter's output; steps[n] * (2 pi f / 48000) is the phase step per output frame (w_in * ratio / 48000)
            let all = residual(x, steps, freq: freq, outRate: 48000, from: 9600)
            var near = 0.0
            for a in changeAt where a > 9600 && a + 24 < x.count { near = max(near, residual(x, steps, freq: freq, outRate: 48000, from: a - 8, to: a + 24)) }
            print("INFO  Apple's converter took \(changeAt.count) new input rates while running (5 ppm each); short blocks \(short); input taken \(g.taken); worst deviation overall \(Int(dB(all))) dBFS, around a change \(Int(dB(near))) dBFS (a click is above -80). Nothing depends on this.")
        }
        AudioConverterDispose(cc)
    } else { print("INFO  no Apple converter 96000 to 48000 here") }
}


// ---- v52: the rack's rate (Bluetooth at 16 kHz, Waves takes 44.1 to 96 kHz)
let waves: (Double) -> Bool = { $0 >= 44100 && $0 <= 96000 }
eq(RackRate.choose(16000, takes: waves), 48000, "16 kHz Bluetooth: the rack runs at 48 kHz (3 x 16)")
eq(RackRate.choose(48000, takes: waves), 48000, "48 kHz: the channel's own rate, nothing converts")
eq(RackRate.choose(44100, takes: waves), 44100, "44.1 kHz: its own")
eq(RackRate.choose(22050, takes: waves), 44100, "22.05 kHz: 44.1 (2 x)")
eq(RackRate.choose(8000, takes: waves), 48000, "8 kHz: 48 (6 x)")
eq(RackRate.choose(24000, takes: waves), 48000, "24 kHz: 48 (2 x)")
eq(RackRate.choose(192000, takes: waves), 96000, "192 kHz: 96 (half)")
eq(RackRate.choose(176400, takes: waves), 88200, "176.4 kHz: 88.2 (half)")
eq(RackRate.choose(16000, takes: { _ in false }), nil, "a plugin that takes nothing: no rate")
eq(RackRate.candidates(16000).first, 16000, "the channel's own rate is always tried first")
eq(Set(RackRate.candidates(16000)).count, RackRate.candidates(16000).count, "no rate tried twice")
eq(RackRate.candidates(48000), [48000, 96000, 44100, 88200], "48 kHz: own, double, then the nearest")
eq(RackRate.frames(done: 0, n: 320, from: 16000, to: 48000), 960, "320 frames at 16 kHz = 960 at 48 kHz")
eq(RackRate.frames(done: 0, n: 512, from: 48000, to: 48000), 512, "same rate: the same frames")
do {
    var done = 0, total = 0
    for k in 0..<10000 { let n = [320, 137, 512, 441][k % 4]; total += RackRate.frames(done: done, n: n, from: 16000, to: 44100); done += n }
    eq(total, Int((Double(done) * 44100 / 16000).rounded(.down)), "16 to 44.1 kHz over 10000 odd blocks: exact, no drift")
}
eq(RackRate.note(strip: 16000, rack: 48000), "rack at 48 kHz", "the note when converting")
eq(RackRate.note(strip: 48000, rack: 48000), "", "no note when not")

// the converter around a rack: 16 kHz -> 48 kHz -> 16 kHz, odd blocks, every block exactly as long as asked, the sine comes back
do {
    let inR = 16000.0, rackR = 48000.0, f = 1000.0
    if let up = RackResampler(inRate: inR, outRate: rackR), let down = RackResampler(inRate: rackR, outRate: inR) {
        let a = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2), b = UnsafeMutablePointer<Float>.allocate(capacity: 8192 * 2)
        var done = 0, outAll: [Float] = [], exact = true, realShort = 0
        for k in 0..<400 {
            let n = [320, 137, 256, 511][k % 4]
            for i in 0..<n { let x = Float(0.5 * sin(2 * Double.pi * f * Double(done + i) / inR)); a[i * 2] = x; a[i * 2 + 1] = -x }
            let m = RackRate.frames(done: done, n: n, from: inR, to: rackR); done += n
            up.push(a, frames: n); let gu = up.pull(b, frames: m)
            down.push(b, frames: m); let gd = down.pull(a, frames: n)
            if k > 4 && (gu != m || gd != n) { realShort += 1 }
            if gu > m || gd > n { exact = false }
            for i in 0..<n { outAll.append(a[i * 2]) }
            if k > 4 && abs(a[1] + a[0]) > 1e-4 { exact = false }      // the right channel stays the left one's mirror
        }
        yes(exact, "rack converter: blocks exactly as asked, channels kept apart")
        eq(realShort, 0, "rack converter: never runs dry after the start")
        let tail = outAll.suffix(16000)
        let rms = sqrt(tail.reduce(0) { $0 + Double($1) * Double($1) } / Double(tail.count))
        yes(abs(20 * log10(rms / (0.5 / 2.0.squareRoot()))) < 0.5, "rack converter: a 1 kHz sine comes back at its level (\(rms))")
        a.deallocate(); b.deallocate()
    } else { bad += 1; print("FAIL  no rack converter 16 to 48 kHz") }
}

// ---- v52: the MASTER rack's bus
eq(MasterRoute.feeds(rackOn: true, busRunning: true, tapped: true, direct: true, out: "spk", busUID: "spk"), true, "a straight channel on the Mac's output feeds MASTER's rack")
eq(MasterRoute.feeds(rackOn: false, busRunning: true, tapped: true, direct: true, out: "spk", busUID: "spk"), false, "no plugins on MASTER: every channel plays straight")
eq(MasterRoute.feeds(rackOn: true, busRunning: false, tapped: true, direct: true, out: "spk", busUID: "spk"), false, "bus not running: nothing is silenced")
eq(MasterRoute.feeds(rackOn: true, busRunning: true, tapped: true, direct: true, out: "hdmi", busUID: "spk"), false, "a channel on its own output is not MASTER's")
eq(MasterRoute.feeds(rackOn: true, busRunning: true, tapped: true, direct: false, out: "spk", busUID: "spk"), false, "a converting channel plays on its own")
eq(MasterRoute.feeds(rackOn: true, busRunning: true, tapped: false, direct: true, out: "spk", busUID: "spk"), false, "no tap, no feed")
eq(MasterRoute.feeds(rackOn: true, busRunning: true, tapped: true, direct: true, out: "", busUID: ""), false, "no output, no feed")
eq(MasterRoute.take(fill: 300, need: 512, playing: false, most: 3072).take, 0, "bus: waits for two blocks")
eq(MasterRoute.take(fill: 1024, need: 512, playing: false, most: 3072).take, 512, "bus: plays once two blocks are in")
eq(MasterRoute.take(fill: 200, need: 512, playing: true, most: 3072).playing, false, "bus: ran dry, waits again")
eq(MasterRoute.take(fill: 200, need: 512, playing: true, most: 3072).take, 200, "bus: what is there is played")
eq(MasterRoute.take(fill: 10000, need: 512, playing: true, most: 3072).drop, 10000 - 512 - 3072, "bus: the delay stays bounded")

// v54
let scr = CGRect(x: 0, y: 0, width: 2560, height: 1415), plug = CGSize(width: 500, height: 228)
func beside(_ m: CGRect, _ others: [CGRect] = [], column: CGRect? = nil) -> CGRect { Beside.place(size: plug, screen: scr, mixer: m, column: column, others: others, step: 26) }
let atLeft = CGRect(x: 0, y: 200, width: 760, height: 690), one = beside(atLeft)
eq(one.origin, CGPoint(x: 770, y: 662), "beside: right of the mixer")
eq(beside(CGRect(x: 1800, y: 200, width: 760, height: 690)).minX, 1290, "beside: at the right edge, left of it")
eq(Beside.overlap(beside(atLeft, [one]), one), false, "beside: the second not over the first")
eq(beside(CGRect(x: 40, y: 915, width: 2480, height: 500)).maxY, 905, "beside: no side room, below")
eq(beside(CGRect(x: 40, y: 0, width: 2480, height: 500)).minY, 510, "beside: no side room, above")
let col = CGRect(x: 2321, y: 0, width: 174, height: 1415)
eq(Beside.overlap(beside(CGRect(x: 40, y: 0, width: 2480, height: 1415), column: col), col), false, "beside: no place, the slot column free")
yes(stride(from: 0.0, through: 1.0, by: 0.05).allSatisfy { r in stride(from: 0.0, through: 1.0, by: 0.05).allSatisfy { g in stride(from: 0.0, through: 1.0, by: 0.05).allSatisfy { b in SlotInk.ratio(SlotInk.on([r, g, b]), [r, g, b]) >= 4.5 } } }, "slot ink: 4.5 : 1 on every colour")

// ---- v58: the search box of the plug-in chooser
let shelf: [PluginSearch.Item] = [("AULowpass", "Apple"), ("AUHighpass", "Apple"), ("BC PatchWork", "Blue Cat Audio"), ("FabFilter Pro-C 2", "FabFilter"),
                                  ("FabFilter Pro-Q 3", "FabFilter"), ("Gullfoss", "Soundtheory"), ("Réverbe", "Été")].map { PluginSearch.Item(name: $0.0, maker: $0.1) }
func found(_ t: String) -> [String] { PluginSearch.match(shelf, t).map { shelf[$0].name } }
eq(found(""), shelf.map(\.name), "search: empty box = the whole list, in its order")
eq(found("   "), shelf.map(\.name), "search: only spaces = the whole list")
eq(found("pass"), ["AULowpass", "AUHighpass"], "search: characters in the middle of a name")
eq(found("GULL"), ["Gullfoss"], "search: any case")
eq(found("apple"), ["AULowpass", "AUHighpass"], "search: the maker counts")
eq(found("pro q"), ["FabFilter Pro-Q 3"], "search: two words, pro q finds Pro-Q 3")
eq(found("q pro"), ["FabFilter Pro-Q 3"], "search: the words in any order")
eq(found("proq"), ["FabFilter Pro-Q 3"], "search: the hyphen need not be typed")
eq(found("pro-q"), ["FabFilter Pro-Q 3"], "search: the hyphen may be typed")
eq(found("cat patch"), ["BC PatchWork"], "search: one word from the maker, one from the name")
eq(found("reverbe ete"), ["Réverbe"], "search: accents need not be typed")
eq(found("-"), ["FabFilter Pro-C 2", "FabFilter Pro-Q 3"], "search: a lone hyphen is a character too")
eq(found("gull pro"), [], "search: every word must fit")
eq(found("xyz"), [], "search: no match = empty")
eq(PluginSearch.nothing, "nothing matches", "search: the line for an empty answer")

// ---- v81: folders per maker while nothing is typed, the flat list only for typed characters
let mixed: [PluginSearch.Item] = [("Pro-Q 3", "FabFilter"), ("AULowpass", "Apple"), ("Gullfoss", "Soundtheory"), ("Pro-C 2", "FabFilter"), ("bx_console", "brainworx"), ("AUHipass", "Apple")].map { PluginSearch.Item(name: $0.0, maker: $0.1) }
func lines(_ t: String, _ open: String? = nil, first: Bool = false) -> [PluginFolders.Line] { PluginFolders.lines(mixed, typed: t, open: open, first: first) }
let closed: [PluginFolders.Line] = [.folder("Apple"), .folder("brainworx"), .folder("FabFilter"), .folder("Soundtheory")]
eq(PluginFolders.makers(mixed), ["Apple", "brainworx", "FabFilter", "Soundtheory"], "folders: each maker once, alphabetical, any case")
eq(PluginFolders.makers([]), [], "folders: no plug-in, no folder")
eq(PluginFolders.plugins(of: "FabFilter", in: mixed), [0, 3], "folders: a maker holds exactly its plug-ins, in the list's order")
eq(lines(""), closed, "folders: nothing typed = the closed folders and no plug-in")
eq(lines("  "), closed, "folders: only spaces = nothing typed")
eq(lines("", first: true), [.first] + closed, "folders: PatchWork keeps the first place")
eq(lines("", "FabFilter"), [.folder("Apple"), .folder("brainworx"), .folder("FabFilter"), .plugin(0), .plugin(3), .folder("Soundtheory")], "folders: the open one shows its plug-ins under it")
eq(lines("", "Nobody"), closed, "folders: an unknown maker opens nothing")
eq(lines("pro"), [.plugin(0), .plugin(3)], "folders: typed = the flat matches, no folder")
eq(lines("pro", "Apple", first: true), [.plugin(0), .plugin(3)], "folders: typed = no folder, also with one open")
eq(lines("xyz"), [], "folders: typed without a match = empty")

sidechainTests()          // v56: tests/logic/Sidechain.swift
placeTests()              // v68: tests/logic/PlaceTests.swift
print(bad == 0 ? "all passed" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
