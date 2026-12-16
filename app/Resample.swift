// Resample.swift (v51, corrected the same day): the two stages of the converting path, with no window and no device in them, so the
// workflow can test them offline (tests/logic/main.swift, compiled together with Logic.swift).
//
//   FrameRing (input rate) -> Apple's AudioConverter, FIXED ratio in -> out, Mastering, quality Max   (stage A)
//                          -> MicroResampler, ratio 1 + adj, |adj| <= 200 ppm, 16-point Kaiser sinc  (stage B, ours)
//
// Why two stages: nobody has proven that Apple's converter accepts a new input rate (kAudioConverterCurrentInputStreamDescription) while
// it runs and keeps its filter state; a click from the drift correction would be heard. So Apple's converter never changes its ratio,
// and the tiny drift correction is done by our own interpolator, which is continuous by construction (the weights move smoothly with
// the fractional position). Nothing is allocated and no lock is taken after init.
import Foundation
import AudioToolbox

/// A fractional-delay interpolator for stereo interleaved floats. Output frame j reads the input at position p_j, p_{j+1} = p_j + step,
/// step = 1 + adj (more than 1 = takes the input in faster). 16 taps (8 each side), Kaiser window (beta 9), 512 table rows with linear
/// blending between two rows, every row normalised to a gain of 1 at DC. step 1.0 exactly: a pure delay of `latency` frames.
final class MicroResampler {
    static let taps = 16, rows = 512, latency = 8
    private let table: UnsafeMutablePointer<Float>          // (rows + 2) x taps
    private let coef: UnsafeMutablePointer<Float>           // the blended row of one output frame
    private let mid: UnsafeMutablePointer<Float>            // the input stream: [history ... new frames], stereo
    let midCap: Int
    private var have = 0
    private var pos = 0.0
    init(maxBlock: Int) {
        midCap = maxBlock + 64
        table = .allocate(capacity: (Self.rows + 2) * Self.taps)
        coef = .allocate(capacity: Self.taps); coef.initialize(repeating: 0, count: Self.taps)
        mid = .allocate(capacity: midCap * 2); mid.initialize(repeating: 0, count: midCap * 2)
        func i0(_ x: Double) -> Double { var s = 1.0, t = 1.0, k = 1.0; while t > 1e-14 * s { t *= (x / (2 * k)) * (x / (2 * k)); s += t; k += 1 }; return s }
        let beta = 9.0, norm = i0(beta)
        for r in 0..<(Self.rows + 2) {
            let f = Double(r) / Double(Self.rows)
            var sum = 0.0, row = [Double](repeating: 0, count: Self.taps)
            for k in 0..<Self.taps {
                let t = Double(k - 7) - f
                let s = abs(t) < 1e-12 ? 1.0 : sin(Double.pi * t) / (Double.pi * t)
                let u = max(0, 1 - (t / 8) * (t / 8))
                row[k] = s * i0(beta * u.squareRoot()) / norm; sum += row[k]
            }
            for k in 0..<Self.taps { table[r * Self.taps + k] = Float(row[k] / sum) }
        }
        reset()
    }
    deinit { table.deallocate(); coef.deallocate(); mid.deallocate() }
    /// back to the start (silence in the history); the reader side only
    func reset() {
        for i in 0..<(midCap * 2) { mid[i] = 0 }
        have = 16; pos = 8
    }
    /// `frames` output frames into `out`. `source(dst, n)` gives up to n new input frames (stereo) and returns how many it gave.
    /// Returns how many output frames could be made (fewer than `frames` only when the source ran dry).
    func process(frames: Int, step: Double, out: UnsafeMutablePointer<Float>, source: (UnsafeMutablePointer<Float>, Int) -> Int) -> Int {
        guard frames > 0, frames + 64 <= midCap, step > 0.99, step < 1.01 else { return 0 }
        let last = Int(pos + Double(frames - 1) * step) + 9          // one frame of margin: the sum below and this product may round apart
        let need = last + 1 - have
        if need > 0 {
            guard have + need <= midCap else { return 0 }
            let n = source(mid + have * 2, need)
            have += max(0, min(n, need))
        }
        var m = 0, p = pos
        while m < frames {
            let i = Int(p)
            if i + 8 >= have { break }
            let a = (p - Double(i)) * Double(Self.rows), r = Int(a), b = Float(a - Double(r))
            let t0 = table + r * Self.taps, t1 = t0 + Self.taps
            var l: Float = 0, rr: Float = 0
            let x = mid + (i - 7) * 2
            for k in 0..<Self.taps {
                let c = t0[k] + b * (t1[k] - t0[k])
                l += c * x[k * 2]; rr += c * x[k * 2 + 1]
            }
            out[m * 2] = l; out[m * 2 + 1] = rr
            p += step; m += 1
        }
        pos = p
        let drop = Int(pos) - 8
        if drop > 0 {
            let keep = have - drop
            if keep > 0 { memmove(mid, mid + drop * 2, keep * 2 * MemoryLayout<Float>.size) }
            have = max(0, keep); pos -= Double(drop)
        }
        return m
    }
}

