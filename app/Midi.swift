// Midi.swift (v95, AAM-MM1): the MIDI button and its map mode, as in Ableton Live.
// Marko, 28.12.2026: "I press one button which has MIDI on the button, same as Ableton Live. then everything which can be mapped is
// highlighted. Then I click on that icon, it gets a kind of outline so we know we are controlling it. I ... turn the knob on my
// controller, and it gets memorized."
// This slice: the strips' faders and MASTER's, moved by a Control Change (absolute, 0 ... 127 over the fader's whole way). A mapping
// belongs to the strip's id (the app), so it waits for an app that is not there. As in Live, one knob may move several faders, and the
// chosen control stays chosen: the next knob replaces the one before. In map mode the knobs only map, nothing moves.
// The OXI E16 is not listened to here: it has one owner (MANTRA_MANIFEST modules/e16-one-owner.md); while that is the mixer, its knobs come from E16.swift.
// v96 (AAM-MM2): the name tiles (the mutes) map too, to a note or a CC button: one flip per press (a note on; a CC above 0 after 0), the
// release does nothing. A fader takes a CC only. A mute's control is "<strip id>.mute".
// v97 (AAM-MM3): the rack's In ("<strip id>.rack"), its PRE/POST (".place") and a plug-in's own switch (".fx.<n>", the plug-in's place in the rack
// from 0, as POST /fx counts: moved plug-ins leave the mapping at its place) map the same way; a press is what a click on the button is.
// v98 (AAM-MM4): the list of mappings, its chosen rows and the line that says what to do: MidiList.swift.
// v99 (AAM-MM5): a fader's mapping has a Min and a Max, typed in the list, as in Live: 0 ... 127 go from Min to Max along the fader's own way; Min
// above Max turns it round (Invert Range). They stay when another knob takes the fader, and leave with the mapping.
// v100 (AAM-MM6): what has no twin in Live: "reset" (RESET), "duck" (Test duck, under the gear: in map mode its entry there chooses it), "duckdepth"
// (a CC knob, -60 ... -3 dB) and a plug-in's snapshots: "<strip id>.fx.<n>.snapshot" takes one, ".snapshot.<name>" recalls it.
// v101 (AAM-MM7): a plug-in's parameter, "<strip id>.fx.<n>.<parameter id>": MidiParams.swift. It takes a CC only.
// v102 (AAM-MM7b): Min and Max for a parameter's mapping too, in its own unit.
// v103 (AAM-MM8): takeover mode None, Pick-up, Value Scaling for absolute knobs: Takeover.swift.
// v104 (AAM-MM9): Live's relative kinds for endless encoders, chosen per mapping: Relative.swift.
// v105 (AAM-MM10): the E16's knobs and pushes map too: MidiE16.swift.
// v109 (AAM-FC1): a mapped fader's number stands higher, over the fader's top edge: it covers no mark of the scale.
// Every source is listened to; the reading of the packets is MANTRA_MIDI_MODULES MidiKeysEngine's.
import SwiftUI
import AppKit
import CoreMIDI

