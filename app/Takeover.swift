// Takeover.swift (v103, AAM-MM8): what an absolute knob does when it does not stand where its control stands. One choice for all mappings, as
// Live's "Takeover Mode": None = the control goes to the knob at once; Pick-up = nothing moves until the knob reaches or passes the control;
// Value Scaling = the control moves the knob's way, by its share of the room left, so both meet at the end at the latest, without a jump.
// A control moved by something else (mouse, API, E16, a snapshot) has to be taken over again. Buttons have no takeover.
// Built from Live's own words for the three modes; Live's numbers were not measured on screen (docs/FACTS_MM0.md, 4.1).
import SwiftUI

enum Takeover: String, CaseIterable {
    case none, pickup, scaling
    var title: String { self == .none ? "None" : self == .pickup ? "Pick-up" : "Value Scaling" }
    var help: String {
        switch self {
        case .none: return "A knob's first turn takes the control to where the knob is"
        case .pickup: return "Nothing moves until the knob reaches the control's value"
        case .scaling: return "The control moves with the knob, scaled, until both meet: no jump"
        }
    }
    /// all on the knob's way, 0 ... 127: the knob now and before (nil = not heard yet), the control now; to = nil: nothing moves
    func next(knob v: Float, before p: Float?, at t: Float, met: Bool) -> (to: Float?, met: Bool) {
        if self == .none || met || abs(v - t) <= 1 { return (v, true) }
        guard let p else { return (nil, false) }
        if self == .pickup { return (p - t) * (v - t) <= 0 ? (v, true) : (nil, false) }
        if v == p { return (nil, false) }
        let x = v > p ? t + (v - p) * (127 - t) / (127 - p) : t - (p - v) * t / p      // v > p: p < 127; v < p: p > 0
        return (x, abs(x - v) <= 1)
    }
}

/// what a mapping's last turn left behind: the control's place as read back, the place meant (a whole dB or a switch rounds it), met or not
struct TakeoverHold { let left: Float, at: Float, met: Bool }

extension MidiMap {
    /// where a control stands on the knob's way, 0 ... 127 from its Min to its Max; nil = no such place (not there now, or Min = Max)
    func place(_ id: String) -> Float? {
        let m = Mixer.shared
        func part(_ x: Float, _ a: Float, _ b: Float) -> Float? { a == b ? nil : max(0, min(127, (x - a) / (b - a) * 127)) }
        if id == MidiMap.duckDepth { return part(m.duckDepth, -60, -3) }
        if MidiMap.isParam(id) { return param(id).flatMap { x in x.p.place(x.u.unit, ranges[id] ?? [x.p.min, x.p.max]) } }
        guard let r = range(id) else { return nil }
        let db: Float
        if id == Master.id { db = m.masterTarget() } else if let s = m.strips.first(where: { $0.id == id }) { db = m.glideTarget(s) } else { return nil }
        return part(Float(Fader.pos(db)), Float(Fader.pos(r[0])), Float(Fader.pos(r[1])))
    }
    /// an absolute knob or fader of a controller moves one mapping: by the takeover mode, then the control's own way
    func turn(_ id: String, knob v: Int, before p: Int?) {
        var to = Float(v), met = true
        if takeover != .none, let now = place(id) {
            let h = holds[id].flatMap { abs(now - $0.left) <= 3 ? $0 : nil }          // further off: something else moved it
            let n = takeover.next(knob: to, before: p.map(Float.init), at: h?.at ?? now, met: h?.met ?? false)
            guard let x = n.to else { holds[id] = nil; return }
            to = x; met = n.met
        }
        move(id, to: to)
        holds[id] = takeover == .none ? nil : place(id).map { TakeoverHold(left: $0, at: to, met: met) }
    }
    func move(_ id: String, to v: Float) {
        let m = Mixer.shared
        if id == MidiMap.duckDepth { m.setDuckDepth((-60 + v / 127 * 57).rounded()); return }      // v100: the stepper's way
        if MidiMap.isParam(id) { if let x = param(id) { x.p.turn(x.u.unit, to: v, ranges[id] ?? [x.p.min, x.p.max]); MidiMap.owner(id).map(keepRack) }; return }      // v101
        guard let r = range(id) else { return }
        let lo = Fader.pos(r[0]), db = Fader.val(lo + CGFloat(v) / 127 * (Fader.pos(r[1]) - lo))
        if id == Master.id { m.glideMaster(to: db) } else if let s = m.strips.first(where: { $0.id == id }) { m.glide(s, to: db, quick: true) }
    }
}

/// the list's row under its title
struct TakeoverChoice: View {
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        HStack(spacing: 4) {
            Text("Takeover").font(.system(size: 11, weight: .semibold)).foregroundStyle(K.dim).padding(.trailing, 4)
            ForEach(Takeover.allCases, id: \.self) { t in
                let on = mm.takeover == t
                Button { mm.choose(takeover: t) } label: {
                    Text(t.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? Color.black : K.dim)
                        .padding(.horizontal, 8).frame(height: 18).background(on ? midiOn : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 3)).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().help(t.help).accessibilityLabel("Takeover: \(t.title)").accessibilityIdentifier("midi-takeover." + t.rawValue).accessibilityValue(on ? "chosen" : "")
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 8).frame(height: 26)
    }
}
