// Convert.swift (v51): the converting path. Used only when the sound arrives at a different rate than the speakers take
// (Rates.direct is false); with the same rate on both sides the sound goes the old way (Engine.build), untouched, no added delay.
//
//   app -> tap -> private aggregate clocked by the device the app plays into (rate IN)
//        -> rack + meters at IN (render / renderFX, so his plugins work at 96 kHz)
//        -> FrameRing (lock-free) -> RateChain (Resample.swift: Apple's AudioConverter at a FIXED ratio, Mastering, Max,
//           then our own MicroResampler with the tiny drift ratio) -> the output device's own IOProc (rate OUT)
//
// Audio threads: nothing allocated, no lock. The ring's fill drives DriftPI (Logic.swift, within +-200 ppm): a slow change of the
// resampler's step, never a dropped or doubled sample, and Apple's converter is never asked to change its ratio (corrected 16.12.2026,
// a click was possible). Dry ring = short fade, silence, wait for the refill, fade in; counted.
// Threads: counters (dryCount, overruns, adjNow) are plain numbers written by one audio thread and only read by the screen.
// What only a test on the Mac can prove is in TAKEOVER.md, section v51.
import Foundation
import CoreAudio
import AudioToolbox

/// v92 (AAM-N3): what a ring between two audio callbacks adds, read and not computed, for how full it stands is another at every start. The writer
/// notes when the ring's frame 0 would have sounded from its own device, the reader when a frame really sounds. Plain numbers, one writer each.
final class RingClock {
    private static let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e9 }()
    private var zero = Double.nan, seconds = Double.nan
    var late: Double? { let s = seconds; return s.isNaN ? nil : s }
    /// writer's audio thread, before it writes: `at` = the ring frame the block starts with
    @inline(__always) func wrote(_ at: Int, _ rate: Double, _ t: UnsafePointer<AudioTimeStamp>) { zero = Double(t.pointee.mHostTime) * Self.tick - Double(at) / rate }
    /// reader's audio thread: the first frame of its block is ring frame `at`
    @inline(__always) func sounds(_ at: Double, _ rate: Double, _ t: UnsafePointer<AudioTimeStamp>) { seconds = Double(t.pointee.mHostTime) * Self.tick - at / rate - zero }
}

final class RateBridge {
    static let scratchFrames = 16384           // the aggregate's block at the input rate (push); the output block limit is RateChain.maxBlock
    let ring: FrameRing
    let inRate: Double, outRate: Double
    let outDev: AudioObjectID
    private let outScratch: UnsafeMutablePointer<Float>, capScratch: UnsafeMutablePointer<Float>     // allocated here, never on an audio thread
    private let chain: RateChain
    private var pi = DriftPI()
    private var gate = Underrun()
    private var proc: AudioDeviceIOProcID?
    private let q = DispatchQueue(label: "mixer.bridge", qos: .userInteractive)
    var target: Int               // v71: follows the block (a plain number: the audio thread reads it, the main thread writes it)
    var refit = false                          // v71: set on the main thread at a change of the block: the reader brings the ring to the new target
    // counters read by the screen (plain numbers, each written by one thread)
    private(set) var dryCount = 0
    private(set) var adjNow = 0.0
    var overruns = 0
    private let clock = RingClock()            // v92
    /// v92: how much later the sound is heard than it would be from the device the app plays into, read from both devices' time stamps
    var lateS: Double? { clock.late }
    var underruns: Int { dryCount }
    let ratioRefused = false                   // kept for the API: there is no ratio change on Apple's converter any more
    var adjPPM: Double { adjNow * 1e6 }
    var fill: Int { ring.fill }
    var inBlock: Double                        // both are changed by Latency.swift only
    init?(inRate: Double, outRate: Double, outDev: AudioObjectID, inBlock: Double) {
        guard inRate > 0, outRate > 0, outDev != kAudioObjectUnknown else { return nil }
        self.inRate = inRate; self.outRate = outRate; self.outDev = outDev; self.inBlock = inBlock
        target = Self.wait(inRate, outRate, inBlock, DevRate.block(outDev))
        ring = FrameRing(capacity: Int(inRate * 0.2))
        guard let ch = RateChain(ring: ring, inRate: inRate, outRate: outRate) else { return nil }
        chain = ch
        outScratch = .allocate(capacity: RateChain.maxBlock * 2); outScratch.initialize(repeating: 0, count: RateChain.maxBlock * 2)
        capScratch = .allocate(capacity: Self.scratchFrames * 2); capScratch.initialize(repeating: 0, count: Self.scratchFrames * 2)
    }
    deinit { stop(); outScratch.deallocate(); capScratch.deallocate() }