/// channel 1 ... 16; number = the CC's or the note's; v105: e16 = a knob of the OXI E16, 1 ... 16 (note = its push), without a channel
struct MidiKey: Hashable {
    let channel: Int, number: Int
    var note = false, e16 = false
    var noteName: String { ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"][number % 12] + String(number / 12 - 2) }   // as Live: 60 = C3
    var text: String { e16 ? "E16/\(note ? "P" : "")\(number)" : "\(channel)/\(note ? noteName : String(number))" }
    var words: String { e16 ? "E16, \(note ? "push of " : "")knob \(number)" : "Channel \(channel), \(note ? "note " + noteName : "CC \(number)")" }
    var control: String { e16 ? (note ? "Push " : "Knob ") + String(number) : note ? "Note " + noteName : "CC \(number)" }
    var json: [String: Any] { e16 ? ["e16": number, "push": note] : ["channel": channel, note ? "note" : "cc": number] }
    var stored: [Int] { e16 ? [channel, number, note ? 1 : 0, 1] : note ? [channel, number, 1] : [channel, number] }
}

final class MidiMap: ObservableObject {
    static let shared = MidiMap()
    @Published private(set) var mode = false
    @Published private(set) var selected: String?
    @Published private(set) var map: [String: MidiKey] = [:]
    @Published private(set) var ranges: [String: [Float]] = [:]   // v99: [Min, Max] of a fader's (dB) or a parameter's (its unit) mapping; not there = its whole way
    private(set) var plugs: [String: String] = [:]            // v101: which plug-in a parameter's mapping was made for
    @Published private(set) var rows: Set<String> = []       // v98: the chosen rows of the list; never together with a chosen control
    @Published private(set) var sortBy = MidiColumn.control
    @Published private(set) var sortUp = true
    private var anchor: String?                              // Shift chooses from here
    @Published private(set) var takeover = Takeover(rawValue: UserDefaults.standard.string(forKey: MidiMap.keptTake) ?? "") ?? .none   // v103
    @Published private(set) var kinds: [String: CCKind] = [:]   // v104: not there = Absolute
    var holds: [String: TakeoverHold] = [:]                  // v103: what each mapping's last turn left
    var grown: (before: NSRect, after: NSRect)?
    private(set) var sources: [String] = [], last: [String: Any] = [:]
    private var values: [MidiKey: Int] = [:]                  // a CC button is pressed when its value leaves 0
    private static let kept = "midi.map", keptRange = "midi.range", keptPlug = "midi.plug", keptTake = "midi.takeover", keptKind = "midi.kind"
    private var client = MIDIClientRef(0), port = MIDIPortRef(0), open: [MIDIEndpointRef] = [], heard: [String] = [], monitor: Any?

