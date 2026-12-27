// Chain.swift (v56): what the audio thread runs for one rack. FXInput, its callback and FXChain are v55's, moved here from Rack.swift so
// tests/logic can run them with real Audio Units; new are the sidechain (FXKey, its callback) and FXStart (it was Mixer.start).
import Foundation
import AVFoundation
import AudioToolbox

/// where an effect takes its input from: the chain points these at the buffers before each render.
/// v50: and how much of it is heard. The bypass is AAM's own, the same for every plugin: within 20 ms its sound is faded into the
/// sound that went in, delayed by the plugin's own latency, so nothing clicks or jumps in time.
/// v86: then it is not rendered any more (`rests`), only that delay goes on, and Mixer.setBypass takes its render resources away
/// (`shut`). Switched on it first runs unheard until its own delay is filled again (`warm`), then it is faded in.
final class FXInput {
    static let ring = 65536
    var in0: UnsafeMutablePointer<Float>?, in1: UnsafeMutablePointer<Float>?
    var want: Float = 1, wet: Float = 1            // 1 = the plugin, 0 = bypassed; wet follows want
    var late = 0                                   // the plugin's latency in samples
    var shut = false                               // v86, main thread: never render it, whatever the fade says (it is, or is about to be, uninitialized)
    private(set) var resting = false               // v86, audio thread: the last block did not render it
    private(set) var renders = 0                   // v86, audio thread: how often it was rendered
    private var warm = 0                           // v86, audio thread: frames it still runs unheard
    var chIn = 2, chOut = 2                        // v59: what the unit runs with (main thread, FXStart, before the chain has it)
    private let m0: UnsafeMutablePointer<Float>    // v59: the middle of the strip, for a unit that takes one channel
    private let r0: UnsafeMutablePointer<Float>, r1: UnsafeMutablePointer<Float>
    private var at = 0
    init() {
        m0 = .allocate(capacity: FXChain.cap); m0.initialize(repeating: 0, count: FXChain.cap)
        r0 = .allocate(capacity: FXInput.ring); r0.initialize(repeating: 0, count: FXInput.ring)
        r1 = .allocate(capacity: FXInput.ring); r1.initialize(repeating: 0, count: FXInput.ring)
    }
    deinit { m0.deallocate(); r0.deallocate(); r1.deallocate() }
    /// audio thread: what the unit reads in this block (at most FXChain.cap frames): both sides, or their middle
    @inline(__always) func give(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ n: Int) {
        if chIn == 1 { for i in 0..<n { m0[i] = 0.5 * (a[i] + b[i]) }; in0 = m0; in1 = m0 } else { in0 = a; in1 = b }
    }
    /// audio thread: what goes into the plugin is kept, before the plugin runs
    @inline(__always) func keep(_ a: UnsafePointer<Float>, _ b: UnsafePointer<Float>, _ n: Int) {
        let m = FXInput.ring - 1
        for i in 0..<n { r0[(at + i) & m] = a[i]; r1[(at + i) & m] = b[i] }
        at = (at + n) & m
    }
    /// audio thread, before the render: true = this block goes past the plugin
    @inline(__always) func rests(_ rate: Double) -> Bool {
        if shut || (want == 0 && wet == 0) { wet = 0; resting = true; return true }
        if resting { resting = false; warm = late + Int(rate * 0.05) }
        renders &+= 1
        return false
    }
    /// audio thread, instead of the render: what was kept, as late as the plugin would give it back
    @inline(__always) func pass(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ n: Int) {
        let m = FXInput.ring - 1, from = at - n - late + 2 * FXInput.ring
        for i in 0..<n { let j = (from + i) & m; a[i] = r0[j]; b[i] = r1[j] }
    }
    /// audio thread: the plugin's output, faded with what was kept
    @inline(__always) func mix(_ a: UnsafeMutablePointer<Float>, _ b: UnsafeMutablePointer<Float>, _ n: Int, _ rate: Double) {
        if warm > 0 { warm -= n; pass(a, b, n); return }
        let w0 = wet, w1 = Fade.next(w0, to: want, frames: n, rate: rate)
        wet = w1
        if w0 == 1 && w1 == 1 { return }
        let m = FXInput.ring - 1, from = at - n - late + 2 * FXInput.ring
        for i in 0..<n {
            let w = w0 + (w1 - w0) * Float(i) / Float(n), j = (from + i) & m
            a[i] = a[i] * w + r0[j] * (1 - w); b[i] = b[i] * w + r1[j] * (1 - w)
        }
    }
}
/// v56: a unit's second input, the sidechain. It always answers: the key when a source is set, else silence. A unit that has the input
/// but got no callback on it can take its host down (Mantra Resonance v12 did, exit 139).
final class FXKey {
    var able = false                               // the unit has the input and takes our sound on it (main thread, FXStart)
    var mono = false                               // the unit takes one channel only: the middle of both
    var reader: KeyReader?                         // nil = silence; set on the main thread, old ones are kept (Mixer.syncKeys)
    let k0: UnsafeMutablePointer<Float>, k1: UnsafeMutablePointer<Float>, zero: UnsafeMutablePointer<Float>
    var have = 0                                   // frames of the key in k0/k1 for the block being rendered
    var got: Float = 0, asked = false              // what was handed over in this block
    var peak: Float = 0, pulls = 0                 // for GET /apps: the last block, and in how many blocks the unit asked
    init() {
        func buf(_ n: Int) -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }
        k0 = buf(FXChain.cap); k1 = buf(FXChain.cap); zero = buf(FXChain.cap * 2)
    }
    deinit { k0.deallocate(); k1.deallocate(); zero.deallocate() }
    /// audio thread, around the unit's render: the ring goes on by one block, whether the unit asks for its key or not
    @inline(__always) func begin(_ frames: Int) {
        got = 0; asked = false
        guard let r = reader else { have = 0; return }
        r.read(k0, k1, frames: frames); have = frames
        if mono { for i in 0..<frames { k0[i] = 0.5 * (k0[i] + k1[i]) } }
    }
    @inline(__always) func end() { peak = got; if asked { pulls &+= 1 } }
}
let fxKeyProc: AURenderCallback = { refCon, _, _, _, frames, ioData in
    guard let io = ioData else { return noErr }
    let key = Unmanaged<FXKey>.fromOpaque(refCon).takeUnretainedValue()
    let l = UnsafeMutableAudioBufferListPointer(io), n = Int(frames), have = min(key.have, n)
    guard n <= FXChain.cap else { return kAudioUnitErr_TooManyFramesToProcess }
    key.asked = true
    if have == 0 {                                 // no source: silence in whatever format the bus has
        for c in 0..<l.count {
            if let p = l[c].mData { memset(p, 0, Int(l[c].mDataByteSize)) }
            else if Int(l[c].mDataByteSize) <= FXChain.cap * 8 { l[c].mData = UnsafeMutableRawPointer(key.zero) } else { return kAudioUnitErr_FormatNotSupported }
        }
        return noErr
    }
    var pk = key.got
    for c in 0..<l.count {                         // FXStart gave the bus one or two separate channels
        let s = c == 0 ? key.k0 : key.k1
        for i in 0..<have { let x = s[i]; let ax = x < 0 ? -x : x; if ax > pk { pk = ax } }
        if let p = l[c].mData { memcpy(p, s, have * 4); if have < n { memset(p + have * 4, 0, (n - have) * 4) } }
        else { if have < n { memset(s + have, 0, (n - have) * 4) }; l[c].mData = UnsafeMutableRawPointer(s) }
        l[c].mDataByteSize = UInt32(n * 4)
    }
    key.got = pk
    return noErr
}
let fxInputProc: AURenderCallback = { refCon, _, _, _, frames, ioData in
    guard let io = ioData else { return noErr }
    let inp = Unmanaged<FXInput>.fromOpaque(refCon).takeUnretainedValue()
    let l = UnsafeMutableAudioBufferListPointer(io)
    let bytes = Int(frames) * 4
    for c in 0..<min(2, l.count) {
        guard let s = c == 0 ? inp.in0 : inp.in1 else { continue }
        if let p = l[c].mData { memcpy(p, s, bytes) } else { l[c].mData = UnsafeMutableRawPointer(s) }
        l[c].mDataByteSize = UInt32(bytes)
    }
    return noErr
}

