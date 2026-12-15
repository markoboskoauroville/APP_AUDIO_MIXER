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
