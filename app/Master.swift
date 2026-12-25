// Master.swift (v21): the MASTER fader, a remote control of the Mac's own output volume.
// Marko, 13.12.2026: "I need a master fader, which controls master volume. It is basically a remote control for the system
// volume. It doesn't capture audio. It remotely controls the audio. It is the first fader from the left side, with a little
// bit bigger gap to see it's the master fader. Of course you call it master, and of course it works with E16 as the first
// knob, upper left."
// It reads and writes the default output device's main volume (the same number as the volume keys and Control Centre) and
// its mute, and listens to both: a change from anywhere moves the fader. When the default output changes, it follows the new
// device. A device without a software volume (some interfaces, HDMI) shows the fader disabled. It never touches a strip.
import Foundation
import CoreAudio
import AppKit
import QuartzCore

final class Master: ObservableObject {
    static let shared = Master()
    static let id = "master"                       // its colour is kept as colour.master, as an app's is kept by bundle id
    /// v26: the cap and the readout watch `live`, not the whole strip (Marko, 13.12.2026: "It must be smooth."). `vol` itself
    /// is no longer published: a glide changes it 60 times a second and only the cap and the number may redraw.
    var vol: Float = 0 {                                                  // 0...1, the macOS volume
        didSet {
            if vol < 0.9999, boost != 0 { boost = 0; DispatchQueue.main.async { Mixer.shared.apply() } }   // below full volume there is no boost
            let d = dbValue(); if live.v != d { live.v = d }
            MasterBus.shared.follow()                                     // v68
        }
    }
    /// v33 (Marko, 14.12.2026: "They should all be the same, and they should all go to +12"): MASTER is a dB fader like every strip.
    /// Up to 0 dB it is the Mac's volume (0 dB = the volume at 100 %, -6 dB = half the amplitude ...). The system volume cannot
    /// go past 100 %, so ABOVE 0 dB the volume stays at 100 % and the extra gain (up to +12 dB) is added to every app strip.
    var boost: Float = 0
    /// the fader's value in dB: the boost when the volume is at full, else the volume as dB (about -inf at 0)
    func dbValue() -> Float { vol >= 0.9999 ? boost : (vol <= 0.0005 ? -60 : 20 * log10f(vol)) }
    /// the one way the fader, the E16 glide, the API and RESET move MASTER
    func applyDb(_ d: Float) {
        let x = max(-60, min(12, d))
        if x > 0 { boost = x; write(vol: 1); Mixer.shared.apply() }
        else { let was = boost; boost = 0; write(vol: x <= -59.5 ? 0 : powf(10, x / 20)); if was != 0 { Mixer.shared.apply() } }
        let dv = dbValue(); if live.v != dv { live.v = dv }
    }
    func set(db d: Float) {
        Mixer.shared.stopMasterGlide()
        applyDb(d)
        if mute && d > -59.5 { set(mute: false) }
    }
    let live = Live(0)
    @Published var mute = false
    @Published var settable = false                // the device has a volume this app can set
    @Published var canMute = false
    @Published var device = ""                     // the default output's name
    /// v26: shown under MASTER's fader while another app changes the volume during a move (Mixer.volumeConflict)
    @Published var warning = ""
    @Published var colour: [Int]? = UserDefaults.standard.array(forKey: "colour." + Master.id) as? [Int]
    /// v26: the meter in its own small object (25 a second), so the column does not redraw with it
    let levels = Levels()
    var meterL: Float = 0 { didSet { if levels.l != meterL { levels.l = meterL } } }   // the loudest strip after its fader
    var meterR: Float = 0 { didSet { if levels.r != meterR { levels.r = meterR } } }

