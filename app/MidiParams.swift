// MidiParams.swift (v101, AAM-MM7): plug-in parameters in the MIDI map. In map mode the parameter moved last in a plug-in's own interface is the
// chosen control; the next knob takes it. The control is "<strip id>.fx.<n>.<parameter id>". Marko, 28.12.2026: "So I can control plugins".
// All through the plain Audio Unit calls: one way for every kind of unit, and AUParameterSet tells the plug-in's open interface too.
// The mapping remembers which plug-in it was made for: a moved one takes its knob along, another one at the old place is never turned.
// v102 (AAM-MM7b): Min and Max for a parameter too, in its own unit, along its own way (logarithmic where the plug-in says so): RangeScale.
import AudioToolbox
import AVFoundation

struct PlugParam {
    let id: UInt32, name: String, min: Float, max: Float, whole: Bool, writable: Bool, unit: String
    init?(_ unit: AudioUnit, _ id: UInt32) {
        var i = AudioUnitParameterInfo(), n = UInt32(MemoryLayout<AudioUnitParameterInfo>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterInfo, kAudioUnitScope_Global, id, &i, &n) == noErr else { return nil }
        var t = withUnsafeBytes(of: i.name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if i.flags.contains(.flag_HasCFNameString), let c = i.cfNameString {
            t = c.takeUnretainedValue() as String
            if i.flags.contains(.flag_CFNameRelease) { c.release() }
        }
        self.id = id; name = t.isEmpty ? "Parameter \(id)" : t; min = i.minValue; max = i.maxValue
        whole = i.unit == .indexed || i.unit == .boolean; writable = i.flags.contains(.flag_IsWritable)
        self.unit = i.unit == .customUnit ? i.unitName.map { $0.takeUnretainedValue() as String } ?? "" : PlugParam.units[i.unit] ?? ""
    }
    private static let units: [AudioUnitParameterUnit: String] = [.hertz: "Hz", .decibels: "dB", .percent: "%", .equalPowerCrossfade: "%", .seconds: "s", .milliseconds: "ms", .cents: "ct",
        .absoluteCents: "ct", .octaves: "oct", .BPM: "BPM", .beats: "beats", .degrees: "\u{00B0}", .phase: "\u{00B0}", .meters: "m", .relativeSemiTones: "st", .ratio: ":1", .rate: "x"]
    var scale: RangeScale { RangeScale(lo: min, hi: max, unit: unit, whole: whole) }
    static func all(_ unit: AudioUnit) -> [PlugParam] {
        var n: UInt32 = 0
        guard AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &n, nil) == noErr, n >= 4 else { return [] }
        var ids = [UInt32](repeating: 0, count: Int(n) / 4)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_ParameterList, kAudioUnitScope_Global, 0, &ids, &n) == noErr else { return [] }
        return ids.prefix(Int(n) / 4).compactMap { PlugParam(unit, $0) }.filter(\.writable)
    }
    func set(_ unit: AudioUnit, _ v: Float) { var p = AudioUnitParameter(mAudioUnit: unit, mParameterID: id, mScope: kAudioUnitScope_Global, mElement: 0); AUParameterSet(nil, nil, &p, v, 0) }
    static func value(_ unit: AudioUnit, _ id: UInt32) -> Float { var v: Float = 0; AudioUnitGetParameter(unit, id, kAudioUnitScope_Global, 0, &v); return v }
    /// 0 ... 127 from Min to Max (r; Min above Max = turned round), logarithmic where the plug-in says so
    func turn(_ unit: AudioUnit, to v: Float, _ r: [Float]) {
        var p = AudioUnitParameter(mAudioUnit: unit, mParameterID: id, mScope: kAudioUnitScope_Global, mElement: 0)
        let a = AUParameterValueToLinear(scale.held(r[0]), &p), b = AUParameterValueToLinear(scale.held(r[1]), &p)
        var x = v <= 0 ? r[0] : v >= 127 ? r[1] : AUParameterValueFromLinear(a + v / 127 * (b - a), &p)
        if whole { x = x.rounded() }
        AUParameterSet(nil, nil, &p, scale.held(x), 0)
    }
    /// v103: the other way round: where the parameter stands between r's ends, 0 ... 127; nil = the ends are one
    func place(_ unit: AudioUnit, _ r: [Float]) -> Float? {
        var p = AudioUnitParameter(mAudioUnit: unit, mParameterID: id, mScope: kAudioUnitScope_Global, mElement: 0)
        let a = AUParameterValueToLinear(scale.held(r[0]), &p), b = AUParameterValueToLinear(scale.held(r[1]), &p)
        return a == b ? nil : Swift.max(0, Swift.min(127, (AUParameterValueToLinear(PlugParam.value(unit, id), &p) - a) / (b - a) * 127))
    }
}

