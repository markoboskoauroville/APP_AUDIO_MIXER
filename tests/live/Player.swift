// AAM Tone: a player WITH a bundle id, so a tap can hear it (python and afplay have none: calls 0). args: seconds, dB of the tone, [sound file] [--aam-test: the mixer drops its strip when it ends]
import AVFoundation
let s = Double(CommandLine.arguments.dropFirst().first ?? "8")!, db = Double(CommandLine.arguments.dropFirst(2).first ?? "-34")!
if CommandLine.arguments.count > 3 { let p = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: CommandLine.arguments[3])); p.play(); Thread.sleep(forTimeInterval: s); exit(0) }
let e = AVAudioEngine(), f = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
var ph = 0.0; let a = Float(pow(10, db / 20))
let n = AVAudioSourceNode(format: f) { _, _, c, l in
    let b = UnsafeMutableAudioBufferListPointer(l)
    for i in 0..<Int(c) { let v = a * Float(sin(ph)); ph += 2 * .pi * 1000 / 48000; for x in b { x.mData!.assumingMemoryBound(to: Float.self)[i] = v } }
    return noErr }
e.attach(n); e.connect(n, to: e.mainMixerNode, format: f); try e.start(); Thread.sleep(forTimeInterval: s)
