// Devices.swift (AAM-IO0): what CoreAudio SAYS about every output device. Reads only: opens no device, plays nothing, sets nothing.
import Foundation
import CoreAudio
import AVFoundation
func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ sc: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ z: T) -> T? {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: sc, mElement: 0), v = z, n = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr ? v : nil
}
func str(_ o: AudioObjectID, _ s: AudioObjectPropertySelector) -> String {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0), u: Unmanaged<CFString>?, n = UInt32(8)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &u) == noErr ? (u?.takeRetainedValue() as String? ?? "") : ""
}
func ids(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ sc: AudioObjectPropertyScope) -> [AudioObjectID] {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: sc, mElement: 0), n: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var l = [AudioObjectID](repeating: 0, count: Int(n) / 4); _ = AudioObjectGetPropertyData(o, &a, 0, nil, &n, &l); return l
}
let out = kAudioObjectPropertyScopeOutput, G = kAudioObjectPropertyScopeGlobal
print("microphone permission of this terminal (3 = allowed):", AVCaptureDevice.authorizationStatus(for: .audio).rawValue)
for d in ids(1, kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal) {
    let st = ids(d, kAudioDevicePropertyStreams, out); if st.isEmpty { continue }
    let run = get(d, kAudioDevicePropertyDeviceIsRunningSomewhere, G, UInt32(0)) ?? 0
    print(str(d, kAudioObjectPropertyName), "| uid", str(d, kAudioDevicePropertyDeviceUID), "| running", run, "| nominal", get(d, kAudioDevicePropertyNominalSampleRate, G, 0.0) ?? 0,
          "| actual", get(d, kAudioDevicePropertyActualSampleRate, G, 0.0) ?? 0, "| clock domain", get(d, kAudioDevicePropertyClockDomain, G, UInt32(0)) ?? 0,
          "| latency", get(d, kAudioDevicePropertyLatency, out, UInt32(0)) ?? 0, "+ stream", get(st[0], kAudioStreamPropertyLatency, G, UInt32(0)) ?? 0,
          "| safety", get(d, kAudioDevicePropertySafetyOffset, out, UInt32(0)) ?? 0, "| block", get(d, kAudioDevicePropertyBufferFrameSize, G, UInt32(0)) ?? 0)
}
