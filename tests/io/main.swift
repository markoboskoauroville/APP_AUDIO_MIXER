// main.swift (AAM-IO0): one sum on TWO output devices at once, with the app's own RateBridge (app/Convert.swift, compiled in, not copied).
//   source -> output 1 (its own IOProc, the clock of the sum) and -> RateBridge -> output 2 (its own IOProc)
// Both devices are BlackHoles: what is played comes back on their inputs, so every pulse is timed on both, on the Mac's host clock.
// Sets no property of any device: not the default, not a rate, not a block. args: seconds, level (0 = silence), skew in ppm
import Foundation
import CoreAudio
import AudioToolbox

enum DevRate {      // the two reads Convert.swift asks of Rates.swift (that file needs the whole app)
    static func block(_ id: AudioObjectID) -> Double { var v = UInt32(0); return read(id, kAudioDevicePropertyBufferFrameSize, &v) ? Double(v) : 512 }
}
func read<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ v: inout T) -> Bool {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0), n = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &v) == noErr
}
func device(_ uid: String) -> AudioObjectID {
    var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
    var u = uid as CFString, d = AudioObjectID(0), n = UInt32(4)
    _ = withUnsafePointer(to: &u) { AudioObjectGetPropertyData(1, &a, UInt32(MemoryLayout<CFString>.size), $0, &n, &d) }
    return d
}
func defaultOut() -> AudioObjectID { var d = AudioObjectID(0); _ = read(1, kAudioHardwarePropertyDefaultOutputDevice, &d); return d }
func rate(_ d: AudioObjectID) -> Double { var r = 0.0; _ = read(d, kAudioDevicePropertyNominalSampleRate, &r); return r }
var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
let tick = Double(tb.numer) / Double(tb.denom) / 1e9