/// v102: what a mapping's Min and Max may be, how they are written and read
struct RangeScale {
    let lo: Float, hi: Float, unit: String
    var whole = false, fader = false                          // whole = steps of a list or a switch; fader = its lowest is silence, -inf
    static let level = RangeScale(lo: FaderScale.db.lo, hi: FaderScale.db.hi, unit: "dB", fader: true)
    func held(_ v: Float) -> Float { Swift.max(lo, Swift.min(hi, v)) }
    func text(_ v: Float) -> String {
        if fader { return v <= lo ? "-inf dB" : String(format: "%.1f dB", v) }
        var t = String(format: whole || abs(v) >= 1000 ? "%.0f" : abs(v) >= 10 ? "%.1f" : abs(v) >= 1 ? "%.2f" : "%.3f", v)
        if t.contains(".") { while t.hasSuffix("0") { t.removeLast() }; if t.hasSuffix(".") { t.removeLast() } }
        if t == "-0" { t = "0" }
        return unit.isEmpty ? t : unit == "%" || unit == "\u{00B0}" || unit == ":1" ? t + unit : t + " " + unit
    }
    /// "-20", "6,0 dB", "2 kHz", a fader's "-inf"; above or below = the end; anything else = nil
    func read(_ t: String) -> Float? {
        var s = t.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "\u{2212}", with: "-").trimmingCharacters(in: .whitespaces), times: Float = 1
        let u = unit.lowercased()
        if !u.isEmpty, s.hasSuffix(u) { s = String(s.dropLast(u.count)) }
        if u == "hz", s.hasSuffix("k") { s.removeLast(); times = 1000 }
        s = s.trimmingCharacters(in: .whitespaces)
        if fader, s == "-inf" || s == "-\u{221E}" { return lo }
        guard let v = Float(s), v.isFinite else { return nil }
        return held(whole ? (v * times).rounded() : v * times)
    }
}

/// listens to every plug-in in a rack while map mode is on, and only then
final class ParamWatch {
    static let shared = ParamWatch()
    private struct Ear { let u: FXUnit, ref: AUEventListenerRef }
    private var ears: [UUID: Ear] = [:], seen: [UUID: [UInt32: Float]] = [:], held: [UUID: Set<UInt32>] = [:]

