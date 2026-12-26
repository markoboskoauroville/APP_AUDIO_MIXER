// Rates.swift (v51): the sample rate of every device, shown and chosen. Marko, 16.12.2026: "It needs to have a choice of sample
// rate for input and output." His recordings are 96 kHz, his ADAM D3V (USB) takes 32 / 44.1 / 48 only.
// REUSED from ~/Developer/MANTRA_SOUND_RECORDER/app/Audio.swift: Devices.rate (line 46), supportedRates (55, here with the ranges
// expanded by Rates.expand so a test covers it) and setRate (65, asks, then waits up to half a second until the device really says
// it took it). The label always follows what the device reports afterwards, never what was asked.
// The mixer NEVER changes Live's (or any app's) settings: it changes the rate of a DEVICE, and says which apps also use it.
import SwiftUI
import CoreAudio
import AppKit

enum DevRate {
    private static func a(_ sel: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    static func rate(_ id: AudioObjectID) -> Double {
        guard id != kAudioObjectUnknown else { return 0 }
        var ad = a(kAudioDevicePropertyNominalSampleRate), r = Float64(0), size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &ad, 0, nil, &size, &r) == noErr && r > 0 ? r : 0
    }
    static func rate(uid: String) -> Double { rate(Mixer.device(uid: uid)) }
    /// the usual rates the device really offers
    static func supported(_ id: AudioObjectID) -> [Double] {
        var ad = a(kAudioDevicePropertyAvailableNominalSampleRates), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &ad, 0, nil, &size) == noErr, size > 0 else { return [] }
        var rs = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(id, &ad, 0, nil, &size, &rs) == noErr else { return [] }
        return Rates.expand(rs.map { ($0.mMinimum, $0.mMaximum) })
    }
    /// asks for the rate and waits up to half a second until the device says it is there
    static func set(_ id: AudioObjectID, _ want: Double) -> Bool {
        var ad = a(kAudioDevicePropertyNominalSampleRate), v = Float64(want)
        guard AudioObjectSetPropertyData(id, &ad, 0, nil, UInt32(MemoryLayout<Float64>.size), &v) == noErr else { return false }
        for _ in 0..<20 { if abs(rate(id) - want) < 0.5 { return true }; Thread.sleep(forTimeInterval: 0.025) }
        return abs(rate(id) - want) < 0.5
    }
    static func uid(of id: AudioObjectID) -> String? {
        var ad = a(kAudioDevicePropertyDeviceUID), u: Unmanaged<CFString>?, size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &ad, 0, nil, &size, &u) == noErr, let s = u else { return nil }
        return s.takeRetainedValue() as String
    }
    /// one CoreAudio process object: does it output now, and which OUTPUT devices does it list ('pdv#' = kAudioProcessPropertyDevices, output scope)
    static func processOutput(_ o: AudioObjectID) -> (running: Bool, uids: [String]) {
        var ra = a(kAudioProcessPropertyIsRunningOutput), run = UInt32(0), rs = UInt32(4)
        let running = AudioObjectGetPropertyData(o, &ra, 0, nil, &rs, &run) == noErr && run != 0
        var pa = AudioObjectPropertyAddress(mSelector: 0x7064_7623, mScope: kAudioObjectPropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(o, &pa, 0, nil, &size) == noErr, size >= 4 else { return (running, []) }
        var ds = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(o, &pa, 0, nil, &size, &ds) == noErr else { return (running, []) }
        return (running, ds.compactMap { $0 == kAudioObjectUnknown ? nil : uid(of: $0) })
    }
    /// frames of one IO block of the device
    static func block(_ id: AudioObjectID) -> Double {
        var ad = a(kAudioDevicePropertyBufferFrameSize), v = UInt32(0), size = UInt32(4)
        return AudioObjectGetPropertyData(id, &ad, 0, nil, &size, &v) == noErr ? Double(v) : 512
    }
    /// 'pdv#' (kAudioProcessPropertyDevices, macOS 14.2): the devices a process plays to or records from. The names of the apps that
    /// use this device, this app and the system daemons left out.
    static func users(of id: AudioObjectID) -> [String] {
        var names: [String] = []
        let me = getpid()
        for o in Mixer.processObjects() {
            var pa = AudioObjectPropertyAddress(mSelector: 0x7064_7623, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var size: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(o, &pa, 0, nil, &size) == noErr, size >= 4 else { continue }
            var ds = [AudioObjectID](repeating: 0, count: Int(size) / 4)
            guard AudioObjectGetPropertyData(o, &pa, 0, nil, &size, &ds) == noErr, ds.contains(id) else { continue }
            var pp = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyPID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var pid = pid_t(0), ps = UInt32(MemoryLayout<pid_t>.size)
            guard AudioObjectGetPropertyData(o, &pp, 0, nil, &ps, &pid) == noErr, pid != me, pid > 0 else { continue }
            if Mixer.routers.contains(Mixer.procNameOf(pid)) { continue }
            names.append(Mixer.ownerName(pid))
        }
        return names
    }
}

/// what Marko chose, kept per device (by UID) and per channel (by bundle id); applied once when the device or the channel comes
/// back, never again behind his back (a rate changed from outside, in Audio MIDI Setup or Live, is respected)
enum RateStore {
    static func device(_ uid: String) -> Double? { let v = UserDefaults.standard.double(forKey: "rate.dev." + uid); return v > 0 ? v : nil }
    static func setDevice(_ uid: String, _ r: Double) { UserDefaults.standard.set(r, forKey: "rate.dev." + uid) }
    static func channel(_ id: String) -> Double? { let v = UserDefaults.standard.double(forKey: "rate.in." + id); return v > 0 ? v : nil }
    static func setChannel(_ id: String, _ r: Double) { UserDefaults.standard.set(r, forKey: "rate.in." + id) }
}

extension Mixer {
    /// the device an application really plays into: Live with its output on BlackHole while the Mac's default stays the speakers = BlackHole.
    /// Read from its process objects (Rates.playsInto chooses); empty or failed = the Mac's default; the last non-empty answer is kept while
    /// the app is merely silent, so nothing rebuilds on every pause. The default is stored as "" so a silent app follows a changed default.
    func playsInto(_ s: Strip, objs: [AudioObjectID], def: String) -> String {
        if let u = Rates.playsInto(objs.map { DevRate.processOutput($0) }, defaultUID: def) { s.playsUID = (u == def) ? "" : u }
        let u = s.playsUID
        return (!u.isEmpty && Self.device(uid: u) != kAudioObjectUnknown) ? u : ""
    }
    /// the UID of the device the channel plays into, never empty unless the Mac has no output
    func inDevice(_ s: Strip) -> String { s.inUID.isEmpty ? defaultOut : s.inUID }
    /// both rates and the path for a pair of devices (one place for build and for the rebuild test)
    func path(_ inU: String, _ outU: String) -> (inR: Double, outR: Double, direct: Bool) {
        let i = DevRate.rate(uid: inU), o = DevRate.rate(uid: outU)
        return (i, o, inU.isEmpty || i <= 0 || o <= 0 || Rates.direct(inRate: i, outRate: o, inUID: inU, outUID: outU))
    }
    /// one plain line about the last refused change, shown under the menu for a few seconds
    func rateNote(_ t: String) {
        rateLine = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in if self?.rateLine == t { self?.rateLine = "" } }
    }
    /// sets a device's rate (by UID); the answer is what the device reports afterwards
    @discardableResult func setDeviceRate(uid: String, _ want: Double) -> Double {
        let id = Self.device(uid: uid)
        guard id != kAudioObjectUnknown else { rateNote("That device is not connected."); return 0 }
        let name = devName(uid)
        if abs(DevRate.rate(id) - want) >= 0.5 {
            if !DevRate.supported(id).contains(want) || !DevRate.set(id, want) { rateNote(Rates.refused(name, want: want, now: DevRate.rate(id))) }
        }
        let now = DevRate.rate(id)
        if abs(now - want) < 0.5 { RateStore.setDevice(uid, want) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.scan() }
        return now
    }
    /// at start and when a device comes back: the rate Marko chose for it, once
    func applyRememberedRates() {
        for d in outs where !ratesApplied.contains(d.uid) {
            ratesApplied.insert(d.uid)
            if let r = RateStore.device(d.uid), Bench.maySet(d.uid), abs(DevRate.rate(d.id) - r) >= 0.5, DevRate.supported(d.id).contains(r) { _ = DevRate.set(d.id, r) }
        }
        // v73: the inputs too, but never under a program that records from the device at this moment
        let ins = Inputs.shared.list
        for d in ins where !ratesApplied.contains(d.uid) {
            ratesApplied.insert(d.uid)
            if let r = RateStore.device(d.uid), Bench.maySet(d.uid), abs(DevRate.rate(d.id) - r) >= 0.5, DevRate.supported(d.id).contains(r), DevRate.users(of: d.id).isEmpty { _ = DevRate.set(d.id, r) }
        }
        ratesApplied = ratesApplied.filter { u in outs.contains { $0.uid == u } || ins.contains { $0.uid == u } }       // unplugged: applied again when it returns
    }
    /// a device's name, also of one that only records
    func devName(_ uid: String) -> String { outs.contains { $0.uid == uid } ? outName(uid) : Inputs.shared.name(uid) }
    /// "also used by ..." for a device, apps listed without this strip's own app
    func alsoUsed(_ uid: String, except: String = "") -> String {
        Rates.alsoUsed(DevRate.users(of: Self.device(uid: uid)).filter { $0 != except })
    }
}

