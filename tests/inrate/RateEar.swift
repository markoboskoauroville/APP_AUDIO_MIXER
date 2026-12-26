// RateEar.swift (AAM-R1): plays a 1 kHz sine into BlackHole 2ch at the rate the device has, and measures the frequency of what it hears.
// With the argument "listen" it plays nothing and hears BlackHole 16ch: the other side of the mixer's converter. Named arkaudiod (see ToneEar.swift).
// stdin: "go" = close the device and open it at its present rate (as a player does after a rate change), "read" = the last second heard.
import Foundation
import CoreAudio
func say(_ o: [String: Any]) { print(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)); fflush(stdout) }
func adr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0) }
func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ z: T) -> T { var a = adr(s), v = z, n = UInt32(MemoryLayout<T>.size); AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v); return v }
let plays = !CommandLine.arguments.contains("listen")
var ua = adr(kAudioHardwarePropertyTranslateUIDToDevice), uid = (plays ? "BlackHole2ch_UID" : "BlackHole16ch_UID") as CFString, dev = AudioObjectID(0), un = UInt32(4)
_ = withUnsafePointer(to: &uid) { AudioObjectGetPropertyData(1, &ua, UInt32(MemoryLayout<CFString>.size), $0, &un, &dev) }
guard dev != 0, dev != get(1, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), dev != get(1, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0))
else { say(["error": "BlackHole is missing, or it is a default device of the Mac: not run"]); exit(2) }
var rate = 0.0, p: AudioDeviceIOProcID?, lock = os_unfair_lock_s(), heard: [Float] = [], at = 0, full = false
let q = DispatchQueue(label: "ear", qos: .userInteractive)
func go() -> OSStatus {
    if let x = p { AudioDeviceStop(dev, x); AudioDeviceDestroyIOProcID(dev, x); p = nil; q.sync {} }
    rate = get(dev, kAudioDevicePropertyNominalSampleRate, 0.0); let hz = rate, n1 = Int(rate)
    os_unfair_lock_lock(&lock); heard = [Float](repeating: 0, count: n1); at = 0; full = false; os_unfair_lock_unlock(&lock)
    let st = AudioDeviceCreateIOProcIDWithBlock(&p, dev, q) { _, inD, _, outD, outT in
        let i = inD.pointee.mBuffers, o = outD.pointee.mBuffers
        if let d = o.mData?.assumingMemoryBound(to: Float.self) {
            let c = Int(o.mNumberChannels), n = Int(o.mDataByteSize) / 4 / c, t0 = Int(outT.pointee.mSampleTime)
            for f in 0..<n { let v = plays ? Float(0.05 * sin(2 * .pi * 1000 * Double((t0 + f) % n1) / hz)) : 0; for k in 0..<c { d[f * c + k] = k < 2 ? v : 0 } }
        }
        if let d = i.mData?.assumingMemoryBound(to: Float.self) {
            let c = Int(i.mNumberChannels), n = Int(i.mDataByteSize) / 4 / c
            os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
            for f in 0..<n { heard[at] = d[f * c]; at += 1; if at == n1 { at = 0; full = true } }
        }
    }
    return st == noErr ? AudioDeviceStart(dev, p) : st
}
/// upward zero crossings with the point between two samples; a wrong rate anywhere moves the number by percents
func measure() -> [String: Any] {
    os_unfair_lock_lock(&lock); let h = full ? Array(heard[at...] + heard[..<at]) : []; os_unfair_lock_unlock(&lock)
    var first = -1.0, last = 0.0, n = 0
    for i in 1..<max(1, h.count) where h[i - 1] < 0 && h[i] >= 0 {
        let x = Double(i) - Double(h[i] / (h[i] - h[i - 1])); if first < 0 { first = x } else { n += 1 }; last = x
    }
    return ["hz": n > 0 ? Double(n) * rate / (last - first) : 0, "peak": Double(h.map(abs).max() ?? 0), "rate": rate, "now": get(dev, kAudioDevicePropertyNominalSampleRate, 0.0)]
}
guard go() == noErr else { say(["error": "the device would not start"]); exit(2) }
say(["ready": true, "pid": Int(getpid()), "rate": rate, "block": 0])
while let l = readLine() { if l == "go" { say(["ok": go() == noErr, "rate": rate]) } else if l == "read" { say(measure()) } }
if let x = p { AudioDeviceStop(dev, x) }; exit(0)
