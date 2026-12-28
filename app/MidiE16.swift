// MidiE16.swift (v105, AAM-MM10): the OXI E16 in the MIDI map. While the mixer holds the E16 (kits/e16-badge: a click on the badge), a turn or a push
// that is mapped does its mapping and nothing else; one that is not mapped keeps its fixed job (E16.swift: MASTER, the strips). S1's decision,
// 28.12.2026: a mapping wins over the fixed job. Held by another app: E16.swift hears nothing, so nothing is moved or learnt here either.
// A turn takes a fader, duck depth or a parameter, always in steps (the E16 has no places); a push takes a button. Turn and push of one knob are
// mapped apart. Shift stays Shift: with it held a step is a fifth, as in the fixed job.
import SwiftUI

extension MidiMap {
    static func e16(knob n: Int, push: Bool) -> MidiKey { MidiKey(channel: 0, number: n, note: push, e16: true) }
    /// a message from the E16, on the main thread; true = it was for the map, the fixed job must not run
    func heardE16(_ b: [UInt8], fine: Bool) -> Bool {
        let kind = b[0] & 0xF0, turn = kind == 0xB0, n = Int(b[1]) + (turn ? 0 : 1)
        guard turn || kind == 0x90 || kind == 0x80, (1...16).contains(n) else { return false }      // Shift is note 16: not a knob
        let k = MidiMap.e16(knob: n, push: !turn), steps = turn ? E16Message.step(b[2]) : 0, down = kind == 0x90 && b[2] > 0
        if down || steps != 0 { heard(k, value: Int(b[2]), from: "OXI E16") }
        if mode {
            if down || steps != 0, let id = selected, MidiMap.isButton(id) == k.note { set(id, k) }
            return true
        }
        let ids = map.filter { $0.value == k }.map(\.key)
        for id in ids { if turn { step(id, steps, fine: fine) } else if down { flip(id) } }
        return !ids.isEmpty
    }
    /// what the E16 shows on its mapped knobs (0-based): the first control of each, its strip's colour, where it stands from Min to Max
    var onE16: [(knob: Int, label: String, colour: String, grey: Bool, amount: Double)] {
        Dictionary(grouping: map.filter { $0.value.e16 && !$0.value.note }, by: \.value.number).map { n, all in
            let id = all.map(\.key).min()!, s = MidiMap.globals.contains(id) ? Master.id : MidiMap.strip(id)
            guard let at = place(id) else { return (n - 1, "", s, true, 0) }                          // its app or plug-in is not here now
            let fader = MidiMap.isFader(id), grey = fader && (s == Master.id ? Master.shared.mute : MidiMap.owner(id)?.mute == true)
            let name = !fader ? MidiMap.title(id) : s == Master.id ? "MSTR" : MidiMap.name(id)
            return (n - 1, String(name.replacingOccurrences(of: " ", with: "").prefix(4)), s, grey, Double(at) / 127)
        }
    }
}
