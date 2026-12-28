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
    private(set) var used = 0.0                             // v92: input frames gone by since the last reset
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
        have = 16; pos = 8; used = 0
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
        used += p - pos; pos = p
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
    if n == 0 { c.empty = true }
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
    private var from = 0                      // v92: the ring frame the filters started with
    /// v92: asked while the ring is empty, chainInput answers "no more", and Apple's converter fills the block with the silence behind an end: the sound
    /// goes on whole, but later by that much for good (568 to 576 frames at 48 to 96 kHz, tests/latency/chain). Counted here, not cured.
    fileprivate var empty = false
    private var padded = 0.0, ahead = 0.0     // ahead: the ring frames the converter holds to look ahead, measured once at the start: so much silence it adds
    /// v92, reader's thread: which ring frame (since the ring was made) the next output frame is
    var at: Double { Double(from) + (micro.used - Double(MicroResampler.latency)) * inRate / outRate - padded }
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
        // nobody else has the ring yet: a block of silence is enough to see how far the converter looks ahead
        let some = min(ring.cap, 4096), was = ring.taken, probe = 32
        ring.write(inScratch, frames: some)
        let few = UnsafeMutablePointer<Float>.allocate(capacity: probe * 2); defer { few.deallocate() }
        let n = render(frames: probe, adj: 0, out: few)
        ahead = Double(ring.taken - was) - (Double(n) + 9) * inRate / outRate      // 9: what the micro-resampler takes beyond its own frames
        ring.clear(); reset()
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
            if self.empty { self.empty = false; self.padded = self.ahead }
            _ = st                                   // a dry input ends the call early: what k says is what was made
            return Int(k)
        }
    }
    /// after a dry run: the filters start clean (the output was faded to silence anyway)
    func reset() { if let c = conv { AudioConverterReset(c) }; micro.reset(); from = ring.taken; padded = 0; empty = false }
}

/// v52: the input side of RackResampler's converter. Out of data = the status 'dry!' (not end of stream), so the converter keeps its state.
let rackDry: OSStatus = 0x6472_7921
private func rackInput(_ conv: AudioConverterRef, _ packets: UnsafeMutablePointer<UInt32>, _ data: UnsafeMutablePointer<AudioBufferList>,
                       _ desc: UnsafeMutablePointer<UnsafeMutablePointer<AudioStreamPacketDescription>?>?, _ user: UnsafeMutableRawPointer?) -> OSStatus {
    guard let user = user else { packets.pointee = 0; return rackDry }
    let c = Unmanaged<RackResampler>.fromOpaque(user).takeUnretainedValue()
    let n = c.ring.read(c.scratch, frames: min(Int(packets.pointee), RackResampler.scratchFrames))
    packets.pointee = UInt32(n)
    data.pointee.mNumberBuffers = 1
    data.pointee.mBuffers.mNumberChannels = 2
    data.pointee.mBuffers.mDataByteSize = UInt32(n * 8)
    data.pointee.mBuffers.mData = UnsafeMutableRawPointer(c.scratch)
    return n == 0 ? rackDry : noErr
}

/// v52: a rate converter for a plugin rack, one thread only (the audio thread): push any number of frames in, pull any number out.
/// A short lead of silence sits in front, so a pull right after its push never runs dry; stereo interleaved Float32. No allocation
/// after init. Used twice per rack that converts: the channel's rate to the rack's, and back.
final class RackResampler {
    static let scratchFrames = 16384
    static let lead = 192                     // frames of silence at the input side: the converter's own look-ahead fits in it
    let ring = FrameRing(capacity: 65536)
    let inRate: Double, outRate: Double
    let scratch: UnsafeMutablePointer<Float>
    private var conv: AudioConverterRef?
    private(set) var short = 0                // pulls that could not be filled (counted, for GET /apps)
    init?(inRate: Double, outRate: Double) {
        guard inRate > 0, outRate > 0 else { return nil }
        self.inRate = inRate; self.outRate = outRate
        func fmt(_ r: Double) -> AudioStreamBasicDescription {
            AudioStreamBasicDescription(mSampleRate: r, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
                                        mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        }
        var i = fmt(inRate), o = fmt(outRate), c: AudioConverterRef?
        guard AudioConverterNew(&i, &o, &c) == noErr, let cc = c else { return nil }
        conv = cc
        var cx = UInt32(kAudioConverterSampleRateConverterComplexity_Normal)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterComplexity, 4, &cx)
        var ql = UInt32(kAudioConverterQuality_High)
        AudioConverterSetProperty(cc, kAudioConverterSampleRateConverterQuality, 4, &ql)
        scratch = .allocate(capacity: Self.scratchFrames * 2); scratch.initialize(repeating: 0, count: Self.scratchFrames * 2)
        reset()
    }
    deinit { if let c = conv { AudioConverterDispose(c) }; scratch.deallocate() }
    /// back to the start: the ring holds only the lead of silence
    func reset() {
        if let c = conv { AudioConverterReset(c) }
        ring.clear()
        for i in 0..<(Self.lead * 2) { scratch[i] = 0 }
        ring.write(scratch, frames: Self.lead)
    }
    func push(_ src: UnsafePointer<Float>, frames: Int) { ring.write(src, frames: frames) }
    /// exactly `frames` frames into dst; returns how many were real (the rest is silence)
    @discardableResult func pull(_ dst: UnsafeMutablePointer<Float>, frames: Int) -> Int {
        guard let c = conv, frames > 0 else { return 0 }
        var made = 0
        let me = Unmanaged.passUnretained(self).toOpaque()
        while made < frames {
            var k = UInt32(frames - made)
            var abl = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: k * 8, mData: UnsafeMutableRawPointer(dst + made * 2)))
            let st = AudioConverterFillComplexBuffer(c, rackInput, me, &k, &abl, nil)
            made += Int(k)
            if k == 0 || (st != noErr && st != rackDry) || (st == rackDry && ring.fill == 0) { break }
        }
        if made < frames { short &+= 1; for i in (made * 2)..<(frames * 2) { dst[i] = 0 } }
        return made
    }
}