private func chainInput(_ conv: AudioConverterRef, _ packets: UnsafeMutablePointer<UInt32>, _ data: UnsafeMutablePointer<AudioBufferList>,
                        _ desc: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    guard let user = user else { packets.pointee = 0; return noErr }
    let c = Unmanaged<RateChain>.fromOpaque(user).takeUnretainedValue()
    let n = c.ring.read(c.inScratch, frames: min(Int(packets.pointee), RateChain.inScratchFrames))
    packets.pointee = UInt32(n)
    data.pointee.mNumberBuffers = 1
    data.pointee.mBuffers.mNumberChannels = 2
    data.pointee.mBuffers.mDataByteSize = UInt32(n * 8)
    data.pointee.mBuffers.mData = UnsafeMutableRawPointer(c.inScratch)
    return noErr
}

/// stage A + stage B on a ring: what RateBridge does on the output device's IOProc, without the device
final class RateChain {
    static let inScratchFrames = 16384
    static let maxBlock = 8192                // output frames in one block; a device asking for more gets silence
    let ring: FrameRing
    let inRate: Double, outRate: Double
    let inScratch: UnsafeMutablePointer<Float>
    private var conv: AudioConverterRef?
    private let micro: MicroResampler
    init?(ring: FrameRing, inRate: Double, outRate: Double) {
        guard inRate > 0, outRate > 0 else { return nil }
        self.ring = ring; self.inRate = inRate; self.outRate = outRate
        func fmt(_ r: Double) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(mSampleRate: r, mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagsNativeFloatPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        }
        var i = fmt(inRate), o = fmt(outRate), c: AudioConverterRef?
        guard AudioConverterNew(&i, &o, &c) == noErr, let cc = c else { return nil }
        conv = cc
        var cx = UInt32(kAudioConverterSampleRateConverterComplexity_Mastering)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterComplexity, 4, &cx)
        var ql = UInt32(kAudioConverterQuality_Max)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterQuality, 4, &ql)
        inScratch = .allocate(capacity: Self.inScratchFrames * 2); inScratch.initialize(repeating: 0, count: Self.inScratchFrames * 2)
        micro = MicroResampler(maxBlock: Self.maxBlock)
    }
    deinit { if let c = conv { AudioConverterDispose(c) }; inScratch.deallocate() }
    /// the ring frames one output block of `frames` needs at this ratio (plus a little for the converter's own lead)
    func ringNeed(frames: Int, adj: Double) -> Int { Int((Double(frames) * (1 + adj) * inRate / outRate).rounded(.up)) + 2 }
    /// `frames` output frames at the output rate; fewer only when the ring ran dry. adj within ±200 ppm.
    func render(frames: Int, adj: Double, out: UnsafeMutablePointer<Float>) -> Int {
        guard let c = conv else { return 0 }
        let me = Unmanaged.passUnretained(self).toOpaque()
        return micro.process(frames: frames, step: 1 + adj, out: out) { dst, n in
            var k = UInt32(n)
            var abl = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(n * 8), mData: UnsafeMutableRawPointer(dst)))
            let st = AudioConverterFillComplexBuffer(c, chainInput, me, &k, &abl, nil)
            _ = st                                   // a dry input ends the call early: what k says is what was made
            return Int(k)
        }
    }
    /// after a dry run: the filters start clean (the output was faded to silence anyway)
    func reset() { if let c = conv { AudioConverterReset(c) }; micro.reset() }
}