/// what the audio thread runs: the render blocks in order and two pairs of buffers it plays ping-pong with. No allocation.
/// v52: `rate` is the rate the plugins run at. When it is not the channel's own (`stripRate`: Bluetooth at 16 kHz, a plugin that
/// takes 44.1 kHz and up), the sound is converted to it before the first plugin and back after the last (RackResampler, twice).
final class FXChain {
    static let cap = 8192
    let units: [AudioUnit]
    let inputs: [FXInput]
    let keys: [FXKey?]                                                 // v56: beside each unit its second input; nil = it has none
    let a0: UnsafeMutablePointer<Float>, a1: UnsafeMutablePointer<Float>, b0: UnsafeMutablePointer<Float>, b1: UnsafeMutablePointer<Float>
    var res0: UnsafeMutablePointer<Float>, res1: UnsafeMutablePointer<Float>
    let out: UnsafeMutableAudioBufferListPointer
    var sampleTime: Float64 = 0
    var ok = 0, bad = 0, lastErr: Int32 = 0, peakOut: Float = 0      // for GET /apps: does the rack really pass sound
    let rate: Double                                                   // the plugins' rate
    let stripRate: Double                                              // the channel's rate (the same as `rate` when nothing converts)
    let up: RackResampler?, down: RackResampler?
    private let c0: UnsafeMutablePointer<Float>, c1: UnsafeMutablePointer<Float>, o0: UnsafeMutablePointer<Float>, o1: UnsafeMutablePointer<Float>
    private let il: UnsafeMutablePointer<Float>
    private var done = 0
    var converts: Bool { up != nil }
    var shortBlocks: Int { (up?.short ?? 0) + (down?.short ?? 0) }
    init(_ units: [AudioUnit], _ inputs: [FXInput], _ rate: Double, stripRate: Double? = nil, keys: [FXKey?]? = nil) {
        self.units = units; self.inputs = inputs; self.rate = rate
        self.keys = keys ?? Array(repeating: nil, count: units.count)
        let sr = stripRate ?? rate
        self.stripRate = sr
        func buf() -> UnsafeMutablePointer<Float> { let p = UnsafeMutablePointer<Float>.allocate(capacity: FXChain.cap); p.initialize(repeating: 0, count: FXChain.cap); return p }
        a0 = buf(); a1 = buf(); b0 = buf(); b1 = buf(); c0 = buf(); c1 = buf(); o0 = buf(); o1 = buf()
        il = .allocate(capacity: FXChain.cap * 2); il.initialize(repeating: 0, count: FXChain.cap * 2)
        res0 = a0; res1 = a1
        out = AudioBufferList.allocate(maximumBuffers: 2)
        if abs(sr - rate) >= 0.5, let u = RackResampler(inRate: sr, outRate: rate), let d = RackResampler(inRate: rate, outRate: sr) { up = u; down = d } else { up = nil; down = nil }
    }
    /// the sound is in a0/a1 (channel rate); after this it is in res0/res1 (channel rate)
    func run(_ frames: Int) {
        guard let up = up, let down = down else { runUnits(frames, a0, a1); peak(frames); return }
        let m = RackRate.frames(done: done, n: frames, from: stripRate, to: rate)
        done &+= frames
        guard frames <= FXChain.cap, m > 0, m <= FXChain.cap else { res0 = a0; res1 = a1; peak(frames); return }     // a block too long: dry
        for i in 0..<frames { il[i * 2] = a0[i]; il[i * 2 + 1] = a1[i] }
        up.push(il, frames: frames); up.pull(il, frames: m)
        for i in 0..<m { c0[i] = il[i * 2]; c1[i] = il[i * 2 + 1] }
        runUnits(m, c0, c1)
        for i in 0..<m { il[i * 2] = res0[i]; il[i * 2 + 1] = res1[i] }
        down.push(il, frames: m); down.pull(il, frames: frames)
        for i in 0..<frames { o0[i] = il[i * 2]; o1[i] = il[i * 2 + 1] }
        res0 = o0; res1 = o1
        peak(frames)
    }
    /// the plugins in order on `frames` frames that start in x0/x1; the result in res0/res1
    private func runUnits(_ frames: Int, _ x0: UnsafeMutablePointer<Float>, _ x1: UnsafeMutablePointer<Float>) {
        var s0 = x0, s1 = x1, d0 = b0, d1 = b1
        let bytes = frames * 4
        for k in 0..<units.count {
            let one = inputs[k].chOut == 1                                 // v59: a mono unit fills one buffer
            inputs[k].give(s0, s1, frames); inputs[k].keep(s0, s1, frames)
            if inputs[k].rests(rate) {                                     // v86: off = asleep
                keys[k]?.begin(frames); keys[k]?.end()                     // its key's ring goes on
                if inputs[k].late > 0 { inputs[k].pass(d0, d1, frames); let t0 = s0, t1 = s1; s0 = d0; s1 = d1; d0 = t0; d1 = t1 }
                ok &+= 1; continue
            }
            out.count = one ? 1 : 2
            out[0].mNumberChannels = 1; out[0].mDataByteSize = UInt32(bytes); out[0].mData = UnsafeMutableRawPointer(d0)
            if !one { out[1].mNumberChannels = 1; out[1].mDataByteSize = UInt32(bytes); out[1].mData = UnsafeMutableRawPointer(d1) }
            var flags = AudioUnitRenderActionFlags()
            var ts = AudioTimeStamp(); ts.mSampleTime = sampleTime; ts.mFlags = .sampleTimeValid
            let key = keys[k]
            key?.begin(frames)
            let st = AudioUnitRender(units[k], &flags, &ts, 0, UInt32(frames), out.unsafeMutablePointer)
            key?.end()
            if st == noErr {
                if let p = out[0].mData, p != UnsafeMutableRawPointer(d0) { memcpy(d0, p, bytes) }
                if one { memcpy(d1, d0, bytes) }                          // its one channel on both sides
                else if let p = out[1].mData, p != UnsafeMutableRawPointer(d1) { memcpy(d1, p, bytes) }
                inputs[k].mix(d0, d1, frames, rate)
                let t0 = s0, t1 = s1; s0 = d0; s1 = d1; d0 = t0; d1 = t1
                ok &+= 1
            } else { bad &+= 1; lastErr = st }
        }
        sampleTime += Float64(frames)
        res0 = s0; res1 = s1
    }
    private func peak(_ frames: Int) {
        var pk: Float = 0
        for i in stride(from: 0, to: frames, by: 8) { let x = res0[i]; let ax = x < 0 ? -x : x; if ax > pk { pk = ax } }
        peakOut = pk
    }
}

