// ToneEar.swift (AAM-L1): plays into BlackHole 2ch and hears what comes back from it, in ONE IOProc, so both sides are on one sample clock.
// Left: a 440 Hz sine whose phase is the device's own sample time; right: one pulse a second. While a mixer taps this process its own sound is
// muted at the source: what comes back is the mixer's. A break in the sine = a dropout; the pulse's way = the latency, in samples.
// Built with a bundle id and named arkaudiod: the installed mixer never taps that name (Engine.swift, routers), so nothing reaches a speaker.
// stdin: "mark" = forget the numbers, "read" = one line of JSON, end of input = quit.
import Foundation
import CoreAudio
setvbuf(stdout, nil, _IOLBF, 0)
func say(_ o: [String: Any]) { print(String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self)); fflush(stdout) }
func adr(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress { AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0) }
func get<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ z: T) -> T { var a = adr(s), v = z, n = UInt32(MemoryLayout<T>.size); AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v); return v }
var ua = adr(kAudioHardwarePropertyTranslateUIDToDevice), uid = (ProcessInfo.processInfo.environment["EAR_UID"] ?? "BlackHole2ch_UID") as CFString, dev = AudioObjectID(0), un = UInt32(4)
_ = withUnsafePointer(to: &uid) { AudioObjectGetPropertyData(1, &ua, UInt32(MemoryLayout<CFString>.size), $0, &un, &dev) }
let def = get(1, kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0)), rate = get(dev, kAudioDevicePropertyNominalSampleRate, 0.0)
guard dev != 0, dev != def, rate > 0 else { say(["error": "no BlackHole 2ch, or it is the default output: not run"]); exit(2) }
if let v = ProcessInfo.processInfo.environment["EAR_BLOCK"].flatMap(UInt32.init) { var a = adr(kAudioDevicePropertyBufferFrameSize), n = v; AudioObjectSetPropertyData(dev, &a, 0, nil, 4, &n) }      // this program's own block
let see = Float(ProcessInfo.processInfo.environment["EAR_SEE"] ?? "") ?? 0.02      // a device whose own volume is low (BlackHole 16ch) gives the pulse back smaller
let amp = 0.05, w = 2 * Double.pi * 440 / rate, k2 = 2 * cos(w), sec = Int(rate)
struct Heard { var frames = 0, breaks = 0, silent = 0, worst = 0.0, own = 0, late: [Int: Int] = [:], noPulse = 0, peak = 0.0 }
var h = Heard(), y1 = 0.0, y2 = 0.0, hold = 0, next = -1.0, seenAt = -1, wantMark = false, lock = os_unfair_lock_s()
// v92 (AAM-N3): EAR_HEAR=<uid>: what comes back is heard on ANOTHER device (the mixer's converter lies between them), by a second process of this
// program (one process on both would be taken for a player into both). Two sample clocks, so the pulse is played at every whole second of host time
// and its way is the rest of the second at which it is heard.
let env = ProcessInfo.processInfo.environment, tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
let apart = env["EAR_HEAR"] != nil, hears = env["EAR_ROLE"] == "hear"
var other: Process?, toOther = Pipe(), fromOther = Pipe()
if apart, !hears {
    let c = Process(); c.executableURL = Bundle.main.executableURL; c.environment = env.merging(["EAR_UID": env["EAR_HEAR"]!, "EAR_ROLE": "hear"]) { $1 }
    c.standardInput = toOther; c.standardOutput = fromOther; try! c.run(); other = c
}
func fromHim() -> String { var d = Data(); while let b = try? fromOther.fileHandleForReading.read(upToCount: 1), b.count == 1, b[0] != 10 { d.append(b) }; return String(decoding: d, as: UTF8.self) }
var seenHost = 0.0
var p: AudioDeviceIOProcID?
let st = AudioDeviceCreateIOProcIDWithBlock(&p, dev, DispatchQueue(label: "ear", qos: .userInteractive)) { _, inD, inT, outD, outT in
    os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
    if wantMark { h = Heard(); hold = 64; wantMark = false }
    let i = inD.pointee.mBuffers, o = outD.pointee.mBuffers
    let ot = Int(outT.pointee.mSampleTime), it = Int(inT.pointee.mSampleTime)
    if let d = o.mData?.assumingMemoryBound(to: Float.self) {
        let c = Int(o.mNumberChannels), n = Int(o.mDataByteSize) / 4 / c
        if next >= 0, outT.pointee.mSampleTime != next { h.own += 1; hold = 4096 }              // this player itself missed a turn: not the mixer's
        next = outT.pointee.mSampleTime + Double(n)
        for f in 0..<n { let t = ot + f; d[f * c] = Float(amp * sin(w * Double(t % (sec * 11)))); if c > 1 { d[f * c + 1] = t % sec == 0 ? 0.05 : 0 }
            if hears { d[f * c] = 0; if c > 1 { d[f * c + 1] = 0 } }
            else if apart, c > 1 { let q = Double(outT.pointee.mHostTime) * tick; d[f * c + 1] = floor(q + Double(f) / rate) != floor(q + Double(f - 1) / rate) ? 0.05 : 0 } }
    }
    if apart, !hears { return }
    if let d = i.mData?.assumingMemoryBound(to: Float.self) {
        let c = Int(i.mNumberChannels), n = Int(i.mDataByteSize) / 4 / c
        for f in 0..<n {
            let x = Double(d[f * c]), off = abs(x - (k2 * y1 - y2)); y2 = y1; y1 = x
            h.peak = max(h.peak, abs(x)); if x == 0 { h.silent += 1 }
            if hold > 0 { hold -= 1 } else if off > 2e-4 { h.breaks += 1; h.worst = max(h.worst, off); hold = 480 }
            if hears {
                let q = Double(inT.pointee.mHostTime) * tick + Double(f) / rate
                if c > 1, d[f * c + 1] > see, q > seenHost + 0.5 { seenHost = q; h.late[Int(((q - floor(q)) * rate).rounded()), default: 0] += 1 }
            } else if c > 1, d[f * c + 1] > see, it + f > seenAt + 100 { seenAt = it + f; h.late[(it + f) % sec, default: 0] += 1 }
        }
        h.frames += n
    }
}
guard st == noErr, env["EAR_HUSH"] != nil || AudioDeviceStart(dev, p) == noErr else { say(["error": "the device would not start"]); exit(2) }
say(["ready": true, "pid": Int(getpid()), "rate": rate, "block": Int(get(dev, kAudioDevicePropertyBufferFrameSize, UInt32(0)))])
if other != nil { _ = fromHim() }                      // his own "ready"
while let l = readLine() {
    if l == "hush" { AudioDeviceStop(dev, p); continue }
    if other != nil { toOther.fileHandleForWriting.write(Data((l + "\n").utf8)); if l == "read" { print(fromHim()); fflush(stdout) }; continue }
    os_unfair_lock_lock(&lock); let r = h; if l == "mark" { wantMark = true }; os_unfair_lock_unlock(&lock)
    if l == "read" {
        say(["seconds": Double(r.frames) / rate, "breaks": r.breaks, "worst": r.worst, "own_misses": r.own, "zeros": r.silent, "peak": r.peak,
             "latency": r.late.sorted { $0.value > $1.value }.map { [$0.key, $0.value] }, "rate": rate, "block": Int(get(dev, kAudioDevicePropertyBufferFrameSize, UInt32(0)))])
    }
}
if let other { try? toOther.fileHandleForWriting.close(); other.waitUntilExit() }
AudioDeviceStop(dev, p); exit(0)