    private(set) var dev = AudioObjectID(kAudioObjectUnknown)
    private var sel: AudioObjectPropertySelector = 0
    private var listening: [(AudioObjectID, AudioObjectPropertyAddress, DispatchQueue, AudioObjectPropertyListenerBlock)] = []
    private lazy var volChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.heardVolume() }
    private lazy var muteChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.readMute() }
    private lazy var devChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.bind() }

    /// v26: every write of the device's volume and its listener run here, never on the main thread. In v25 the 60 Hz glide
    /// wrote the USB speakers' volume synchronously on the main thread every frame and the listener echoed each write back
    /// onto it: the cap moved only about 25 times a second, at 17/33/50/67 ms, with pauses up to 128 ms.
    private let volQ = DispatchQueue(label: "aam.volume", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: (AudioObjectID, AudioObjectPropertySelector, Float32)?   // the newest value asked for, not yet written
    // on volQ only:
    private var qDev = AudioObjectID(kAudioObjectUnknown), qSel: AudioObjectPropertySelector = 0
    private var recent: [(CFTimeInterval, Float)] = []          // what this app wrote in the last two seconds
    private var lastWrite: CFTimeInterval = 0
    /// v26, for GET /e16/log: device writes done (they are fewer than frames when the device is slow: newest value only)
    private(set) var writes = 0, echoes = 0, outside = 0

    /// 'vmvc': the device's main volume as macOS's volume keys see it (kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    static let virtualMain: AudioObjectPropertySelector = 0x766D_7663

    private static func addr(_ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func start() {
        var a = Master.addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, DispatchQueue.main, devChanged)
        bind()
    }

    /// (re)attach to the Mac's default output
    func bind() {
        for (o, a, q, b) in listening { var x = a; AudioObjectRemovePropertyListenerBlock(o, &x, q, b) }
        listening = []
        var d = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var a = Master.addr(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        if AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &d) != noErr { d = AudioObjectID(kAudioObjectUnknown) }
        dev = d
        sel = 0
        var vm = Master.addr(Master.virtualMain), vs = Master.addr(kAudioDevicePropertyVolumeScalar), mu = Master.addr(kAudioDevicePropertyMute)
        if d != kAudioObjectUnknown {
            if AudioObjectHasProperty(d, &vm) { sel = Master.virtualMain } else if AudioObjectHasProperty(d, &vs) { sel = kAudioDevicePropertyVolumeScalar }
        }
        let sd = d, ss = sel
        volQ.sync { self.qDev = sd; self.qSel = ss; self.recent = [] }
        var can: DarwinBoolean = false
        if sel != 0 {
            var va = Master.addr(sel)
            if AudioObjectIsPropertySettable(d, &va, &can) != noErr { can = false }
            AudioObjectAddPropertyListenerBlock(d, &va, volQ, volChanged); listening.append((d, va, volQ, volChanged))
        }
        let s = can.boolValue
        if s != settable { settable = s }
        var cm: DarwinBoolean = false
        if d != kAudioObjectUnknown, AudioObjectHasProperty(d, &mu) {
            if AudioObjectIsPropertySettable(d, &mu, &cm) != noErr { cm = false }
            AudioObjectAddPropertyListenerBlock(d, &mu, DispatchQueue.main, muteChanged); listening.append((d, mu, DispatchQueue.main, muteChanged))
        }
        if cm.boolValue != canMute { canMute = cm.boolValue }
        let n = d == kAudioObjectUnknown ? "" : Master.name(d)
        if n != device { device = n }
        if let v = deviceVolume() { vol = max(0, min(1, v)) }
        readMute()
    }

    static func name(_ d: AudioObjectID) -> String {
        var a = addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var u: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(d, &a, 0, nil, &size, &u) == noErr, let s = u else { return "" }
        return s.takeRetainedValue() as String
    }

    /// v26: the device's volume moved (on volQ). Its own echo is recognised by VALUE: the device answers what this app wrote,
    /// in its own steps, so a value within 0.02 of anything written in the last two seconds is ours (the ADAM D3V answers
    /// 0.4 with 0.3906 and 0.5 with 0.4944: its steps are in dB, not even; a volume key moves 0.0625).
    /// Anything else is another app (the volume keys, Control Centre, MIDI to Key Stroke). While this app is moving the
    /// volume (a glide, a drag: a write in the last 0.6 s) the fader does not jump to it: the window says "another app is
    /// changing the volume" (Mixer.conflict). When this app is still, the fader follows, as it always did.
    private func heardVolume() {
        guard qDev != kAudioObjectUnknown, qSel != 0 else { return }
        var a = Master.addr(qSel); var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(qDev, &a, 0, nil, &size, &v) == noErr else { return }
        let x = max(0, min(1, Float(v))), now = CACurrentMediaTime()
        recent.removeAll { now - $0.0 > 2 }
        if recent.contains(where: { abs($0.1 - x) <= 0.02 }) { echoes += 1; return }
        outside += 1
        if now - lastWrite < 0.6 {
            DispatchQueue.main.async { Mixer.shared.volumeConflict(x) }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, Mixer.glides[Master.id] == nil else { return }
            if abs(x - self.vol) > 0.0001 { self.vol = x }
        }
    }
    /// after a glide: the fader shows what the device really has (queued behind the last write)
    func read() {
        readMute()
        volQ.async { [weak self] in
            guard let self, self.qDev != kAudioObjectUnknown, self.qSel != 0 else { return }
            var a = Master.addr(self.qSel); var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(self.qDev, &a, 0, nil, &size, &v) == noErr else { return }
            let x = max(0, min(1, Float(v)))
            DispatchQueue.main.async { if Mixer.glides[Master.id] == nil, abs(x - self.vol) > 0.0001 { self.vol = x } }
        }
    }
    private func readMute() {
        guard dev != kAudioObjectUnknown else { return }
        var m = Master.addr(kAudioDevicePropertyMute); var mv = UInt32(0); var ms = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(dev, &m), AudioObjectGetPropertyData(dev, &m, 0, nil, &ms, &mv) == noErr {
            let on = mv != 0
            if on != mute { mute = on }
        } else if mute { mute = false }
    }

    /// the fader (a drag) or POST /master: the Mac's volume at once; a running E16 glide ends. Moving it while muted
    /// un-mutes, as Control Centre does.
    func set(vol v: Float) {
        Mixer.shared.stopMasterGlide()
        write(vol: v)
        if mute && v > 0 { set(mute: false) }
    }
    /// one write of the Mac's volume (the glide calls this every frame). v26: the fader moves at once; the device gets the
    /// newest value on volQ (a slow USB device never holds up the screen, and values it had no time for are skipped).
    func write(vol v: Float) {
        if Bench.on { vol = max(0, min(1, v)); return }          // v65: a stand-in, the Mac's volume is not the bench's
        guard settable, dev != kAudioObjectUnknown, sel != 0 else { return }
        let x = Float32(max(0, min(1, v)))
        if abs(Float(x) - vol) > 0.00001 { vol = Float(x) }
        lock.lock(); let idle = pending == nil; pending = (dev, sel, x); lock.unlock()
        guard idle else { return }
        volQ.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); let p = self.pending; self.pending = nil; self.lock.unlock()
            guard let p else { return }
            let (d, s, val) = p
            var y = val, a = Master.addr(s)
            let now = CACurrentMediaTime()
            self.recent.removeAll { now - $0.0 > 2 }
            self.recent.append((now, Float(y))); if self.recent.count > 240 { self.recent.removeFirst(self.recent.count - 240) }
            self.lastWrite = now
            if AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &y) == noErr { self.writes += 1 }
        }
    }
    /// what the device itself says now (for the log, and where a new glide starts), echoes included
    func deviceVolume() -> Float? {
        guard dev != kAudioObjectUnknown, sel != 0 else { return nil }
        var a = Master.addr(sel); var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr ? Float(v) : nil
    }
    func set(mute on: Bool) {
        if Bench.on { if canMute { mute = on }; return }
        guard canMute, dev != kAudioObjectUnknown else { return }
        var a = Master.addr(kAudioDevicePropertyMute); var v = UInt32(on ? 1 : 0)
        if AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr { mute = on }
    }

    var json: [String: Any] {
        ["db": Double(dbValue()), "boost_db": Double(boost), "volume": Double(vol), "mute": mute, "settable": settable, "can_mute": canMute,
         "device": device, "colour": Mixer.shared.rgb7(Master.id), "meter": [Double(meterL), Double(meterR)], "device_writes": writes, "echoes": echoes, "outside_changes": outside, "rack": MasterBus.shared.json]
    }
}