    func start() {
        for (id, v) in UserDefaults.standard.dictionary(forKey: MidiMap.kept) as? [String: [Int]] ?? [:] where (2...4).contains(v.count) { map[id] = MidiKey(channel: v[0], number: v[1], note: v.count == 3 || (v.count == 4 && v[2] == 1), e16: v.count == 4) }
        for (id, v) in UserDefaults.standard.dictionary(forKey: MidiMap.keptRange) as? [String: [NSNumber]] ?? [:] where v.count == 2 && map[id] != nil { ranges[id] = v.map(\.floatValue) }
        for (id, v) in UserDefaults.standard.dictionary(forKey: MidiMap.keptKind) as? [String: String] ?? [:] where map[id] != nil { kinds[id] = CCKind(rawValue: v) }
        plugs = (UserDefaults.standard.dictionary(forKey: MidiMap.keptPlug) as? [String: String] ?? [:]).filter { map[$0.key] != nil }
        MIDIClientCreateWithBlock("\(APP_NAME): MIDI map" as CFString, &client) { [weak self] n in
            if n.pointee.messageID == .msgSetupChanged { DispatchQueue.main.async { self?.connect() } }
        }
        MIDIInputPortCreateWithProtocol(client, "map in" as CFString, ._1_0, &port) { [weak self] list, ref in
            let from = Int(bitPattern: ref) - 1
            var got: [UInt32] = []
            for p in list.unsafeSequence() {
                let n = Int(p.pointee.wordCount)
                withUnsafeBytes(of: p.pointee.words) { raw in
                    let w = raw.bindMemory(to: UInt32.self); var i = 0
                    while i < min(n, w.count) {
                        let kind = (w[i] >> 20) & 0xF
                        if w[i] >> 28 == 2, kind == 0xB || (kind == 0x9 && w[i] & 0x7F > 0) { got.append(w[i]) }      // a note on with velocity 0 is a release
                        i += [1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4][Int(w[i] >> 28)]
                    }
                }
            }
            if !got.isEmpty { DispatchQueue.main.async { for w in got { self?.arrived(from, w) } } }
        }
        connect()
        // Delete on the chosen control takes its mapping away
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.mode, e.keyCode == 51 || e.keyCode == 117, e.window === Shell.shared.window, !(e.window?.firstResponder is NSTextView) else { return e }
            if !self.rows.isEmpty { self.removeRows() } else if let id = self.selected { self.unmap(id) } else { return e }
            return nil
        }
    }
    /// the bench hears only the tests' own sources, so his controllers do not reach it; and the mixer never hears a test
    private static func wanted(_ n: String) -> Bool { n.hasPrefix("AAM test") == Bench.on && !n.contains("OXI E16") }
    /// macOS says "changed" for every client anywhere: connect again only when the sources are really others
    private func connect() {
        let now = (0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { MidiMap.wanted(E16Port.name($0)) }
        guard now != open else { return }
        for e in open { MIDIPortDisconnectSource(port, e) }
        open = now; sources = now.map(E16Port.name)
        // a place in `heard` is never used twice: a message still on its way keeps its right name
        for (e, n) in zip(now, sources) { heard.append(n); MIDIPortConnectSource(port, e, UnsafeMutableRawPointer(bitPattern: heard.count)) }
    }
    private func arrived(_ from: Int, _ w: UInt32) {
        let k = MidiKey(channel: Int((w >> 16) & 0xF) + 1, number: Int((w >> 8) & 0x7F), note: (w >> 20) & 0xF == 0x9), v = Int(w & 0x7F)
        heard(k, value: v, from: heard.indices.contains(from) ? heard[from] : "")
        let press = k.note || (v > 0 && values[k, default: 0] == 0), before = values[k]
        if !k.note { values[k] = v }
        if mode { if let id = selected, MidiMap.isButton(id) || !k.note { set(id, k) }; return }
        let m = Mixer.shared
        for (id, x) in map where x == k {
            if MidiMap.isButton(id) { if press { flip(id) }; continue }
            let kind = self.kind(id)
            if kind == .absolute { turn(id, knob: v, before: before) }      // v103: Takeover.swift
            else { step(id, kind.steps(v)) }                                // v104: Relative.swift
        }
    }
    func heard(_ k: MidiKey, value: Int, from: String) { last = k.json.merging(["source": from, "value": value]) { a, _ in a } }
    func flip(_ control: String) {
        let (id, part) = MidiMap.parts(control), ms = Master.shared, m = Mixer.shared
        if control == MidiMap.reset { m.resetAll(); return }
        if control == MidiMap.duck { m.testDuck(); return }
        if part == MidiMap.mute {
            if id == Master.id { if ms.canMute { ms.set(mute: !ms.mute) } }
            else if let s = m.strips.first(where: { $0.id == id }) { m.set(s, mute: !s.mute) }
            return
        }
        guard let s = id == Master.id ? m.masterRack : m.strips.first(where: { $0.id == id }) else { return }
        if part == MidiMap.rack { if !s.fx.isEmpty { m.setRackOff(s, !s.rackOff) } }          // an empty rack has nothing to switch, as its button
        else if part == MidiMap.place { m.setRackPost(s, !s.rackPost) }
        else if let p = MidiMap.plugin(part), s.fx.indices.contains(p.n) {
            let u = s.fx[p.n]
            if !p.snapshot { m.toggleBypass(s, u) } else if let name = p.name { m.recallPreset(u, name) } else { m.takeSnapshot(u) }
        }
    }
    static let mute = ".mute", rack = ".rack", place = ".place", fx = ".fx."
    static let reset = "reset", duck = "duck", duckDepth = "duckdepth", globals = [reset, duck, duckDepth], snapshot = ".snapshot"
    /// ".fx.<n>", ".fx.<n>.<parameter id>", ".fx.<n>.snapshot" or ".fx.<n>.snapshot.<name>"
    static func plugin(_ part: String) -> (n: Int, snapshot: Bool, name: String?, param: UInt32?)? {
        guard part.hasPrefix(fx) else { return nil }
        let rest = part.dropFirst(fx.count), digits = rest.prefix { $0.isNumber }, tail = rest.dropFirst(digits.count)
        guard let n = Int(digits), (0..<100).contains(n) else { return nil }
        if tail.isEmpty { return (n, false, nil, nil) }
        if tail == snapshot { return (n, true, nil, nil) }
        if let p = UInt32(tail.dropFirst()), tail.first == "." { return (n, false, nil, p) }
        return tail.hasPrefix(snapshot + ".") ? (n, true, String(tail.dropFirst(snapshot.count + 1)), nil) : nil
    }
    /// a control's id = the strip's id and what of it ("" = the fader); "reset", "duck", "duckdepth" belong to no strip
    static func parts(_ id: String) -> (strip: String, part: String) {
        // a snapshot first: its name may hold anything
        if let r = id.range(of: "\\.fx\\.[0-9]{1,2}\\.snapshot(?=\\.|$)", options: .regularExpression) { return (String(id[..<r.lowerBound]), String(id[r.lowerBound...])) }
        if let r = id.range(of: "\\.fx\\.[0-9]{1,2}\\.[0-9]{1,10}$", options: .regularExpression) { return (String(id[..<r.lowerBound]), String(id[r.lowerBound...])) }
        for p in [mute, rack, place] where id.hasSuffix(p) { return (String(id.dropLast(p.count)), p) }
        if let r = id.range(of: fx, options: .backwards), let n = Int(id[r.upperBound...]), (0..<100).contains(n) { return (String(id[..<r.lowerBound]), String(id[r.lowerBound...])) }
        return (id, "")
    }
    static func isButton(_ id: String) -> Bool { id == reset || id == duck || (!parts(id).part.isEmpty && !isParam(id)) }
    static func isFader(_ id: String) -> Bool { !isButton(id) && id != duckDepth && !isParam(id) }
    static func strip(_ id: String) -> String { parts(id).strip }
    static func what(_ id: String) -> String {
        if id == reset { return "RESET" }
        if id == duck { return "Test duck" }
        if id == duckDepth { return "duck depth" }
        let p = parts(id).part
        if let x = plugin(p), x.snapshot { return "plug-in \(x.n + 1) " + (x.name.map { "snapshot \($0)" } ?? "camera") }
        if let x = plugin(p), x.param != nil { return "plug-in \(x.n + 1) " + title(id) }
        return p == mute ? "mute" : p == rack ? "rack In" : p == place ? "rack PRE/POST" : p.isEmpty ? "fader" : "plug-in \((Int(p.dropFirst(fx.count)) ?? 0) + 1)"
    }
    func setMode(_ on: Bool) { endTyping(); selected = nil; choose([]); if mode != on { mode = on }; if on { Selection.shared.clear() }; ParamWatch.shared.sync() }
    func select(_ id: String?) { if mode { endTyping(); if id != nil { choose([]) }; if selected != id { selected = id } } }
    func set(_ id: String, _ k: MidiKey) {
        let kind = kindThere(id) ?? param(id)?.u.kind            // chosen and mapped now: the plug-in that stands there
        if let old = plugs[id], let kind, old != kind { ranges[id] = nil }      // v102: another plug-in's Min and Max mean nothing here
        if map[id] != k { holds[id] = nil; kinds[id] = nil; saveKinds() }      // another knob: its kind is not the old one's
        if map[id] != k || plugs[id] != kind { map[id] = k; plugs[id] = kind ?? plugs[id]; save() }
    }
    func choose(takeover t: Takeover) { if takeover != t { takeover = t; holds = [:]; UserDefaults.standard.set(t.rawValue, forKey: MidiMap.keptTake) } }
    func choose(kind k: CCKind, _ ids: [String]) {
        for id in ids where takesKind(id) { kinds[id] = k == .absolute ? nil : k; holds[id] = nil }
        saveKinds()
    }
    private func saveKinds() { UserDefaults.standard.set(kinds.mapValues(\.rawValue), forKey: MidiMap.keptKind) }
    func unmap(_ id: String) { unmap([id]) }
    func unmap(_ ids: Set<String>) {
        let left = map.filter { !ids.contains($0.key) }
        guard left.count != map.count else { return }
        map = left; rows = rows.filter { left[$0] != nil }; ranges = ranges.filter { left[$0.key] != nil }; plugs = plugs.filter { left[$0.key] != nil }; kinds = kinds.filter { left[$0.key] != nil }; save()
    }
    func clear() { map = [:]; ranges = [:]; plugs = [:]; kinds = [:]; choose([]); save() }
    /// what its Min and Max may be; nil = a control without them (buttons, duck depth) or a parameter whose plug-in is not there now
    func scale(_ id: String) -> RangeScale? { MidiMap.isFader(id) ? .level : param(id)?.p.scale }
    func range(_ id: String) -> [Float]? { ranges[id] ?? scale(id).map { [$0.lo, $0.hi] } }
    func setRange(_ id: String, min: Float? = nil, max: Float? = nil) {
        guard map[id] != nil, let s = scale(id), let was = range(id) else { return }
        var r = was
        if let v = min { r[0] = s.whole ? v.rounded() : v }
        if let v = max { r[1] = s.whole ? v.rounded() : v }
        if r != was { ranges[id] = r == [s.lo, s.hi] ? nil : r; save() }
    }
    /// a renamed snapshot keeps its mapping
    func renamed(_ old: String, _ new: String) {
        guard let k = map[old] else { return }
        map[old] = nil; map[new] = k; if rows.remove(old) != nil { rows.insert(new) }; if selected == old { selected = new }; save()
    }
    func invert(_ id: String) { if let r = range(id) { setRange(id, min: r[1], max: r[0]) } }
    /// a number still being typed in the list is taken before the list changes
    func endTyping() { if let w = Shell.shared.window, w.firstResponder is NSTextView { w.makeFirstResponder(nil) } }
    func removeRows() { unmap(rows) }
    func choose(_ ids: Set<String>) { if !ids.isEmpty, selected != nil { selected = nil }; if rows != ids { rows = ids }; anchor = nil }
    /// a click on a row: alone, with Command (add, take away) or Shift (from the last clicked row to this one)
    func choose(_ id: String, add: Bool, upTo: Bool) {
        let l = order
        if upTo, let a = anchor, let i = l.firstIndex(of: a), let j = l.firstIndex(of: id) { choose(Set(l[min(i, j)...max(i, j)])); anchor = a; return }
        choose(add ? rows.symmetricDifference([id]) : [id]); anchor = id
    }
    func clicked(_ id: String, _ f: NSEvent.ModifierFlags) { endTyping(); choose(id, add: f.contains(.command), upTo: f.contains(.shift)) }
    func sort(by c: MidiColumn, up: Bool? = nil) { sortUp = up ?? (sortBy == c ? !sortUp : true); sortBy = c }
    private func save() {
        saveKinds()
        UserDefaults.standard.set(map.mapValues { $0.stored }, forKey: MidiMap.kept)
        UserDefaults.standard.set(ranges, forKey: MidiMap.keptRange)
        UserDefaults.standard.set(plugs, forKey: MidiMap.keptPlug)
    }

    static func name(_ id: String) -> String { if globals.contains(id) { return "AAM" }; let s = strip(id); return s == Master.id ? "MASTER" : Mixer.shared.strips.first { $0.id == s }?.name ?? "" }
    var short: [String: Any] { ["mode": mode, "selected": selected ?? NSNull() as Any, "mappings": map.count, "sources": sources.count] }
    var json: [String: Any] {
        ["ok": true, "mode": mode, "selected": selected ?? NSNull() as Any, "sources": sources, "last": last, "status": status,
         "rows": order.filter(rows.contains), "takeover": takeover.rawValue, "sort": ["by": sortBy.rawValue, "up": sortUp] as [String: Any],
         "mappings": order.map { id in
             var e = map[id]!.json.merging(["control": id, "name": MidiMap.name(id), "path": MidiMap.path(id), "what": MidiMap.title(id)]) { a, _ in a }
             if takesKind(id) { e["kind"] = kind(id).rawValue }                                                   // v104
             if let r = range(id) { e["min"] = Double(r[0]); e["max"] = Double(r[1]); if let s = scale(id) { e["unit"] = s.unit } }      // v99, v102
             return e
         }]   // v98: in the list's order; name = the strip's, what = the list's Name
    }
}

extension Api {
    /// POST /midi: refused before anything is touched when it could do nothing
    func midiRoute(_ b: [String: Any]) -> (Int, String, Data) {
        let mm = MidiMap.shared, kindsSay = "kind: " + CCKind.allCases.map(\.rawValue).joined(separator: ", ")
        func whole(_ k: String, _ r: ClosedRange<Double>) -> Int? { Api.number(b[k]).flatMap { r.contains($0) && $0 == $0.rounded() ? Int($0) : nil } }
        /// a strip's name or id, or master, with ".mute", ".rack", ".place" or ".fx.<n>" for its buttons; or the id of a mapping whose app is not there now
        func control() -> String? {
            guard let q = b["control"] as? String, !q.isEmpty else { return nil }
            if mm.map[q] != nil { return q }
            if MidiMap.globals.contains(q.lowercased()) { return q.lowercased() }
            let (s, tail) = MidiMap.parts(q)
            let id = (s.lowercased() == Master.id ? Master.id : Mixer.shared.find(s)?.id).map { $0 + tail }
            return id.flatMap { MidiMap.isParam($0) && mm.param($0) == nil ? nil : $0 }      // v101
        }
        let none = "no such control: reset, duck, duckdepth; or a strip's name or id, or master, with .mute, .rack, .place, .fx.<n>, .fx.<n>.snapshot or .fx.<n>.snapshot.<name> after it for its buttons, .fx.<n>.<id> for a plug-in's parameter (GET /fx/params lists them)"
        func noSnapshot(_ id: String) -> (Int, String, Data)? {
            guard let p = MidiMap.plugin(MidiMap.parts(id).part), let name = p.name, let s = MidiMap.owner(id), s.fx.indices.contains(p.n) else { return nil }
            Mixer.shared.loadPresetNames(s.fx[p.n])
            return s.fx[p.n].presetNames.contains(name) ? nil : fail("no such snapshot: \(name)", 404)
        }
        switch b["do"] as? String {
        case "mode":
            guard b["on"] != nil, Api.wrongBool(b, "on") == nil, let on = b["on"] as? Bool else { return fail("on: true or false") }
            mm.setMode(on)
        case "select":
            guard mm.mode else { return fail("map mode is off", 409) }
            if (b["control"] as? String)?.lowercased() == "none" { mm.select(nil); break }
            guard let id = control() else { return fail(none, 404) }
            mm.select(id)
        case "map" where b["e16"] != nil:                         // v105: a knob of the OXI E16, or its push
            guard let n = whole("e16", 1...16), Api.wrongBool(b, "push") == nil, Api.number(b["push"]) == nil, ["channel", "cc", "note", "kind"].allSatisfy({ b[$0] == nil }) else { return fail("e16: a knob, 1 ... 16; push: true or false; no channel, cc, note or kind") }
            guard let id = control() else { return fail(none, 404) }
            let push = b["push"] as? Bool ?? false
            guard push == MidiMap.isButton(id) else { return fail("a button takes a push (push: true); a fader, duck depth or a parameter takes a turn") }
            if let no = noSnapshot(id) { return no }
            mm.set(id, MidiMap.e16(knob: n, push: push))
        case "map":
            guard b["push"] == nil else { return fail("push goes with e16: 1 ... 16") }
            let note = b["note"] != nil
            guard let ch = whole("channel", 1...16), let n = whole(note ? "note" : "cc", 0...127), !(note && b["cc"] != nil) else { return fail("channel: 1 ... 16; cc or note: 0 ... 127") }
            guard let id = control() else { return fail(none, 404) }
            guard !note || MidiMap.isButton(id) else { return fail("a fader or a parameter takes a cc; a note is for a button") }
            if let no = noSnapshot(id) { return no }
            var kind: CCKind?
            if b["kind"] != nil {                                  // v104
                guard let k = (b["kind"] as? String).flatMap(CCKind.init) else { return fail(kindsSay) }
                guard !note, !MidiMap.isButton(id) else { return fail("a button has no kind") }
                kind = k
            }
            mm.set(id, MidiKey(channel: ch, number: n, note: note))
            if let kind { mm.choose(kind: kind, [id]) }
        case "kind":                                               // v104
            guard let id = control(), mm.map[id] != nil else { return fail("no mapping there; GET /midi lists them", 404) }
            guard mm.takesKind(id) else { return fail("a button or a knob of the E16 has no kind") }
            guard let k = (b["kind"] as? String).flatMap(CCKind.init) else { return fail(kindsSay) }
            mm.choose(kind: k, [id])
        case "unmap" where b["controls"] != nil, "rows":              // v98: several at once; rows = choose them in the list
            guard b["control"] == nil, let ids = b["controls"] as? [String] else { return fail("controls: [the controls of GET /midi]") }
            if let odd = ids.first(where: { mm.map[$0] == nil }) { return fail("no mapping there: \(odd); GET /midi lists them", 404) }
            if b["do"] as? String == "unmap" { mm.unmap(Set(ids)); break }
            guard mm.mode else { return fail("map mode is off", 409) }
            mm.choose(Set(ids))
        case "range", "invert":                                    // v99
            guard let id = control(), mm.map[id] != nil else { return fail("no mapping there; GET /midi lists them", 404) }
            guard let s = mm.scale(id) else {
                return MidiMap.isParam(id) ? fail("its plug-in is not there now", 409) : fail("only a fader's or a plug-in parameter's mapping has Min and Max")
            }
            if b["do"] as? String == "invert" { mm.invert(id); break }
            var got: [String: Float] = [:]
            for k in ["min", "max"] where b[k] != nil {
                let v = s.fader && b[k] as? String == "-inf" ? Double(s.lo) : Api.number(b[k])
                guard let v, v >= Double(s.lo), v <= Double(s.hi) else { return fail(s.fader ? "\(k): \(Int(s.lo)) ... \(Int(s.hi)) dB, or \"-inf\"" : "\(k): \(s.text(s.lo)) ... \(s.text(s.hi))") }
                got[k] = Float(v)
            }
            guard !got.isEmpty else { return fail("min, max or both, in \(s.unit.isEmpty ? "the parameter's numbers" : s.unit)") }
            mm.setRange(id, min: got["min"], max: got["max"])
        case "sort":
            guard let c = (b["by"] as? String).flatMap(MidiColumn.init), Api.wrongBool(b, "up") == nil else { return fail("by: channel, control, path, name, min, max; up: true or false") }
            mm.sort(by: c, up: b["up"] as? Bool ?? true)
        case "unmap":
            guard let id = control(), mm.map[id] != nil else { return fail("no mapping there; GET /midi lists them", 404) }
            mm.unmap(id)
        case "clear": mm.clear()
        case "takeover":                                           // v103
            guard let t = (b["mode"] as? String).flatMap(Takeover.init) else { return fail("mode: none, pickup or scaling") }
            mm.choose(takeover: t)
        default: return fail("do: mode, select, map, unmap, rows, sort, range, invert, takeover, kind, clear")
        }
        return json(mm.json)
    }
}

/// on = filled in the kit's copper, off = gray (Marko, 27.12.2026: on is orange, off is gray)
let midiOn = Color(red: 0xE9 / 255.0, green: 0x85 / 255.0, blue: 0x3B / 255.0)
struct MidiButton: View {
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        Button { mm.setMode(!mm.mode) } label: {
            Text("MIDI").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(mm.mode ? Color.black : K.dim)
                .frame(width: 38, height: 20).background(mm.mode ? midiOn : .clear, in: RoundedRectangle(cornerRadius: 3)).frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover()
            .help(mm.mode ? "MIDI map mode: click a fader, a name tile, a rack button or a plug-in, or move a parameter in a plug-in's window, then move a knob or press a button on your controller. Delete unmaps. Click: done" : "MIDI map mode: put faders and buttons on any controller")
            .accessibilityLabel("MIDI map mode").accessibilityIdentifier("midi").accessibilityValue(mm.mode ? "on" : "off")
    }
}
/// in map mode a tint lies over a control that can be mapped and takes the click; the chosen one has an outline, a mapped one its channel/CC
struct Mappable: ViewModifier {
    let id: String
    var tag = "midi-map."                                  // the drawer's card shows the same control as the strip's slot, under its own name
    @ObservedObject var mm = MidiMap.shared
    func body(content: Content) -> some View {
        let part = MidiMap.parts(id).part, plug = MidiMap.plugin(part)
        let button = MidiMap.isButton(id), inside = plug != nil     // a plug-in's number stands in its slot, a snapshot's in its camera or row
        let foot = part == MidiMap.rack || part == MidiMap.place || id == MidiMap.reset || id == MidiMap.duckDepth, row = plug?.name != nil      // v107: below DUCK DEPTH, not over its D
        let slot = inside && plug?.snapshot != true && tag == "midi-map."          // orange itself: copper over it would not show, so it is darkened under the same outline
        return content.allowsHitTesting(!mm.mode).overlay {
            if mm.mode {
                let on = mm.selected == id
                Button { mm.select(id) } label: {
                    RoundedRectangle(cornerRadius: 4).fill(slot ? Color.black.opacity(0.45) : midiOn.opacity(0.28))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? midiOn : .clear, lineWidth: 3))
                        .overlay(alignment: row ? .trailing : inside ? .leading : part == MidiMap.rack ? .topTrailing : .topLeading) {
                            if let k = mm.map[id] {
                                Text(k.text).font(.system(size: 11, weight: .bold)).monospacedDigit().foregroundStyle(.black).fixedSize()
                                    .padding(.horizontal, 4).frame(height: 16).background(midiOn, in: RoundedRectangle(cornerRadius: 3))
                                    .noted(tag == "midi-card." ? "card." + id : MidiMap.parts(id).strip, slot ? "number" + part : MidiMap.isFader(id) ? "number.fader" : "number.elsewhere")      // the number as drawn
                                    .padding(button ? 0 : 5)
                                    .offset(y: foot ? 18 : button && !inside ? -18 : MidiMap.isFader(id) ? -10 : 0)      // off a small button, its word stays readable; v109: a fader's over its top edge, above the +12 mark
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(mm.map[id].map { "\($0.words). Delete to unmap; another control changes it" } ?? (button ? "Click, then press a button or a key on your controller" : "Click, then turn a knob on your controller"))
                    .accessibilityLabel("Map \(MidiMap.name(id)) \(MidiMap.what(id))").accessibilityIdentifier(tag + id).accessibilityValue(mm.map[id]?.text ?? "")
            }
        }
    }
}
extension View { func mappable(_ id: String, tag: String = "midi-map.") -> some View { modifier(Mappable(id: id, tag: tag)) } }