    /// map mode on or off, a plug-in come or gone
    func sync() {
        let now = MidiMap.shared.mode ? Mixer.shared.rackStrips.flatMap(\.fx) : [], ids = Set(now.map(\.id))
        for (id, e) in ears where !ids.contains(id) { AUListenerDispose(e.ref); ears[id] = nil; seen[id] = nil; held[id] = nil }
        for u in now where ears[u.id] == nil { listen(u) }
    }
    private func listen(_ u: FXUnit) {
        var ref: AUEventListenerRef?
        let st = AUEventListenerCreateWithDispatchQueue(&ref, 0.05, 0.02, .main) { [weak self, weak u] _, e, _, v in
            guard let self, let u else { return }
            self.heard(u, e.pointee.mEventType, e.pointee.mArgument.mParameter.mParameterID, v)
        }
        guard st == noErr, let ref else { return }
        ears[u.id] = Ear(u: u, ref: ref)
        var was: [UInt32: Float] = [:]
        for p in PlugParam.all(u.unit) {
            was[p.id] = PlugParam.value(u.unit, p.id)
            for kind in [AudioUnitEventType.parameterValueChange, .beginParameterChangeGesture, .endParameterChangeGesture] {
                var e = AudioUnitEvent(); e.mEventType = kind
                e.mArgument.mParameter = AudioUnitParameter(mAudioUnit: u.unit, mParameterID: p.id, mScope: kAudioUnitScope_Global, mElement: 0)
                AUEventListenerAddEventType(ref, nil, &e)
            }
        }
        seen[u.id] = was
    }
    private func heard(_ u: FXUnit, _ kind: AudioUnitEventType, _ id: UInt32, _ v: Float) {
        guard ears[u.id] != nil, MidiMap.shared.mode else { return }
        if kind == .beginParameterChangeGesture { held[u.id, default: []].insert(id); return }
        if kind == .endParameterChangeGesture { held[u.id]?.remove(id); return }
        guard seen[u.id]?[id] != v else { return }            // told again without a change (the dot of a filter tells both its ways)
        seen[u.id]?[id] = v
        if let h = held[u.id], !h.isEmpty, !h.contains(id) { return }      // a hand holds another one: this one only follows it
        guard let s = Mixer.shared.rackStrips.first(where: { $0.fx.contains { $0 === u } }), let n = s.fx.firstIndex(where: { $0 === u }) else { return }
        MidiMap.shared.select("\(s.id)\(MidiMap.fx)\(n).\(id)")
    }
}

extension FXUnit { var kind: String { "\(desc.componentType).\(desc.componentSubType).\(desc.componentManufacturer)" } }

extension MidiMap {
    private static var keeping: [String: DispatchWorkItem] = [:]
    /// a turned knob is in the saved rack once it has stood still for a second and a half, not only after a quit
    func keepRack(_ s: Strip) {
        MidiMap.keeping[s.id]?.cancel()
        let w = DispatchWorkItem { [weak s] in if let s { MidiMap.keeping[s.id] = nil; Mixer.shared.saveRack(s) } }
        MidiMap.keeping[s.id] = w; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
    static func isParam(_ id: String) -> Bool { plugin(parts(id).part)?.param != nil }
    /// which plug-in stands at a parameter control's place now, when it has that parameter
    func kindThere(_ id: String) -> String? {
        guard let x = MidiMap.plugin(MidiMap.parts(id).part), let no = x.param, let fx = MidiMap.owner(id)?.fx, fx.indices.contains(x.n), PlugParam(fx[x.n].unit, no) != nil else { return nil }
        return fx[x.n].kind
    }
    /// the plug-in and the parameter behind a control; nil when it is not there now
    func param(_ id: String) -> (u: FXUnit, p: PlugParam)? {
        guard let x = MidiMap.plugin(MidiMap.parts(id).part), let no = x.param, let fx = MidiMap.owner(id)?.fx else { return nil }
        let there = fx.indices.contains(x.n) ? fx[x.n] : nil
        guard let u = plugs[id].map({ k in there?.kind == k ? there : fx.first { $0.kind == k } }) ?? there, let p = PlugParam(u.unit, no), p.writable else { return nil }
        return (u, p)
    }
}

extension Api {
    /// GET /fx/params?app=&index=: a plug-in's parameters, each with the control POST /midi takes
    func paramsRoute(_ q: [String: String]) -> (Int, String, Data) {
        guard let a = q["app"], let s = a.lowercased() == Master.id ? Mixer.shared.masterRack : Mixer.shared.find(a) else { return fail("no such app; GET /apps lists them", 404) }
        guard let i = q["index"].flatMap({ Int($0) }) else { return fail("index: the plug-in's place in the rack, from 0") }
        guard s.fx.indices.contains(i) else { return fail("index: no plug-in there; the rack has \(s.fx.count), from 0", 404) }
        let u = s.fx[i]
        return json(["ok": true, "name": u.name, "params": PlugParam.all(u.unit).map {
            ["control": "\(s.id)\(MidiMap.fx)\(i).\($0.id)", "id": Int($0.id), "name": $0.name, "min": Double($0.min), "max": Double($0.max), "unit": $0.unit, "value": Double(PlugParam.value(u.unit, $0.id))] as [String: Any]
        }])
    }
}
