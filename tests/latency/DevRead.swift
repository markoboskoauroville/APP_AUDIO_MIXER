// DevRead.swift (AAM-N1): the test's OWN read of an output device. devread <frames> [uid]: asks the device for that block in THIS program
// (the block is kept per program, so nothing of anybody else changes), reads back what was granted, and the device's real rate.
import CoreAudio
import Foundation
func adr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0) }
var dev = AudioObjectID(0), n = UInt32(4)
if CommandLine.arguments.count > 2 {
    var a = adr(kAudioHardwarePropertyTranslateUIDToDevice), uid = CommandLine.arguments[2] as CFString
    _ = withUnsafePointer(to: &uid) { AudioObjectGetPropertyData(1, &a, UInt32(MemoryLayout<CFString>.size), $0, &n, &dev) }
} else { var a = adr(kAudioHardwarePropertyDefaultOutputDevice); AudioObjectGetPropertyData(1, &a, 0, nil, &n, &dev) }
var f = UInt32(CommandLine.arguments[1])!, fa = adr(kAudioDevicePropertyBufferFrameSize)
AudioObjectSetPropertyData(dev, &fa, 0, nil, 4, &f)
var got = UInt32(0), rate = 0.0, rn = UInt32(8), ra = adr(kAudioDevicePropertyNominalSampleRate)
AudioObjectGetPropertyData(dev, &fa, 0, nil, &n, &got)
AudioObjectGetPropertyData(dev, &ra, 0, nil, &rn, &rate)
print("{\"frames\": \(got), \"rate\": \(rate)}")