/// one plugin set up and started at a rate. In here with the chain, so tests/logic runs the same code with real units.
enum FXStart {
    static func format(_ rate: Double, _ channels: UInt32) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
                                    mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: channels, mBitsPerChannel: 32, mReserved: 0)
    }
    /// how many input busses the unit has
    static func inputs(_ unit: AudioUnit) -> Int {
        var n = UInt32(0), z = UInt32(4)
        return AudioUnitGetProperty(unit, kAudioUnitProperty_ElementCount, kAudioUnitScope_Input, 0, &n, &z) == noErr ? Int(n) : 1
    }
    /// v59: the channels to try, in order: stereo, and only for a unit that says it takes no stereo also 1 in 1 out and 1 in 2 out, as
    /// far as it offers them. (Waves lists its mono plugins as units of their own, 1 in 1 out: until v58 they were refused, -10868.)
    /// A unit that says nothing takes any n in n out: its refusal is about the rate, and the rack goes on to the next rate.
    static func layouts(_ unit: AudioUnit) -> [(Int, Int)] {
        var z = UInt32(0), w = DarwinBoolean(false)
        guard AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_SupportedNumChannels, kAudioUnitScope_Global, 0, &z, &w) == noErr, z > 0 else { return [(2, 2)] }
        var info = [AUChannelInfo](repeating: AUChannelInfo(), count: Int(z) / MemoryLayout<AUChannelInfo>.stride)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_SupportedNumChannels, kAudioUnitScope_Global, 0, &info, &z) == noErr else { return [(2, 2)] }
        return layouts(info.map { (Int($0.inChannels), Int($0.outChannels)) })
    }
    static func layouts(_ info: [(Int, Int)]) -> [(Int, Int)] {
        func fits(_ said: Int, _ n: Int) -> Bool { said >= 0 ? said == n : said >= -2 || n <= -said }      // -1, -2 = any number; -8 = up to 8
        func offers(_ i: Int, _ o: Int) -> Bool { info.contains { fits($0.0, i) && fits($0.1, o) && !($0.0 == -1 && $0.1 == -1 && i != o) } }
        if info.isEmpty || offers(2, 2) { return [(2, 2)] }
        return [(2, 2)] + [(1, 1), (1, 2)].filter { offers($0.0, $0.1) }
    }
    /// its format on both sides, its input from FXInput, its second input (if it has one) from FXKey
    static func start(_ unit: AudioUnit, _ input: FXInput, _ key: FXKey, _ r: Double) -> OSStatus {
        var first: OSStatus = noErr
        for (i, o) in layouts(unit) {
            input.chIn = i; input.chOut = o                       // before the unit starts: some render while they initialize
            let st = start(unit, input, key, r, i, o)
            if st == noErr { return noErr }
            if first == noErr { first = st }
        }
        input.chIn = 2; input.chOut = 2
        return first
    }
    private static func start(_ unit: AudioUnit, _ input: FXInput, _ key: FXKey, _ r: Double, _ i: Int, _ o: Int) -> OSStatus {
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var fi = format(r, UInt32(i)), fo = format(r, UInt32(o))
        var st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fi, size)
        if st == noErr { st = AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &fo, size) }
        var maxF = UInt32(FXChain.cap)
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxF, 4)
        var cb = AURenderCallbackStruct(inputProc: fxInputProc, inputProcRefCon: Unmanaged.passUnretained(input).toOpaque())
        if st == noErr { st = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) }
        key.able = false
        guard st == noErr else { return st }
        guard inputs(unit) >= 2 else { return AudioUnitInitialize(unit) }
        return startWithKey(unit, key, r)
    }
    /// v56: the second input always gets its callback. The format: stereo, else mono; a unit that takes neither, or will not start with
    /// it, keeps the format it came with and gets silence there (no SIDECHAIN offered).
    private static func startWithKey(_ unit: AudioUnit, _ key: FXKey, _ r: Double) -> OSStatus {
        let size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var own = AudioStreamBasicDescription(), z = size
        let known = AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &own, &z) == noErr
        var cb = AURenderCallbackStruct(inputProc: fxKeyProc, inputProcRefCon: Unmanaged.passUnretained(key).toOpaque())
        let set = AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 1, &cb, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        guard set == noErr else { return set }                 // no callback possible: such a unit is not started, it could crash the app
        for ch in [UInt32(2), 1] {
            var f = format(r, ch)
            guard AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &f, size) == noErr else { continue }
            if AudioUnitInitialize(unit) == noErr { key.able = true; key.mono = ch == 1; return noErr }
        }
        if known { AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &own, size) }
        return AudioUnitInitialize(unit)
    }
}

