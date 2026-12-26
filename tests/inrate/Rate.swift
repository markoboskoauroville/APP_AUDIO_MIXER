// Rate.swift (AAM-R1): what Audio MIDI Setup sees, without the mixer. rate <uid> = its nominal rate, the rates it offers, does it run, is it a default
// device; rate <uid> <hz> = set it, BlackHole only.  rate defaults = the default input and output with their rates.
import Foundation
import CoreAudio
func adr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0) }
func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ z: T) -> T { var a = adr(s), v = z, n = UInt32(MemoryLayout<T>.size); AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v); return v }
let di = get(1, kAudioHardwarePropertyDefaultInputDevice, AudioObjectID(0)), dn = get(1, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), a = CommandLine.arguments
func hz(_ d: AudioObjectID) -> Double { get(d, kAudioDevicePropertyNominalSampleRate, 0.0) }
var o: [String: Any] = ["in": Int(di), "in_rate": hz(di), "out": Int(dn), "out_rate": hz(dn)]
if a[1] != "defaults" {
    var ua = adr(kAudioHardwarePropertyTranslateUIDToDevice), uid = a[1] as CFString, d = AudioObjectID(0), un = UInt32(4)
    _ = withUnsafePointer(to: &uid) { AudioObjectGetPropertyData(1, &ua, UInt32(MemoryLayout<CFString>.size), $0, &un, &d) }
    if a.count > 2, a[1].hasPrefix("BlackHole"), d != di, d != dn, var v = Double(a[2]) {
        var r = adr(kAudioDevicePropertyNominalSampleRate); AudioObjectSetPropertyData(d, &r, 0, nil, 8, &v)
        for _ in 0..<40 where abs(hz(d) - v) > 0.5 { usleep(25000) }
    }
    var r = adr(kAudioDevicePropertyAvailableNominalSampleRates), n: UInt32 = 0; AudioObjectGetPropertyDataSize(d, &r, 0, nil, &n)
    var rs = [AudioValueRange](repeating: AudioValueRange(), count: Int(n) / 16); AudioObjectGetPropertyData(d, &r, 0, nil, &n, &rs)
    var v = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyVolumeDecibels, mScope: kAudioObjectPropertyScopeOutput, mElement: 0), db = Float(0), vn = UInt32(4)
    AudioObjectGetPropertyData(d, &v, 0, nil, &vn, &db); o["db"] = Double(db)
    o["rate"] = hz(d); o["offers"] = rs.map { [$0.mMinimum, $0.mMaximum] }; o["runs"] = get(d, kAudioDevicePropertyDeviceIsRunningSomewhere, UInt32(0)) != 0; o["default"] = d == di || d == dn
}
print(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self))
