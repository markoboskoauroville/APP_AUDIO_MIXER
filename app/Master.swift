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
    @Published var vol: Float = 0                  // 0...1, the macOS volume
    @Published var mute = false
    @Published var settable = false                // the device has a volume this app can set
    @Published var canMute = false
    @Published var device = ""                     // the default output's name
    @Published var colour: [Int]? = UserDefaults.standard.array(forKey: "colour." + Master.id) as? [Int]
    @Published var meterL: Float = 0               // the loudest strip after its fader (what the mixer sends to the output)
    @Published var meterR: Float = 0

    private(set) var dev = AudioObjectID(kAudioObjectUnknown)
    private var sel: AudioObjectPropertySelector = 0
    private var listening: [(AudioObjectID, AudioObjectPropertyAddress)] = []
    private lazy var changed: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.read() }
    private lazy var devChanged: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.bind() }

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
        for (o, a) in listening { var x = a; AudioObjectRemovePropertyListenerBlock(o, &x, DispatchQueue.main, changed) }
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
        var can: DarwinBoolean = false
        if sel != 0 {
            var va = Master.addr(sel)
            if AudioObjectIsPropertySettable(d, &va, &can) != noErr { can = false }
            AudioObjectAddPropertyListenerBlock(d, &va, DispatchQueue.main, changed); listening.append((d, va))
        }
        let s = can.boolValue
        if s != settable { settable = s }
        var cm: DarwinBoolean = false
        if d != kAudioObjectUnknown, AudioObjectHasProperty(d, &mu) {
            if AudioObjectIsPropertySettable(d, &mu, &cm) != noErr { cm = false }
            AudioObjectAddPropertyListenerBlock(d, &mu, DispatchQueue.main, changed); listening.append((d, mu))
        }
        if cm.boolValue != canMute { canMute = cm.boolValue }
        let n = d == kAudioObjectUnknown ? "" : Master.name(d)
        if n != device { device = n }
        read()
    }

    static func name(_ d: AudioObjectID) -> String {
        var a = addr(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal)
        var u: Unmanaged<CFString>?; var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(d, &a, 0, nil, &size, &u) == noErr, let s = u else { return "" }
        return s.takeRetainedValue() as String
    }

    /// v23: until when a volume the device reports is our own write coming back (an echo), not a change from outside
    private var ownUntil: CFTimeInterval = 0
    /// what the device says now (called by the listeners too). While this app is writing (a glide, a drag) the device's
    /// answers are its echoes, in its own steps: they never move the fader back. A change from outside (keys, Control
    /// Centre) arrives when this app is not writing and moves the fader.
    func read() {
        guard dev != kAudioObjectUnknown else { return }
        if sel != 0, CACurrentMediaTime() > ownUntil {
            var a = Master.addr(sel); var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr {
                let x = max(0, min(1, Float(v)))
                if abs(x - vol) > 0.0001 { vol = x }
            }
        }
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
    /// one write of the Mac's volume as a float scalar (the glide calls this every frame)
    func write(vol v: Float) {
        guard settable, dev != kAudioObjectUnknown, sel != 0 else { return }
        var x = Float32(max(0, min(1, v)))
        var a = Master.addr(sel)
        ownUntil = CACurrentMediaTime() + 0.25
        if AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x) == noErr, abs(Float(x) - vol) > 0.00001 { vol = Float(x) }
    }
    /// what the device itself says now (for the log), echoes included
    func deviceVolume() -> Float? {
        guard dev != kAudioObjectUnknown, sel != 0 else { return nil }
        var a = Master.addr(sel); var v = Float32(0); var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(dev, &a, 0, nil, &size, &v) == noErr ? Float(v) : nil
    }
    func set(mute on: Bool) {
        guard canMute, dev != kAudioObjectUnknown else { return }
        var a = Master.addr(kAudioDevicePropertyMute); var v = UInt32(on ? 1 : 0)
        if AudioObjectSetPropertyData(dev, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &v) == noErr { mute = on }
    }

    var json: [String: Any] {
        ["volume": Double(vol), "percent": Int((vol * 100).rounded()), "mute": mute, "settable": settable, "can_mute": canMute,
         "device": device, "colour": Mixer.shared.rgb7(Master.id), "meter": [Double(meterL), Double(meterR)]]
    }
}