/// v56: what a strip gives as a key: its sound after its own plugins and before its fader, mute and duck
enum KeyTap {
    /// audio thread, after the strip's own render (which only reads these buffers): the rack's result, else the tap's own channels
    static func write(_ ring: KeyRing, _ chain: FXChain?, _ inData: UnsafePointer<AudioBufferList>, _ outData: UnsafeMutablePointer<AudioBufferList>, skip: Int) {
        var frames = 0
        for b in UnsafeMutableAudioBufferListPointer(outData) { let n = max(1, Int(b.mNumberChannels)); frames = max(frames, Int(b.mDataByteSize) / (4 * n)) }
        guard frames > 0 else { return }
        if let c = chain, frames <= FXChain.cap { ring.write(c.res0, c.res1, frames: frames); return }
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard ins.count > skip, let a = ins[skip].mData?.assumingMemoryBound(to: Float.self) else { return }
        let n = max(1, Int(ins[skip].mNumberChannels)), have = min(frames, Int(ins[skip].mDataByteSize) / (4 * n))
        if n >= 2 { ring.write(a, a + 1, frames: have, stride: n); return }                                      // one interleaved buffer
        let two = ins.count > skip + 1 && ins[skip + 1].mNumberChannels == 1 && Int(ins[skip + 1].mDataByteSize) >= have * 4
        ring.write(a, two ? ins[skip + 1].mData?.assumingMemoryBound(to: Float.self) ?? a : a, frames: have)
    }
}
