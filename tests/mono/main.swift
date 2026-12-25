// v59 (AAM-W1): a plugin that takes no stereo, in the app's own chain (app/Chain.swift), with real units.
//   mono <rack> [aam|own|on]    rack: subtype:maker, comma separated, e.g. lpas:appl,NNRM:ksWV,lpas:appl
// aam = AAM's bypass, own = the unit's own bypass property, on = the unit works. Exit 0 = green, 1 = red, 3 = a unit is missing.
import AppKit
import AudioToolbox
setvbuf(stdout, nil, _IONBF, 0)
NSApplication.shared.setActivationPolicy(.prohibited)
var bad = 0
func yes(_ c: Bool, _ what: String) { if !c { bad += 1 }; print((c ? "ok    " : "FAIL  ") + what) }
func code(_ s: Substring) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
func db(_ x: Double) -> Double { (200 * log10(max(x, 1e-9))).rounded() / 10 }
let rack = CommandLine.arguments[1].split(separator: ","), mode = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "own"
let rate = 48000.0, n = 512
var units: [AudioUnit] = [], inputs: [FXInput] = [], keys: [FXKey?] = [], keep: [FXKey] = []
for r in rack {
    let p = r.split(separator: ":")
    var d = AudioComponentDescription(componentType: code("aufx"), componentSubType: code(p[0]), componentManufacturer: code(p[1]), componentFlags: 0, componentFlagsMask: 0)
    guard let c = AudioComponentFindNext(nil, &d) else { print("missing \(r)"); _exit(3) }
    var u: AudioUnit?
    guard AudioComponentInstanceNew(c, &u) == noErr, let unit = u else { print("will not open: \(r)"); _exit(3) }
    let i = FXInput(), k = FXKey(), st = FXStart.start(unit, i, k, rate)
    yes(st == noErr, "\(r) starts (\(st))")
    guard st == noErr else { continue }
    func channels(_ s: AudioUnitScope) -> UInt32 {
        var f = AudioStreamBasicDescription(), z = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, s, 0, &f, &z); return f.mChannelsPerFrame
    }
    let ci = channels(kAudioUnitScope_Input), co = channels(kAudioUnitScope_Output)
    print("info  \(r) runs \(ci) in \(co) out")
    if p[0] != "NNRM" { yes(ci == 2 && co == 2, "\(r) stays stereo") }
    if mode == "own" { var on = UInt32(1); print("info  own bypass set:", AudioUnitSetProperty(unit, kAudioUnitProperty_BypassEffect, kAudioUnitScope_Global, 0, &on, 4)) }
    var late: Float64 = 0, z = UInt32(8)
    if AudioUnitGetProperty(unit, kAudioUnitProperty_Latency, kAudioUnitScope_Global, 0, &late, &z) == noErr { i.late = Int((late * rate).rounded()) }
    if mode == "aam" { i.want = 0; i.wet = 0 }
    units.append(unit); inputs.append(i); keep.append(k); keys.append(FXStart.inputs(unit) >= 2 ? k : nil)
}
let chain = FXChain(units, inputs, rate, keys: keys)
var t = 0
/// a 1 kHz tone at these levels, 1.5 s; the level of the last half second on both sides
func tone(_ l: Double, _ r: Double) -> (Double, Double) {
    var sl = 0.0, sr = 0.0, c = 0
    for b in 0..<141 {
        for i in 0..<n { let s = sin(2 * Double.pi * 1000 * Double(t + i) / rate); chain.a0[i] = Float(l * s); chain.a1[i] = Float(r * s) }
        t += n; chain.run(n)
        if b >= 94 { for i in 0..<n { sl += Double(chain.res0[i] * chain.res0[i]); sr += Double(chain.res1[i] * chain.res1[i]); c += 1 } }
    }
    return (db(sqrt(2 * sl / Double(c)) / 0.25), db(sqrt(2 * sr / Double(c)) / 0.25))
}
let both = tone(0.25, 0.25)
if mode == "on" { print("info  tone on both sides, unit working: \(both) dB") } else { yes(abs(both.0) < 1 && abs(both.1) < 1, "tone on both sides comes out within 1 dB: \(both) dB") }
let left = tone(0.25, 0)
print("info  tone on the left only: \(left) dB")
if mode == "own" && rack.contains(where: { $0.hasPrefix("NNRM") }) { yes(abs(left.0 + 6) < 1 && abs(left.1 + 6) < 1, "left only: the middle, on both sides (-6 dB)") }
if mode == "aam" { yes(abs(left.0) < 1 && left.1 < -60, "left only, AAM's bypass: the stereo sound as it came") }
yes(chain.ok == 282 * units.count && !units.isEmpty, "every block rendered (\(chain.ok))")
yes(chain.bad == 0, "no error (bad \(chain.bad), last \(chain.lastErr))")
print(bad == 0 ? "passed" : "\(bad) FAILED"); _exit(bad == 0 ? 0 : 1)          // _exit: a WaveShell can crash on the way out
