// Relative.swift (v104, AAM-MM9): endless encoders that send steps, not places. Live's "Relative" map modes, chosen per mapping. The values are
// Live's own table (Ableton Reference Manual 8, "Mapping to Relative MIDI Controllers", downloads.ableton.com/manuals/82/ableton_live_manual_es.pdf;
// Live 12 names the same four, its manual gives no numbers):
//   Signed Bit    up 001 - 064   down 065 - 127          Bin Offset   up 065 - 127   down 063 - 001
//   Signed Bit 2  up 065 - 127   down 001 - 064          2's Comp.    up 001 - 064   down 127 - 065
// Live also lists a "lin." form of each; no manual says what it does with the values, so it is not built.
// One step = 1/127 of the way from Min to Max; duck depth 1 dB; a list or switch parameter 1. A bigger value = that many steps (an encoder's own
// acceleration). Takeover is for absolute knobs only. A button has no kind.
import SwiftUI

enum CCKind: String, CaseIterable {
    case absolute, signed, signed2, binoffset, twos
    var title: String { switch self { case .absolute: return "Absolute"; case .signed: return "Signed Bit"; case .signed2: return "Signed Bit 2"; case .binoffset: return "Bin Offset"; case .twos: return "2's Comp." } }
    /// the steps a value means: + up, - down, 0 nothing
    func steps(_ v: Int) -> Int {
        switch self {
        case .absolute: return 0
        case .signed: return v <= 64 ? v : -(v - 64)
        case .signed2: return v >= 65 ? v - 64 : -v
        case .binoffset: return v == 0 ? 0 : v - 64                 // the table starts at 001
        case .twos: return v <= 64 ? v : v - 128
        }
    }
}

extension MidiMap {
    /// a mapping that can have a kind: a CC on a fader, duck depth or a parameter (the E16's own steps are known, v105)
    func takesKind(_ id: String) -> Bool { map[id].map { !$0.note && !$0.e16 } == true && !MidiMap.isButton(id) }
    func kind(_ id: String) -> CCKind { kinds[id] ?? .absolute }
    /// whose kind the list's row shows and changes: the chosen control, or the chosen rows
    var kindTargets: [String] { (rows.isEmpty ? selected.map { [$0] } ?? [] : order.filter(rows.contains)).filter(takesKind) }
    /// an encoder's message: the control goes that many steps from where it stands (a fader on its way: from where it is going)
    /// fine = a fifth of a step, where the control has places between the steps
    func step(_ id: String, _ n: Int, fine: Bool = false) {
        let m = Mixer.shared
        guard n != 0 else { return }
        if id == MidiMap.duckDepth { m.setDuckDepth(max(-60, min(-3, m.duckDepth.rounded() + Float(n)))); return }
        if MidiMap.isParam(id), let x = param(id), x.p.whole {
            let r = ranges[id] ?? [x.p.min, x.p.max]
            let to = PlugParam.value(x.u.unit, x.p.id).rounded() + Float(r[0] <= r[1] ? n : -n)
            x.p.set(x.u.unit, max(min(r[0], r[1]), min(max(r[0], r[1]), to))); MidiMap.owner(id).map(keepRack); return
        }
        if let now = place(id) { move(id, to: max(0, min(127, now + Float(n) * (fine ? 0.2 : 1)))) }
    }
}

/// the list's row under Takeover
struct KindChoice: View {
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        let ids = mm.kindTargets, shared = Set(ids.map(mm.kind))
        HStack(spacing: 4) {
            Text("Mode").font(.system(size: 11, weight: .semibold)).foregroundStyle(K.dim).padding(.trailing, 4)
            ForEach(CCKind.allCases, id: \.self) { k in
                let on = shared == [k]
                Button { mm.choose(kind: k, ids) } label: {
                    Text(k.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? Color.black : K.dim).fixedSize()
                        .padding(.horizontal, 8).frame(height: 18).background(on ? midiOn : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().disabled(ids.isEmpty)
                    .help(ids.isEmpty ? "Choose a mapped knob's control or row first" : k == .absolute ? "The knob sends where it stands" : "Relative (\(k.title)): an endless encoder sends steps")
                    .accessibilityLabel("Mode: \(k.title)").accessibilityIdentifier("midi-kind." + k.rawValue).accessibilityValue(on ? "chosen" : "")
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8).frame(height: 26).opacity(ids.isEmpty ? 0.4 : 1)
    }
}
