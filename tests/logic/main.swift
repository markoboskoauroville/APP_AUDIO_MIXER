// The sums of app/Logic.swift, run by the workflow before the build.
import Foundation
import CoreGraphics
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
print(bad == 0 ? "all passed" : "\(bad) FAILED"); exit(bad == 0 ? 0 : 1)