    /// v71: how full the ring is kept: 20 ms as always, and for blocks above 512 one block of each side and a quarter on top, or it would run dry
    static func wait(_ inRate: Double, _ outRate: Double, _ inBlock: Double, _ outBlock: Double) -> Int {
        let base = Int(inRate * 0.020)
        return max(inBlock, outBlock) <= 512 ? base : max(base, Int(1.25 * (inBlock + outBlock * inRate / outRate)))
    }
    /// the delay this path adds, in milliseconds
    var delayMs: Double {
        Rates.delayMs(fillFrames: Double(max(fill, target)), inRate: inRate, inBlock: inBlock, outBlock: DevRate.block(outDev), outRate: outRate,
                      converterLead: 64 + Double(MicroResampler.latency))
    }

    /// capture side (the aggregate's IOProc, input rate): the rack's result, stereo, from the buffers render wrote.
    /// The aggregate's own output is ALWAYS zeroed first (nothing goes back into the device the app plays into), whatever the block size.
    func push(_ outData: UnsafeMutablePointer<AudioBufferList>, _ t: UnsafePointer<AudioTimeStamp>) {
        let bl = UnsafeMutableAudioBufferListPointer(outData)
        var frames = 0
        for b in bl { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        let ok = frames > 0 && frames <= Self.scratchFrames
        var ch = 0
        let cap = capScratch
        for b in bl {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)), fr = min(frames, Int(b.mDataByteSize) / (4 * n))
            for k in 0..<n {
                if ok && ch < 2 { for i in 0..<fr { cap[i * 2 + ch] = d[i * n + k] } }
                for i in 0..<fr { d[i * n + k] = 0 }
                ch += 1
            }
        }
        guard ok else { overruns += 1; return }        // a block bigger than the scratch is dropped and counted, never half written
        if ch == 1 { for i in 0..<frames { cap[i * 2 + 1] = cap[i * 2] } }
        clock.wrote(ring.written, inRate, t)
        if ring.write(cap, frames: frames) < frames { overruns += 1 }
    }
    /// output side (the output device's own IOProc, output rate)
    private func pull(_ outData: UnsafeMutablePointer<AudioBufferList>, _ t: UnsafePointer<AudioTimeStamp>) {
        let bl = UnsafeMutableAudioBufferListPointer(outData)
        var frames = 0
        for b in bl { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0 else { return }
        var got = 0
        let ok = frames <= RateChain.maxBlock
        if ok {
            if refit {                          // too full: the oldest goes; too empty: silence until the target is there; then the usual fade in
                refit = false
                while ring.fill > target { if ring.read(outScratch, frames: min(ring.fill - target, RateChain.maxBlock)) == 0 { break } }
                chain.reset(); gate = Underrun(); pi = DriftPI()
            }
            let dt = Double(frames) / outRate
            let adj = pi.update(fill: Double(ring.fill), target: Double(target), rate: inRate, dt: dt)
            adjNow = adj
            if gate.play(fill: ring.fill, need: chain.ringNeed(frames: frames, adj: adj), target: target) {
                clock.sounds(chain.at, inRate, t)
                got = chain.render(frames: frames, adj: adj, out: outScratch)
                if got < frames { gate.ranDry(); chain.reset(); dryCount += 1 }
            }
            gate.shape(outScratch, got: got, want: frames)
        }
        var ch = 0
        for b in bl {
            guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = max(1, Int(b.mNumberChannels)), fr = min(frames, Int(b.mDataByteSize) / (4 * n))
            for k in 0..<n {
                if ok && ch < 2 { for i in 0..<fr { d[i * n + k] = outScratch[i * 2 + ch] } } else { for i in 0..<fr { d[i * n + k] = 0 } }
                ch += 1
            }
        }
    }

    func start() -> OSStatus {
        var p: AudioDeviceIOProcID?
        var st = AudioDeviceCreateIOProcIDWithBlock(&p, outDev, q) { [unowned self] _, _, _, outData, t in self.pull(outData, t) }
        guard st == noErr, let pp = p else { return st }
        proc = pp
        st = AudioDeviceStart(outDev, pp)
        if st != noErr { AudioDeviceDestroyIOProcID(outDev, pp); proc = nil }
        return st
    }
    func stop() {
        if let p = proc { AudioDeviceStop(outDev, p); AudioDeviceDestroyIOProcID(outDev, p); proc = nil }
    }
}