/// a pulse on an input: its centre, in seconds of the host clock
final class Ear {
    var at = [Double](repeating: 0, count: 4096), n = 0, sw = 0.0, st = 0.0, quiet = 0
    var h0 = 0.0, s0 = 0.0, h1 = 0.0, s1 = 0.0
    func hear(_ l: UnsafePointer<AudioBufferList>, _ t: UnsafePointer<AudioTimeStamp>, _ r: Double, _ floor: Float) {
        let b = l.pointee.mBuffers; guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { return }
        let c = Int(b.mNumberChannels), host = Double(t.pointee.mHostTime) * tick
        if h0 == 0 { h0 = host; s0 = t.pointee.mSampleTime }; h1 = host; s1 = t.pointee.mSampleTime
        guard floor > 0 else { return }
        for i in 0..<(Int(b.mDataByteSize) / 4 / c) {
            let x = Double(abs(d[i * c]))
            if x > Double(floor) { let w = x; sw += w; st += w * (host + Double(i) / r); quiet = 0 }
            else if sw > 0 { quiet += 1; if quiet > 400 { if n < at.count { at[n] = st / sw; n += 1 }; sw = 0; st = 0 } }
        }
    }
    var ppm: Double { ((s1 - s0) / (h1 - h0)) }
}
let A = CommandLine.arguments, secs = Double(A[1])!, level = Float(A[2])!, skew = Double(A[3])!
let d1 = device("BlackHole2ch_UID"), d2 = device("BlackHole16ch_UID"), def = defaultOut()
guard d1 != 0, d2 != 0, def != d1, def != d2 else { print("no two BlackHoles, or one of them is the default output: not run"); exit(2) }
let r1 = rate(d1), r2 = rate(d2)
guard let bridge = RateBridge(inRate: r1, outRate: r2, outDev: d2, inBlock: DevRate.block(d1)) else { print("no bridge"); exit(2) }
let e1 = Ear(), e2 = Ear()
let copy = UnsafeMutablePointer<Float>.allocate(capacity: 16384 * 2)
var frame = 0, owed = 0.0, maxGap = 0.0, lastHost = 0.0
let sigma = r1 * 0.00025, period = Int(r1)
var p1: AudioDeviceIOProcID?, p2: AudioDeviceIOProcID?
let q1 = DispatchQueue(label: "one", qos: .userInteractive), q2 = DispatchQueue(label: "two", qos: .userInteractive)
AudioDeviceCreateIOProcIDWithBlock(&p1, d1, q1) { _, inD, inT, outD, outT in
    e1.hear(inD, inT, r1, level / 20)
    let b = outD.pointee.mBuffers, c = Int(b.mNumberChannels), n = Int(b.mDataByteSize) / 4 / c
    let o = b.mData!.assumingMemoryBound(to: Float.self)
    var m = 0
    for i in 0..<n {
        let x = Double((frame + i) % period - period / 2) / sigma
        let v = level * Float(exp(-0.5 * x * x))
        for k in 0..<c { o[i * c + k] = k < 2 ? v : 0 }
        owed += 1 + skew * 1e-6                      // skew: output 2 gets that many more (or fewer) frames, as if output 1 ran fast
        while owed >= 1 { copy[m * 2] = v; copy[m * 2 + 1] = v; m += 1; owed -= 1 }
    }
    frame += n
    var l = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(m * 8), mData: copy))
    bridge.push(&l, outT)                                // push() zeroes what it is given: a copy, or output 1 falls silent
}
AudioDeviceCreateIOProcIDWithBlock(&p2, d2, q2) { _, inD, inT, _, _ in e2.hear(inD, inT, r2, level / 20) }
let s2 = bridge.start(), s1 = AudioDeviceStart(d1, p1), s3 = AudioDeviceStart(d2, p2)
print("start: output 1", s1, "output 2 (bridge)", s2, "ear 2", s3, "| rates", r1, r2, "| target", bridge.target, "| level", level, "| skew ppm", skew)
func strips() -> Int {      // the installed mixer, read only: a new strip = it hears us = stop
    guard let d = try? Data(contentsOf: URL(string: "http://127.0.0.1:8855/apps")!), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let a = j["apps"] as? [[String: Any]] else { return -1 }
    return a.filter { ($0["pids"] as? [Int] ?? []).contains(Int(getpid())) }.count
}
var t = 0.0, heard = 0
while t < secs {
    Thread.sleep(forTimeInterval: 1); t += 1
    heard = strips(); if heard > 0 { print("STOP: the installed mixer has a strip for this probe"); break }
    if Int(t) % 30 == 0 || t == secs {
        let k = min(e1.n, e2.n); var off = "-"
        if k > 0 { let a = e2.at[e2.n - 1], near = e1.at[0..<e1.n].min { abs($0 - a) < abs($1 - a) }!; off = String(format: "%.3f ms", (a - near) * 1000) }
        print(String(format: "%4.0f s  output 2 after output 1: ", t) + off, "| ring", bridge.fill, String(format: "| correction %.1f ppm", bridge.adjPPM), "| ran dry", bridge.underruns, "overruns", bridge.overruns); fflush(stdout)
    }
}
AudioDeviceStop(d1, p1); AudioDeviceStop(d2, p2); bridge.stop(); AudioDeviceDestroyIOProcID(d1, p1!); AudioDeviceDestroyIOProcID(d2, p2!)
var offs: [Double] = []
for i in 0..<e2.n { let a = e2.at[i]; if let near = e1.at[0..<e1.n].min(by: { abs($0 - a) < abs($1 - a) }), abs(a - near) < 0.4 { offs.append((a - near) * 1000) } }
print("pulses heard: output 1", e1.n, "output 2", e2.n)
if offs.count > 4 { let o = offs.dropFirst(2); print(String(format: "offset ms: first %.3f last %.3f min %.3f max %.3f", o.first!, o.last!, o.min()!, o.max()!)) }
print(String(format: "rate against the host clock: output 1 %.4f, output 2 %.4f, their drift %.3f ppm", e1.ppm, e2.ppm, (e2.ppm / r2 * r1 / e1.ppm - 1) * 1e6))
print("the mixer's strip for this probe:", heard, "(-1 = no answer) | default output unchanged:", defaultOut() == def, "| rates unchanged:", rate(d1) == r1 && rate(d2) == r2)
