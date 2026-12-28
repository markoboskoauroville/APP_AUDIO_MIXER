// Outputs.swift: where the sound goes (v16).
// Marko, 12.12.2026: "add for each channel option audio output, default or separate audio device. Also in the UI I need
// to also see default audio device for the whole system I can switch from this application."
// Every strip plays to the Mac's default output unless it is given a device of its own; the header shows the Mac's
// default output and switches it. A strip whose own device is unplugged falls back to the default until it returns.
import SwiftUI
import CoreAudio

struct OutDev: Identifiable, Hashable { let id: AudioDeviceID; let uid: String; let name: String }

enum Outs {
    private static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = addr(sel); var v: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr, let s = v else { return "" }
        return s.takeRetainedValue() as String
    }
    /// every device that can play, as System Settings lists them (this app's own private devices are not in the list)
    static func all() -> [OutDev] {
        var a = addr(kAudioHardwarePropertyDevices); var size: UInt32 = 0
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sysObj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sysObj, &a, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [OutDev] = []
        for d in ids {
            var sa = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput); var ss: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(d, &sa, 0, nil, &ss) == noErr, ss > 0 else { continue }
            let uid = string(d, kAudioDevicePropertyDeviceUID), name = string(d, kAudioObjectPropertyName)
            if uid.isEmpty || uid.hasPrefix("mantra.appmixer.") { continue }
            out.append(OutDev(id: d, uid: uid, name: name.isEmpty ? uid : name))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func find(_ q: String, in list: [OutDev]) -> OutDev? {
        let l = q.lowercased()
        return list.first { $0.uid == q } ?? list.first { $0.name.lowercased() == l } ?? list.first { $0.name.lowercased().contains(l) }
    }
    /// the Mac's default output, as in System Settings > Sound
    @discardableResult static func setDefault(_ d: OutDev) -> Bool {
        var a = addr(kAudioHardwarePropertyDefaultOutputDevice); var id = d.id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
    }
}

extension Mixer {
    /// the device this strip plays to: its own when it has one and that is plugged in, else the Mac's default
    func outFor(_ s: Strip, _ def: String) -> String {
        if !s.outUID.isEmpty, outs.contains(where: { $0.uid == s.outUID }) { return s.outUID }
        if Bench.on, !Bench.out.isEmpty { return Bench.out }
        return def
    }
    func refreshOuts() {
        let l = Outs.all(); if l != outs { outs = l }
        let d = Mixer.defaultOutputUID(); if d != defaultOut { defaultOut = d }
    }
    /// "" = the Mac's default
    func setOut(_ s: Strip, uid: String) {
        s.outUID = uid
        if uid.isEmpty { UserDefaults.standard.removeObject(forKey: "out." + s.id) } else { UserDefaults.standard.set(uid, forKey: "out." + s.id) }
        scan()
    }
    func setDefaultOut(_ d: OutDev) {
        if Bench.on { Bench.askedOut = d.name; return }          // v65: noted, never done
        if Outs.setDefault(d) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.scan() } }
    }
    func outName(_ uid: String) -> String { outs.first { $0.uid == uid }?.name ?? (uid.isEmpty ? "none" : "not connected") }
}

