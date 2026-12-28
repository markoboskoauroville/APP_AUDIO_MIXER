// main.swift (v92, AAM-N3): the converter without a device: a pulse at a known frame of the ring, where does it come out, and does RateChain.at name
// that frame, also after the ring was empty for a moment? Compiled with app/Resample.swift and app/Logic.swift (run.sh). exit 0 = green
import Foundation
var bad = 0
func run(_ inB: Int, _ outB: Int, _ target: Int, _ outR: Double) {
    let ring = FrameRing(capacity: 9600), c = RateChain(ring: ring, inRate: 48000, outRate: outR)!
    var w = ring.written; let pulse = w + 24000, buf = UnsafeMutablePointer<Float>.allocate(capacity: 40000), o = UnsafeMutablePointer<Float>.allocate(capacity: 40000)
    func push(_ n: Int) { for i in 0..<n { let v: Float = w + i == pulse ? 1 : 0; buf[i*2] = v; buf[i*2+1] = v }; ring.write(buf, frames: n); w += n }
    push(700); while ring.fill > 0 { ring.read(buf, frames: ring.fill) }; c.reset()
    while ring.fill < target { push(inB) }
    var out = 0, least = 99999, best = (Float(0), 0.0), short = 0, need = 0.0
    while Double(out) < outR {
        let at = c.at, got = c.render(frames: outB, adj: 0, out: o); if got < outB { short += 1 }
        for i in 0..<got where abs(o[i*2]) > best.0 { best = (abs(o[i*2]), at + Double(i) * 48000 / outR) }
        least = min(least, ring.fill); out += outB; need += Double(outB) * 48000 / outR
        while need >= Double(inB) { push(inB); need -= Double(inB) }
    }
    let ok = abs(best.1 - Double(pulse)) <= 12; if !ok { bad += 1 }
    print("\(ok ? "ok   " : "FAIL ") 48000 to \(Int(outR)), blocks \(inB) and \(outB), target \(target): the pulse of ring frame \(pulse) is named \(best.1) (least fill \(least), short blocks \(short))")
}
for r in [96000.0, 44100, 88200] { for (a, b, t) in [(128, 128, 960), (512, 512, 960), (2048, 2048, 3840), (128, 128, 300), (512, 512, 600), (512, 512, 520)] { run(a, b, t, r) } }
print(bad == 0 ? "GREEN" : "RED: \(bad) failed"); exit(bad == 0 ? 0 : 1)
