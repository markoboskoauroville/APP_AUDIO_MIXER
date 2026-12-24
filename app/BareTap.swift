// BareTap.swift (v58, MV1): processes WITHOUT a bundle id (python3.10 = the cloned voice, afplay, any command-line player).
// Measured 24.12.2026 on macOS 15.0, one change at a time: an aggregate with kAudioAggregateDeviceTapAutoStartKey true waits for the
// tapped process to start, and for a process whose CoreAudio object has an empty bundle id it never does: the same python binary in a
// bundle with an id gave 137 callbacks, without one 0, and 141 with the key false. So those get the key false. Such a device runs from
// AudioDeviceStart on, sound or no sound, which would keep the output device (and the Mac) awake for the voice server that never
// quits: it is started when the process sounds and stopped five seconds after. While it stands still nothing is muted (.mutedWhenTapped).
import AppKit
import CoreAudio

enum BareTap {
    static let hold = 5.0
    private static func read(_ o: AudioObjectID, _ sel: AudioObjectPropertySelector, _ v: UnsafeMutableRawPointer, _ size: Int) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var n = UInt32(size); return AudioObjectGetPropertyData(o, &a, 0, nil, &n, v) == noErr
    }
    static func bundleID(_ o: AudioObjectID) -> String {
        var u: Unmanaged<CFString>?
        guard read(o, kAudioProcessPropertyBundleID, &u, MemoryLayout<Unmanaged<CFString>?>.size), let s = u else { return "" }
        return s.takeRetainedValue() as String
    }
    static func sounds(_ o: AudioObjectID) -> Bool {
        var v: UInt32 = 0; return read(o, kAudioProcessPropertyIsRunningOutput, &v, 4) && v != 0
    }
    /// one process without an id is enough: with the key true its sound would never wake the device
    static func has(_ objs: [AudioObjectID]) -> Bool { objs.contains { bundleID($0).isEmpty } }

    /// every turn of the meter clock (40 ms), so a short line is caught; looks only at strips that have such a process
    static func turn(_ strips: [Strip]) {
        for s in strips where s.bare {
            guard let p = s.procID, s.aggID != kAudioObjectUnknown else { continue }
            if s.objects.contains(where: sounds) {
                s.bareSeen = Date()
                if !s.bareRuns {
                    s.dsp.cur = s.dsp.target
                    let st = AudioDeviceStart(s.aggID, p); s.bareRuns = true       // true also after an error: not tried 25 times a second
                    let why = st == noErr ? "" : "would not start (\(st))"
                    if s.error != why { s.error = why }
                }
            } else if s.bareRuns, Date().timeIntervalSince(s.bareSeen) > hold { AudioDeviceStop(s.aggID, p); s.bareRuns = false }
        }
    }

    // MARK: the test: AppAudioMixer --taptest <pid> <out.json> [kind] [auto | noauto] [muted]
    /// kind: mixdown (as a strip) | mono | stream (the process on stream 0 of the output) | others (all but the others) | global | stream-global
    /// Started as a second copy beside the running mixer (tests/bench/voice.py tap): no API, no strips, no preferences, nothing muted,
    /// silence out. The same aggregate and the same render as a strip, two seconds, then it writes what it saw and goes.
    static let test: (pid: pid_t, out: String)? = {
        let a = CommandLine.arguments
        guard let k = a.firstIndex(of: "--taptest"), a.count > k + 2, let p = pid_t(a[k + 1]) else { return nil }
        return (p, a[k + 2])
    }()
    static func runTest(_ pid: pid_t, _ out: String) {
        NSApp.setActivationPolicy(.prohibited)
        func end(_ r: [String: Any]) -> Never {
            try? JSONSerialization.data(withJSONObject: r).write(to: URL(fileURLWithPath: out), options: .atomic); exit(0)
        }
        guard let o = Mixer.processObjects().first(where: { var p = pid_t(0); return read($0, kAudioProcessPropertyPID, &p, 4) && p == pid }) else { end(["error": "no audio object"]) }
        let more = Array(CommandLine.arguments.drop { $0 != "--taptest" }.dropFirst(3)), kind = more.first ?? "mixdown"
        let bare = more.contains("auto") ? false : more.contains("noauto") ? true : has([o]), clock = Mixer.defaultOutputUID(), d = DSP()
        let others = Mixer.processObjects().filter { $0 != o }
        let desc: CATapDescription
        switch kind {
        case "mono": desc = CATapDescription(monoMixdownOfProcesses: [o])
        case "stream": desc = CATapDescription(processes: [o], deviceUID: clock, stream: 0)
        case "others": desc = CATapDescription(stereoGlobalTapButExcludeProcesses: others)
        case "global": desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        case "stream-global": desc = CATapDescription(excludingProcesses: others, deviceUID: clock, stream: 0)
        default: desc = CATapDescription(stereoMixdownOfProcesses: [o])
        }
        desc.uuid = UUID(); desc.name = "AAM taptest"; desc.isPrivate = true; desc.muteBehavior = more.contains("muted") ? .mutedWhenTapped : .unmuted
        var t = AudioObjectID(0), a = AudioObjectID(0), p: AudioDeviceIOProcID?
        let s1 = AudioHardwareCreateProcessTap(desc, &t)
        let s2 = AudioHardwareCreateAggregateDevice(Mixer.aggregate(clock, desc.uuid.uuidString, autoStart: !bare) as CFDictionary, &a)
        d.inSkip = Mixer.inputBuffers(Mixer.device(uid: clock))
        let s3 = AudioDeviceCreateIOProcIDWithBlock(&p, a, DispatchQueue(label: "taptest", qos: .userInteractive)) { _, i, _, o, _ in
            Mixer.render(d, i, o)
            for b in UnsafeMutableAudioBufferListPointer(o) { if let m = b.mData { memset(m, 0, Int(b.mDataByteSize)) } }
        }
        let s4 = AudioDeviceStart(a, p)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if let p { AudioDeviceStop(a, p); AudioDeviceDestroyIOProcID(a, p) }
            AudioHardwareDestroyAggregateDevice(a); AudioHardwareDestroyProcessTap(t)
            end(["version": VERSION, "kind": kind, "bundle": bundleID(o), "auto_start": !bare, "status": [s1, s2, s3, s4].map(Int.init), "calls": d.calls, "peak": Double(d.rawPeak)])
        }
    }
}
