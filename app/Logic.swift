// Logic.swift (v50): the sums behind the rack, the snapshots and the divider, with no window and no sound in them, so the
// workflow can test them (tests/logic/main.swift) before anything is built.
import Foundation
import CoreGraphics

/// names of snapshots
enum Snap {
    static func clean(_ n: String) -> String {
        String(n.trimmingCharacters(in: .whitespacesAndNewlines).map { "/:\\".contains($0) ? "-" : $0 }.prefix(60))
    }
    /// "Snapshot N", N one above the highest there is: never an existing name, and a later picture always has a higher number
    static func nextName(_ have: [String]) -> String {
        let top = have.compactMap { n -> Int? in
            let p = n.lowercased().split(separator: " ", omittingEmptySubsequences: false)
            guard p.count == 2, p[0] == "snapshot", let k = Int(p[1]), k > 0, k < 1_000_000 else { return nil }
            return k
        }.max() ?? 0
        return "Snapshot \(top + 1)"
    }
    enum Rename: Equatable { case ok(String), same, empty, taken(String) }
    /// the disk does not tell "Vocal" from "vocal", so neither does this; only the case of the same snapshot may change
    static func rename(_ old: String, to new: String, have: [String]) -> Rename {
        let n = clean(new)
        if n.isEmpty { return .empty }
        if n == old { return .same }
        if let t = have.first(where: { $0 != old && $0.lowercased() == n.lowercased() }) { return .taken(t) }
        return .ok(n)
    }
    static func sorted(_ a: [String]) -> [String] { a.sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
}

/// v58: which plug-ins of a list fit the typed characters. One function over a plain list, with no window in it: the chooser asks it
/// today (Chooser.swift), a remote may ask it later. The answer is the places in the list, in the list's own order.
enum PluginSearch {
    struct Item: Equatable { let name: String, maker: String }
    static let nothing = "nothing matches"
    static func words(_ typed: String) -> [String] { plain(typed).split(whereSeparator: \.isWhitespace).map(String.init) }
    /// every typed word must stand somewhere in the name or the maker: any case, any place, any order. Accents and the signs inside
    /// a name need not be typed: "proq" and "pro q" both find Pro-Q 3
    static func match(_ list: [Item], _ typed: String) -> [Int] {
        let ws = words(typed).map { ($0, bare($0)) }
        if ws.isEmpty { return Array(list.indices) }
        return list.indices.filter { i in
            let texts = [plain(list[i].name), plain(list[i].maker)], bares = texts.map(bare)
            return ws.allSatisfy { w, b in texts.contains { $0.contains(w) } || (!b.isEmpty && bares.contains { $0.contains(b) }) }
        }
    }
    private static func plain(_ t: String) -> String { t.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    private static func bare(_ t: String) -> String { String(t.filter { $0.isLetter || $0.isNumber }) }
}

/// v81: what the chooser shows. Nothing typed = one folder per maker, as the menu before v58 had (its own grouping), the open one with its
/// plug-ins under it; a typed character = the flat list of matches and no folder. A plug-in is its place in the list.
enum PluginFolders {
    enum Line: Hashable { case first, folder(String), plugin(Int) }          // first = Blue Cat PatchWork, above the folders
    static func makers(_ list: [PluginSearch.Item]) -> [String] { Array(Set(list.map(\.maker))).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending } }
    static func plugins(of maker: String, in list: [PluginSearch.Item]) -> [Int] { list.indices.filter { list[$0].maker == maker } }
    static func lines(_ list: [PluginSearch.Item], typed: String, open: String?, first: Bool) -> [Line] {
        if !PluginSearch.words(typed).isEmpty { return PluginSearch.match(list, typed).map(Line.plugin) }
        return (first ? [.first] : []) + makers(list).flatMap { mk in [.folder(mk)] + (mk == open ? plugins(of: mk, in: list).map(Line.plugin) : []) }
    }
}

enum Order {
    /// one step up or down the chain; nil when there is nowhere to go
    static func moved<T>(_ a: [T], from i: Int, by d: Int) -> [T]? {
        let j = i + d
        guard d != 0, a.indices.contains(i), a.indices.contains(j) else { return nil }
        var b = a; b.swapAt(i, j); return b
    }
}

/// a click on a plugin's chip above the fader: the first one bypasses at once, the second one of a double click takes that back
/// and opens the plugin, so a double click never leaves the bypass changed and a single one never waits
enum ChipClick {
    struct Act: Equatable { var flip: Bool; var open: Bool }
    static func act(_ count: Int) -> Act { count == 1 ? Act(flip: true, open: false) : (count == 2 ? Act(flip: true, open: true) : Act(flip: false, open: false)) }
}
/// v55: where a plugin window goes (Cocoa numbers, y up). Places in this order: right of the mixer, left of it, below, above.
/// A place no other plugin window lies on is taken first; none free = cascade. No side holds the window whole: on the screen,
/// with the slot column of the strip it was opened from left uncovered.
enum Beside {
    static let gap: CGFloat = 10
    static func overlap(_ a: CGRect, _ b: CGRect) -> Bool { a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY }
    static func place(size: CGSize, screen: CGRect, mixer: CGRect, column: CGRect?, others: [CGRect], step: CGFloat) -> CGRect {
        let w = size.width, h = size.height
        func at(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        func clampX(_ x: CGFloat) -> CGFloat { max(screen.minX, min(x, screen.maxX - w)) }
        func clampY(_ y: CGFloat) -> CGFloat { max(screen.minY, min(y, screen.maxY - h)) }
        func inside(_ r: CGRect) -> Bool { r.minX >= screen.minX && r.maxX <= screen.maxX && r.minY >= screen.minY && r.maxY <= screen.maxY }
        /// the allowed place on the screen, on no other plugin window, nearest to the wished one
        func free(_ wish: CGRect, _ allowed: (CGRect) -> Bool) -> CGRect? {
            let xs = [wish.minX, screen.minX, screen.maxX - w] + others.flatMap { [$0.maxX + gap, $0.minX - gap - w] }
            let ys = [wish.minY, screen.minY, screen.maxY - h] + others.flatMap { [$0.minY - gap - h, $0.maxY + gap] }
            var best: CGRect? = nil, near = CGFloat.greatestFiniteMagnitude
            for x in xs {
                for y in ys {
                    let r = at(x, y), d = (x - wish.minX) * (x - wish.minX) + (y - wish.minY) * (y - wish.minY)
                    if d < near, inside(r), allowed(r), !others.contains(where: { overlap($0, r) }) { best = r; near = d }
                }
            }
            return best
        }
        let top = clampY(mixer.maxY - h), along = clampX(column?.minX ?? mixer.minX)
        let sides: [(wish: CGRect, side: (CGRect) -> Bool)] = [
            (at(mixer.maxX + gap, top), { $0.minX >= mixer.maxX + gap }),
            (at(mixer.minX - gap - w, top), { $0.maxX <= mixer.minX - gap }),
            (at(along, mixer.minY - gap - h), { $0.maxY <= mixer.minY - gap }),
            (at(along, mixer.maxY + gap), { $0.minY >= mixer.maxY + gap })]
        for s in sides { if let r = free(s.wish, s.side) { return r } }
        for (i, s) in sides.enumerated() where inside(s.wish) && s.side(s.wish) {     // every place taken: cascade
            let r = s.wish.offsetBy(dx: i == 1 ? -step : step, dy: -step)
            return inside(r) && s.side(r) ? r : s.wish
        }
        let y = clampY(mixer.maxY - step - h)                                          // no side holds it
        guard let c = column else { return at(clampX(mixer.maxX + gap + step), y) }
        let right = c.maxX + gap, left = c.minX - gap - w
        let x: CGFloat
        if right + w <= screen.maxX { x = right }
        else if left >= screen.minX { x = left }
        else { x = screen.maxX - c.maxX >= c.minX - screen.minX ? screen.maxX - w : screen.minX }
        if let r = free(at(x, top), { !overlap($0, c) }) { return r }
        return at(clampX(x + (x >= c.minX ? step : -step)), y)
    }
}
/// v54: writing on a slot. Colours are sRGB 0...1; white where it reads 4.5 : 1 or more, else black (which then reads over 4.6)
enum SlotInk {
    static func over(_ top: [Double], _ under: [Double], _ a: Double) -> [Double] { zip(top, under).map { $0 * a + $1 * (1 - a) } }
    static func luminance(_ c: [Double]) -> Double {
        let l = c.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    static func ratio(_ a: [Double], _ b: [Double]) -> Double {
        let x = luminance(a), y = luminance(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
    static func on(_ fill: [Double]) -> [Double] { ratio([1, 1, 1], fill) >= 4.5 ? [1, 1, 1] : [0, 0, 0] }
}
enum Put {
    /// a removed plugin goes back to its old place, or to the end when the chain has become shorter
    static func back<T>(_ x: T, at i: Int, in a: [T]) -> [T] { var b = a; b.insert(x, at: max(0, min(a.count, i))); return b }
}
/// one step of the bypass fade: how much of the plugin is heard after `frames` more samples
enum Fade {
    static func next(_ now: Float, to: Float, frames: Int, rate: Double) -> Float {
        let d = Float(Double(frames) / (rate * 0.02)); return to > now ? min(to, now + d) : max(to, now - d)      // 20 ms from end to end
    }
}

/// a click on the menu-bar icon
enum IconClick {
    enum Act { case show, hide }
    static func act(shown: Bool, minimized: Bool, here: Bool, active: Bool) -> Act { shown && !minimized && here && active ? .hide : .show }
}

/// the divider between the mixer and the plugin side
enum Split {
    static let handle: CGFloat = 11
    static let minMixer: CGFloat = 520          // the small header, MASTER and three strips
    static let minSide: CGFloat = 340           // a plugin's stripe with its snapshot line
    static let bar: CGFloat = 15                // the thick scrollers
    static let masterZone: CGFloat = 10 + 112 + 19
    static let stripMin: CGFloat = 112, stripMax: CGFloat = 220, stripGap: CGFloat = 6, stripTail: CGFloat = 10
    static func minWindow(sideOpen: Bool) -> CGFloat { sideOpen ? minMixer + handle + minSide : minMixer }
    /// what the mixer gets: his own width when there is room for it, else what keeps the plugin side usable. His number is not
    /// changed by this, so a window made wider again gives his width back.
    static func mixer(wish: CGFloat, window: CGFloat) -> CGFloat {
        let most = max(minMixer, window - handle - minSide)
        return min(most, max(minMixer, wish > 0 ? wish : (window * 0.4).rounded())).rounded()
    }
    static let slot: CGFloat = 18, slotGap: CGFloat = 2
    static let minFader: CGFloat = 120          // v60: the marks 6 dB apart still stand 10 pt from each other, so their figures do not touch
    static let stripRest: CGFloat = 220         // all of MASTER's strip but its rack and its fader (an app's is lower), with its margins
    /// v60: how high the strips are: the window's height, but never so low that the longest rack (its rows: slots, the empty one,
    /// UNDO, the In row) leaves a fader under minFader; then the area scrolls
    static func high(view: CGFloat, rows: Int, over: Bool) -> CGFloat {
        max(view, stripRest + (over ? bar + 4 : 0) + CGFloat(rows) * (slot + slotGap) - slotGap + minFader)
    }
    /// the mixer exactly as wide as MASTER and all strips need
    static func allStrips(_ n: Int) -> CGFloat { max(minMixer, masterZone + stripsWidth(n, each: stripMin)) }
    static func stripsWidth(_ n: Int, each w: CGFloat) -> CGFloat { CGFloat(n) * w + CGFloat(max(0, n - 1)) * stripGap + stripTail }
    /// each strip's width in a mixer this wide, and whether they run over (then the thick scroller shows)
    static func strips(_ n: Int, mixer: CGFloat) -> (each: CGFloat, over: Bool) {
        let k = max(1, n), room = mixer - masterZone
        let w = max(stripMin, min(stripMax, ((room - stripTail - CGFloat(k - 1) * stripGap) / CGFloat(k)).rounded(.down)))
        return (w, stripsWidth(k, each: w) > room + 0.5)
    }
}

/// where the plugin blocks lie, one under another
enum RackMath {
    struct Item { var open: Bool; var size: CGSize }                       // size: the plugin's own interface
    struct Spot: Equatable { var y: CGFloat; var height: CGFloat; var stripe: CGFloat; var pane: CGFloat; var hbar: Bool }
    static let gap: CGFloat = 6, edge: CGFloat = 1, foot: CGFloat = 5      // between blocks; the card's line; under an interface
    static func compact(_ width: CGFloat) -> Bool { width < 500 }
    static func stripe(_ width: CGFloat) -> CGFloat { compact(width) ? 66 : 36 }
    static func place(_ items: [Item], width: CGFloat, view: CGFloat) -> (spots: [Spot], total: CGFloat, width: CGFloat, vbar: Bool) {
        func run(_ w: CGFloat) -> ([Spot], CGFloat) {
            var y: CGFloat = 0, out: [Spot] = []
            for i in items {
                let s = stripe(w), over = i.open && i.size.width > w - 2 * edge + 0.5
                let pane = i.open ? i.size.height + (over ? Split.bar : 0) : 0
                let h = s + (i.open ? pane + foot : 0)
                out.append(Spot(y: y, height: h, stripe: s, pane: pane, hbar: over)); y += h + gap
            }
            return (out, max(0, y - gap))
        }
        let a = run(width)
        if a.1 <= view + 0.5 { return (a.0, a.1, width, false) }
        let w = width - Split.bar - 4, b = run(w)
        return (b.0, b.1, w, true)
    }
    /// the scroll position that shows a block: as little movement as possible, its stripe first when it is taller than the view
    static func reveal(_ s: Spot, at y: CGFloat, view: CGFloat, total: CGFloat) -> CGFloat {
        var t = y
        if s.y < y || s.height > view { t = s.y } else if s.y + s.height > y + view { t = s.y + s.height - view }
        return max(0, min(max(0, total - view), t))
    }
}

/// a thick scroller's knob: where it lies, and what a click in the track means (the knob's middle goes there)
enum Bar {
    static func knob(track: CGFloat, part: CGFloat, value: CGFloat) -> (at: CGFloat, long: CGFloat) {
        let l = min(track, max(36, track * max(0, min(1, part))))
        return ((track - l) * max(0, min(1, value)), l)
    }
    static func value(at p: CGFloat, grab: CGFloat, track: CGFloat, long: CGFloat) -> CGFloat {
        track - long <= 0.5 ? 0 : max(0, min(1, (p - grab) / (track - long)))
    }
}

// ---------------------------------------------------------------- v51: sample rates (Marko, 16.12.2026)
// "It needs to have a choice of sample rate for input and output." The sums behind the rate menus, the labels, the choice
// between the direct path and the converting path, the lock-free ring and the slow drift controller. No device, no sound.

enum Rates {
    /// the usual rates a menu offers (32 kHz is there for the ADAM D3V, which takes 32 / 44.1 / 48 only)
    static let standard: [Double] = [32000, 44100, 48000, 88200, 96000, 176400, 192000]
    /// kAudioDevicePropertyAvailableNominalSampleRates comes as ranges (min, max); only the usual rates inside a range are offered
    static func expand(_ ranges: [(Double, Double)]) -> [Double] {
        standard.filter { s in ranges.contains { s >= $0.0 - 0.5 && s <= $0.1 + 0.5 } }
    }
    /// 48000 -> "48 kHz", 44100 -> "44.1 kHz"
    static func label(_ r: Double) -> String {
        guard r > 0 else { return "? kHz" }
        let k = r / 1000
        if abs(k - k.rounded()) < 0.0005 { return "\(Int(k.rounded())) kHz" }
        return String(format: "%.1f kHz", k)
    }
    /// the small line on a channel: "96 kHz → 48 kHz" when the two differ, "48 kHz" when they are the same
    static func strip(inRate: Double, outRate: Double) -> String {
        abs(inRate - outRate) < 0.5 ? label(outRate) : label(inRate) + " → " + label(outRate)
    }
    /// the direct path (today's, no added delay) when both sides are the same device or run at the same rate; else converting
    static func direct(inRate: Double, outRate: Double, inUID: String, outUID: String) -> Bool {
        inUID == outUID || abs(inRate - outRate) < 0.5
    }
    /// "converting, 24 ms", or nothing for the direct path
    static func delayText(converting: Bool, ms: Double) -> String { converting ? "converting, \(Int(ms.rounded())) ms" : "" }
    /// "also used by Chrome" / "also used by Chrome and Live" / "also used by Chrome, Live and 2 more"
    static func alsoUsed(_ names: [String]) -> String {
        var seen = Set<String>(); let n = names.filter { !$0.isEmpty && seen.insert($0).inserted }
        switch n.count {
        case 0: return ""
        case 1: return "also used by \(n[0])"
        case 2: return "also used by \(n[0]) and \(n[1])"
        case 3: return "also used by \(n[0]), \(n[1]) and \(n[2])"
        default: return "also used by \(n[0]), \(n[1]) and \(n.count - 2) more"
        }
    }
    /// The device an application really plays into, from what CoreAudio says about its process objects: one entry per object
    /// (running = it is outputting now; uids = the output devices it lists). Our own aggregates are ignored. The objects that run win,
    /// and among several devices the Mac's default is the LAST choice (Live on BlackHole while the default stays the speakers = BlackHole).
    /// nil = nothing was said (an app that is only silent lists nothing): the caller keeps the last answer or takes the default.
    static func playsInto(_ procs: [(running: Bool, uids: [String])], defaultUID: String) -> String? {
        let clean = procs.map { (running: $0.running, uids: $0.uids.filter { !$0.isEmpty && !$0.hasPrefix("mantra.appmixer.") }) }
        let pool = clean.contains { $0.running && !$0.uids.isEmpty } ? clean.filter { $0.running } : clean
        var all: [String] = []
        for p in pool { for u in p.uids where !all.contains(u) { all.append(u) } }
        if all.isEmpty { return nil }
        return all.first { $0 != defaultUID } ?? defaultUID
    }
    /// the device whose clock the channel's tap runs on: the speakers on the direct path, the device the app plays into when converting
    static func clock(direct: Bool, inUID: String, outUID: String) -> String { direct ? outUID : inUID }
    /// the rebuild test of a channel: the path (direct or converting), the clock device and both rates decide, nothing else
    static func rebuild(builtDirect: Bool, builtIn: String, builtInRate: Double, builtOutRate: Double,
                        nowDirect: Bool, nowIn: String, nowInRate: Double, nowOutRate: Double) -> Bool {
        if builtDirect != nowDirect { return true }
        if !nowDirect && builtIn != nowIn { return true }
        return abs(builtInRate - nowInRate) >= 0.5 || abs(builtOutRate - nowOutRate) >= 0.5
    }
    /// a refused change, in one plain line
    static func refused(_ device: String, want: Double, now: Double) -> String { "\(device) would not switch to \(label(want)); it runs at \(label(now))." }
    /// the delay of the converting path: what waits in the ring, plus a block on each side and the converter's own lead
    static func delayMs(fillFrames: Double, inRate: Double, inBlock: Double, outBlock: Double, outRate: Double, converterLead: Double = 64) -> Double {
        guard inRate > 0, outRate > 0 else { return 0 }
        return (fillFrames / inRate + inBlock / inRate + outBlock / outRate + converterLead / outRate) * 1000
    }
}

/// A lock-free ring of stereo frames, one writer thread and one reader thread. The two positions only ever grow; each is written
/// by one side only, and a barrier sits between the data and the position that publishes it. Nothing is allocated after init.
final class FrameRing {
    let cap: Int
    let data: UnsafeMutablePointer<Float>
    private let pos: UnsafeMutablePointer<Int>          // [0] frames written, [8] frames read (apart, so two cores do not share a line)
    init(capacity: Int) {
        cap = max(64, capacity)
        data = .allocate(capacity: cap * 2); data.initialize(repeating: 0, count: cap * 2)
        pos = .allocate(capacity: 16); pos.initialize(repeating: 0, count: 16)
    }
    deinit { data.deallocate(); pos.deallocate() }
    var fill: Int { pos[0] - pos[8] }
    var written: Int { pos[0] }                         // v92: read by the writer
    var taken: Int { pos[8] }                           // v92: read by the reader
    /// writer: as many frames as fit; the rest is NOT written (the caller counts it as an overrun)
    @discardableResult func write(_ src: UnsafePointer<Float>, frames: Int) -> Int {
        let w = pos[0], r = pos[8]
        let n = max(0, min(frames, cap - (w - r)))
        var i = 0
        while i < n { let k = (w + i) % cap; data[k * 2] = src[i * 2]; data[k * 2 + 1] = src[i * 2 + 1]; i += 1 }
        OSMemoryBarrier(); pos[0] = w + n
        return n
    }
    /// reader: up to `frames` frames
    @discardableResult func read(_ dst: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        OSMemoryBarrier()
        let w = pos[0], r = pos[8]
        let n = max(0, min(frames, w - r))
        var i = 0
        while i < n { let k = (r + i) % cap; dst[i * 2] = data[k * 2]; dst[i * 2 + 1] = data[k * 2 + 1]; i += 1 }
        OSMemoryBarrier(); pos[8] = r + n
        return n
    }
    /// reader side only, at a rebuild: throw away what is in it
    func clear() { pos[8] = pos[0] }
}

/// The two clocks drift (a device's "48000" is never quite 48000). The ring's fill tells which one is ahead; this is a slow PI
/// controller that answers with a tiny change of the conversion ratio, never with a dropped or doubled sample. Its answer moves at
/// most `slew` (under 100 ppm) per update and never leaves ±`maxAdj` (200 ppm). ratio = nominal × (1 + adj): more than 1 = take in faster.
struct DriftPI {
    var kp = 0.05, ki = 0.001
    var slew = 90e-6, maxAdj = 200e-6        // the micro-resampler takes a step within 1 ± 200 ppm (a crystal is off by 100 at most)
    private(set) var integ = 0.0, adj = 0.0
    /// fill and target in frames of the input rate; dt in seconds since the last update
    mutating func update(fill: Double, target: Double, rate: Double, dt: Double) -> Double {
        guard rate > 0, dt > 0 else { return adj }
        let err = (fill - target) / rate
        integ += err * dt
        let lim = maxAdj / ki
        integ = max(-lim, min(lim, integ))
        let want = max(-maxAdj, min(maxAdj, kp * err + ki * integ))
        adj += max(-slew, min(slew, want - adj))
        return adj
    }
    mutating func reset() { integ = 0; adj = 0 }
}

/// What the output does when the ring runs dry: silence with a short fade, wait until the ring is filled again, a short fade in.
/// `play` says whether a block of `need` input frames may be taken now; `count` is how often it ran dry.
struct Underrun {
    static let fade = 64
    private(set) var waiting = true       // at the start the ring first fills to its target
    private(set) var count = 0
    private(set) var fadeIn = false
    mutating func play(fill: Int, need: Int, target: Int) -> Bool {
        if waiting {
            if fill >= max(target, need + 64) { waiting = false; fadeIn = true } else { return false }
        }
        return true
    }
    /// the converter gave `got` of the `want` frames: fade out what is there, zero the rest, wait for a refill
    mutating func ranDry() { if !waiting { count += 1; waiting = true } }
    /// stereo interleaved block of `want` frames of which `got` are real
    mutating func shape(_ out: UnsafeMutablePointer<Float>, got: Int, want: Int) {
        if fadeIn && got > 0 {
            let n = min(Self.fade, got)
            for i in 0..<n { let g = Float(i + 1) / Float(n + 1); out[i * 2] *= g; out[i * 2 + 1] *= g }
            fadeIn = false
        }
        if got < want {
            let n = min(Self.fade, got)
            for i in 0..<n { let g = Float(n - i) / Float(n + 1); let j = got - n + i; out[j * 2] *= g; out[j * 2 + 1] *= g }
            for i in got..<want { out[i * 2] = 0; out[i * 2 + 1] = 0 }
        }
    }
}

// ---------------------------------------------------------------- v52: the rate a rack runs at (Marko, 17.12.2026)
// Bluetooth: the FiiO BTR5 drops to 16 kHz when its microphone side is in use (a call in Firefox); the channel's tap then runs at
// 16 kHz and a plugin that only takes 44.1 to 96 kHz (Waves Abbey Road Studio 3: auval "AU Doesn't support 22050 sample rate")
// refused its format with -10868. The rack now runs at a rate every plugin takes and converts in and out around it.
enum RackRate {
    /// the rates a rack may fall back to, when a plugin refuses the channel's own
    static let fallbacks: [Double] = [44100, 48000, 88200, 96000]
    /// the order to try: the channel's own rate first, then the fallbacks, a whole multiple (or division) of it first, then the nearest
    static func candidates(_ strip: Double) -> [Double] {
        guard strip > 0 else { return [48000] }
        func whole(_ r: Double) -> Bool { let q = max(r, strip) / min(r, strip); return abs(q - q.rounded()) < 1e-9 }
        let rest = fallbacks.filter { abs($0 - strip) >= 0.5 }.sorted { a, b in
            let wa = whole(a), wb = whole(b)
            if wa != wb { return wa }
            let da = abs(log2(a / strip)), db = abs(log2(b / strip))
            return da != db ? da < db : a > b
        }
        return [strip] + rest
    }
    /// the first rate every plugin takes; nil = none (the rack then runs at the channel's rate without the refusing plugins)
    static func choose(_ strip: Double, takes: (Double) -> Bool) -> Double? { candidates(strip).first(where: takes) }
    /// frames the rack makes for a block of `n` channel frames after `done` channel frames: exact over time, never drifting
    static func frames(done: Int, n: Int, from: Double, to: Double) -> Int {
        guard from > 0, to > 0, n > 0 else { return 0 }
        if abs(from - to) < 0.5 { return n }
        let a = (Double(done) * to / from).rounded(.down), b = (Double(done + n) * to / from).rounded(.down)
        return Int(b - a)
    }
    /// the channel's line about a rack that converts: "rack at 48 kHz"
    static func note(strip: Double, rack: Double) -> String { abs(strip - rack) < 0.5 ? "" : "rack at " + Rates.label(rack) }
}

/// v52: the MASTER rack. The apps play on their own taps; while MASTER has plugins, every channel that plays straight (no conversion)
/// on the Mac's default output hands its sound, after its fader, to one bus on that output; the bus sums, runs MASTER's rack, plays.
enum MasterRoute {
    static func feeds(rackOn: Bool, busRunning: Bool, tapped: Bool, direct: Bool, out: String, busUID: String) -> Bool {
        rackOn && busRunning && tapped && direct && !busUID.isEmpty && out == busUID
    }
    /// the reader of one channel's ring: how many frames to take now (fill = what is in it, need = the block); prime = wait until
    /// two blocks are in before playing; more than `most` in it: the extra is dropped (the delay stays bounded)
    static func take(fill: Int, need: Int, playing: Bool, most: Int) -> (take: Int, drop: Int, playing: Bool) {
        if !playing { return fill >= 2 * need ? (need, max(0, fill - need - most), true) : (0, 0, false) }
        if fill < need { return (fill, 0, false) }
        return (need, max(0, fill - need - most), true)
    }
}