/// a menu of the rates one device really offers, the present one ticked
struct RateItems: View {
    let uid: String
    var also = false
    var pick: ((Double) -> Void)? = nil          // a channel's input rate is remembered for the channel
    @ObservedObject var m = Mixer.shared
    var body: some View {
        let id = Mixer.device(uid: uid), now = DevRate.rate(id), list = DevRate.supported(id)
        let used = also ? m.alsoUsed(uid) : ""
        Section(m.devName(uid) + (used.isEmpty ? "" : ", " + used)) {
            ForEach(list, id: \.self) { r in
                Button { if let p = pick { p(r) } else { m.setDeviceRate(uid: uid, r) } } label: { if abs(r - now) < 0.5 { Label(Rates.label(r), systemImage: "checkmark") } else { Text(Rates.label(r)) } }
            }
            if list.isEmpty { Text("No rates offered") }
        }
    }
}

/// in the header, right of the output name: its present rate; a click lists the rates it offers
struct DefaultRateMenu: View {
    @ObservedObject var m = Mixer.shared
    var body: some View {
        let r = DevRate.rate(uid: m.defaultOut)
        Menu { RateItems(uid: m.defaultOut, also: true); if !m.rateLine.isEmpty { Text(m.rateLine) } } label: {
            Text(Rates.label(r)).font(.system(size: 11, weight: .semibold)).foregroundStyle(m.rateLine.isEmpty ? K.ink : K.hot)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityValue(Rates.label(r)).accessibilityIdentifier("output.rate")
        .help(m.rateLine.isEmpty ? "The rate the Mac's output runs at. Click to choose one of the rates this device offers." : m.rateLine)
    }
}

/// v73 (Marko, 25.12.2026: "on the left side, put the input sample rate"): left of the input's name, the same look as the output's
struct DefaultInRateMenu: View {
    @ObservedObject var m = Mixer.shared
    @ObservedObject var i = Inputs.shared
    var body: some View {
        Menu { RateItems(uid: i.def, also: true); if !m.rateLine.isEmpty { Text(m.rateLine) } } label: {
            Text(Rates.label(i.rate)).font(.system(size: 11, weight: .semibold)).foregroundStyle(m.rateLine.isEmpty ? K.ink : K.hot)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityValue(Rates.label(i.rate)).accessibilityIdentifier("input.rate")
        .help(m.rateLine.isEmpty ? "The rate the Mac's input runs at. Click to choose one of the rates this device offers." : m.rateLine)
    }
}

/// on a channel: "96 kHz → 48 kHz" (what the app's sound arrives at, what the speakers take), or only "48 kHz"
struct StripRateMenu: View {
    @ObservedObject var s: Strip
    @ObservedObject var m = Mixer.shared
    var body: some View {
        let inUID = m.inDevice(s), outUID = m.outFor(s, m.defaultOut)
        Menu {
            Section("Output") { RateItems(uid: outUID) }
            if inUID != outUID {
                Section("Input: the device \(s.name) plays into") { RateItems(uid: inUID, also: true, pick: { m.setInputRate(s, $0) }) }
            }
            if s.converting { Text("converting, \(Int(s.delayMs.rounded())) ms") }
            if s.underruns > 0 { Text("ran dry \(s.underruns) times") }
            if !m.rateLine.isEmpty { Text(m.rateLine) }
        } label: {
            Text(s.rateText).font(.system(size: 9, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(s.converting ? K.accent : K.dim)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 90, height: 12)
        .help(s.converting ? "The sound arrives at \(Rates.label(s.inRate)) and is converted to \(Rates.label(s.outRate)) for the speakers (\(Rates.delayText(converting: true, ms: s.delayMs))). Click to choose the rates." : "Sample rate of \(s.name). Click to choose the rates.")
    }
}

/// the gear: how to run an application at 96 kHz. The mixer does NOT touch the application's own settings.
struct RateHelper: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Run an application at 96 kHz").font(.system(size: 12, weight: .semibold))
            Text("1. In Ableton Live: Preferences, Audio, Output Device = BlackHole 2ch.").font(.system(size: 11))
            Text("2. There, Sample Rate = 96000.").font(.system(size: 11))
            Text("3. Listen here: the channel shows \"96 kHz → 48 kHz\"; choose the speakers' rate on the channel.").font(.system(size: 11))
            Text("The mixer never changes Live's settings itself.").font(.system(size: 10)).foregroundStyle(K.dim)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

extension Mixer {
    /// a device changed its rate from outside (Audio MIDI Setup, Live, a USB device that came back): rebuild by itself, as v29 does
    func ratesMoved(_ s: Strip, _ def: String, _ want: String) -> Bool {
        guard s.tapID != kAudioObjectUnknown, s.builtInRate > 0 else { return false }
        let inU = s.inUID.isEmpty ? def : s.inUID
        let p = path(inU, want)
        return Rates.rebuild(builtDirect: s.builtDirect, builtIn: s.builtInUID, builtInRate: s.builtInRate, builtOutRate: s.builtOutRate,
                             nowDirect: p.direct, nowIn: inU, nowInRate: p.inR, nowOutRate: p.outR)
    }
    /// what the screen shows for a channel
    func updateRateInfo(_ s: Strip, _ def: String) {
        let want = outFor(s, def)
        let i = DevRate.rate(uid: s.inUID.isEmpty ? def : s.inUID), o = DevRate.rate(uid: want)
        let conv = s.bridge != nil
        let ms = s.bridge?.delayMs ?? 0
        let txt = Rates.strip(inRate: conv ? i : o, outRate: o)
        if s.inRate != i { s.inRate = i }; if s.outRate != o { s.outRate = o }
        if s.converting != conv { s.converting = conv }
        if abs(s.delayMs - ms) > 0.5 { s.delayMs = ms }
        let u = s.bridge?.underruns ?? 0; if s.underruns != u { s.underruns = u }
        if s.rateText != txt { s.rateText = txt }
    }
    /// the input rate Marko chose for this channel, asked for once when the channel appears in a run
    func applyChannelRate(_ s: Strip, _ def: String) {
        let inU = inDevice(s)
        guard let r = RateStore.channel(s.id), !inU.isEmpty else { return }
        let id = Self.device(uid: inU)
        if abs(DevRate.rate(id) - r) >= 0.5, DevRate.supported(id).contains(r) { _ = DevRate.set(id, r) }
    }
    /// the input rate of a channel = the rate of the device the app plays into; remembered for the channel
    func setInputRate(_ s: Strip, _ r: Double) {
        let now = setDeviceRate(uid: inDevice(s), r)
        if abs(now - r) < 0.5 { RateStore.setChannel(s.id, r) }
    }
}