/// in the header: the Mac's default output, and a menu to switch it
struct DefaultOutMenu: View {
    @ObservedObject var m = Mixer.shared
    var body: some View {
        Menu {
            ForEach(m.outs) { d in
                Button { m.setDefaultOut(d) } label: { if d.uid == m.defaultOut { Label(d.name, systemImage: "checkmark") } else { Text(d.name) } }
            }
        } label: {
            Label(m.outName(m.defaultOut), systemImage: "speaker.wave.2.fill").font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityIdentifier("output")
        .help("The Mac's sound output (the same as System Settings, Sound). Every channel without a device of its own plays here.")
        .overlay(alignment: .bottom) { HairlineView(meter: OutputLevel.shared.meter).offset(y: 4) }      // v46: TTT's hairline under the name
    }
}

/// on a strip: Default, or a device of its own
struct StripOutMenu: View {
    @ObservedObject var s: Strip
    @ObservedObject var m = Mixer.shared
    var body: some View {
        let own = !s.outUID.isEmpty, there = m.outs.contains { $0.uid == s.outUID }
        Menu {
            Button { m.setOut(s, uid: "") } label: { if !own { Label("Default (\(m.outName(m.defaultOut)))", systemImage: "checkmark") } else { Text("Default (\(m.outName(m.defaultOut)))") } }
            Divider()
            ForEach(m.outs) { d in
                Button { m.setOut(s, uid: d.uid) } label: { if d.uid == s.outUID { Label(d.name, systemImage: "checkmark") } else { Text(d.name) } }
            }
        } label: {
            Text(own ? (there ? m.outName(s.outUID) : "not connected") : "Default").font(.system(size: 9, weight: .medium)).lineLimit(1)
                .foregroundStyle(own ? (there ? Color.white : K.hot) : K.dim)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 74, height: 14)
        .help(own ? (there ? "\(s.name) plays to \(m.outName(s.outUID))." : "The device of \(s.name) is not connected: it plays to the default until it is back.") : "\(s.name) plays to the Mac's default output. Click to give it a device of its own.")
    }
}

// v45 (Marko, 15.12.2026): "it can change input device, default input device for the system ... now we are changing default
// output, we are missing input, so one next to each other, first is input, then is output, and different icons before that."
// The Mac's default input (System Settings > Sound > Input), listed and switched like the output; mic icon, left of the speaker.
enum Ins {
    private static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    private static func string(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String {
        var a = addr(sel); var v: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr, let s = v else { return "" }
        return s.takeRetainedValue() as String
    }
    /// every device that can record, as System Settings lists them (this app's own private devices are not in the list)
    static func all() -> [OutDev] {
        var a = addr(kAudioHardwarePropertyDevices); var size: UInt32 = 0
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(sysObj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sysObj, &a, 0, nil, &size, &ids) == noErr else { return [] }
        var out: [OutDev] = []
        for d in ids {
            var sa = addr(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput); var ss: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(d, &sa, 0, nil, &ss) == noErr, ss > 0 else { continue }
            let uid = string(d, kAudioDevicePropertyDeviceUID), name = string(d, kAudioObjectPropertyName)
            if uid.isEmpty || uid.hasPrefix("mantra.appmixer.") || uid.hasPrefix("CADefaultDeviceAggregate") { continue }
            out.append(OutDev(id: d, uid: uid, name: name.isEmpty ? uid : name))
        }
        return out.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    static func defaultUID() -> String {
        var a = addr(kAudioHardwarePropertyDefaultInputDevice); var dev = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &dev) == noErr, dev != 0 else { return "" }
        return string(dev, kAudioDevicePropertyDeviceUID)
    }
    @discardableResult static func setDefault(_ d: OutDev) -> Bool {
        var a = addr(kAudioHardwarePropertyDefaultInputDevice); var id = d.id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id) == noErr
    }
}

/// the Mac's inputs and default input, kept fresh by CoreAudio listeners (a change in System Settings shows here at once)
final class Inputs: ObservableObject {
    static let shared = Inputs()
    @Published var list: [OutDev] = []
    @Published var def = ""
    @Published var rate = 0.0                    // v73: the default input's nominal rate, whoever set it
    private var heard: (AudioObjectID, AudioObjectPropertyListenerBlock)?
    private init() {
        refresh()
        let sysObj = AudioObjectID(kAudioObjectSystemObject)
        for sel in [kAudioHardwarePropertyDefaultInputDevice, kAudioHardwarePropertyDevices] {
            var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            AudioObjectAddPropertyListenerBlock(sysObj, &a, DispatchQueue.main) { [weak self] _, _ in self?.refresh() }
        }
    }
    func refresh() {
        let l = Ins.all(); if l != list { list = l }
        let d = Bench.input ?? Ins.defaultUID(); if d != def { def = d }
        follow()
    }
    /// v73: a rate changed anywhere (here, Audio MIDI Setup, a recorder) is told by the device itself
    private func follow() {
        let id = Mixer.device(uid: def)
        if heard?.0 != id {
            var a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            if let (old, b) = heard { AudioObjectRemovePropertyListenerBlock(old, &a, DispatchQueue.main, b); heard = nil }
            if id != kAudioObjectUnknown {
                let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.look() }
                AudioObjectAddPropertyListenerBlock(id, &a, DispatchQueue.main, b); heard = (id, b)
            }
        }
        look()
    }
    private func look() { let r = DevRate.rate(uid: def); if r != rate { rate = r } }
    func name(_ uid: String) -> String { list.first { $0.uid == uid }?.name ?? (uid.isEmpty ? "none" : "not connected") }
    @discardableResult func setDefault(_ d: OutDev) -> Bool { if Bench.on { Bench.askedIn = d.name; return true }; let ok = Ins.setDefault(d); DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.refresh() }; return ok }
}

/// in the header, left of the output: the Mac's default input, and a menu to switch it
struct DefaultInMenu: View {
    @ObservedObject var i = Inputs.shared
    var body: some View {
        Menu {
            ForEach(i.list) { d in
                Button { i.setDefault(d) } label: { if d.uid == i.def { Label(d.name, systemImage: "checkmark") } else { Text(d.name) } }
            }
            if i.list.isEmpty { Text("No input device") }
        } label: {
            Label(i.name(i.def), systemImage: "mic.fill").font(.system(size: 11, weight: .semibold))
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityIdentifier("input")
        .help("The Mac's sound input (the same as System Settings, Sound, Input): what apps record from.")
        .overlay(alignment: .bottom) { HairlineView(meter: InputLevel.shared.meter).offset(y: 4) }       // v46: TTT's hairline under the name
    }
}
