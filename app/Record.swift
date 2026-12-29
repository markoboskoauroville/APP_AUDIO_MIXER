// Record.swift (v110, AAM-RC1). Marko, 29.12.2026: "each channel on AAM has record button. And when I press record, it record this file in the
// music folder root by the name of the channel. and date ... the channel can be muted so it doesn't go out, but it can be recorded."
// The audio thread copies what the tap hands over (before the rack, the fader, the mute and the duck: Place.swift) into the sidechain's lock-free
// ring (KeyFeed.swift); a queue of its own writes it to a WAV ten times a second. The sound that goes out is not touched.
// WAV, 32 bit float, stereo, at the tap's own rate: bit for bit what the app played. The header is right after every write, so a crash leaves a whole file.
import SwiftUI
import CoreAudio

/// audio thread: the first two channels of the tap's buffers (they start after the device's own inputs, DSP.inSkip); no allocation, no lock
enum RecordTap {
    static func write(_ k: KeyRing, _ inData: UnsafePointer<AudioBufferList>, skip: Int) {
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
        guard ins.count > skip, let l = ins[skip].mData?.assumingMemoryBound(to: Float.self) else { return }
        let n = max(1, Int(ins[skip].mNumberChannels)), frames = Int(ins[skip].mDataByteSize) / (4 * n)
        if n > 1 { k.write(l, l + 1, frames: frames, stride: n); return }
        if ins.count > skip + 1, ins[skip + 1].mNumberChannels == 1, ins[skip + 1].mDataByteSize == ins[skip].mDataByteSize, let r = ins[skip + 1].mData?.assumingMemoryBound(to: Float.self) {
            k.write(l, r, frames: frames)
        } else { k.write(l, l, frames: frames) }
    }
}

/// one WAV on the disk
final class WavFile {
    let url: URL
    private(set) var rate: Double, frames = 0
    private let h: FileHandle
    static let head = 56, most = (Int(UInt32.max) - head) / 8 - 65536       // a WAV ends at 4 GB: about 3 hours at 48 kHz, then the next file begins
    init(_ u: URL, rate: Double) throws {
        try Data().write(to: u, options: .withoutOverwriting)
        url = u; self.rate = rate; h = try FileHandle(forWritingTo: u); try header()
    }
    func retune(_ r: Double) throws { rate = r; try header() }              // only while it is empty
    func add(_ p: UnsafeMutablePointer<Float>, frames n: Int) throws {
        try h.seekToEnd(); try h.write(contentsOf: Data(bytes: p, count: n * 8)); frames += n; try header()
    }
    func close() { try? h.close() }
    private func header() throws {
        var d = Data(); let bytes = frames * 8, r = Int(rate.rounded())
        func t(_ s: String) { d.append(contentsOf: s.utf8) }
        func n4(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func n2(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        t("RIFF"); n4(Self.head - 8 + bytes); t("WAVE"); t("fmt "); n4(16); n2(3); n2(2); n4(r); n4(r * 8); n2(8); n2(32)      // 3 = float
        t("fact"); n4(4); n4(frames); t("data"); n4(bytes)
        try h.seek(toOffset: 0); try h.write(contentsOf: d)
    }
}

/// one channel being recorded. Made and stopped on the main thread; the file is written on `q`
final class Take {
    let id: String, name: String, begun = Date()
    private let ring: KeyRing, q = DispatchQueue(label: "mixer.record", qos: .userInitiated)
    private var file: WavFile, at: Int, timer: DispatchSourceTimer?
    private let part = UnsafeMutablePointer<Float>.allocate(capacity: 4096 * 2)
    private var lost = 0, done = 0.0, error = ""
    init(_ s: Strip, ring: KeyRing) throws {
        id = s.id; name = s.name; self.ring = ring; at = ring.written
        file = try WavFile(Recorder.place(s.name), rate: s.rate)
        let t = DispatchSource.makeTimerSource(queue: q); t.schedule(deadline: .now() + 0.1, repeating: 0.1)
        t.setEventHandler { [weak self] in self?.drain() }; t.resume(); timer = t
    }
    deinit { timer?.cancel(); part.deallocate() }
    private func drain() {
        guard error.isEmpty else { return }
        do {
            let end = ring.written
            if end - at > KeyRing.cap - KeyRing.maxWrite { let n = end - at - KeyRing.cap / 2; lost += n; at += n }       // the disk stood still too long
            while at < end {
                let n = min(4096, end - at); ring.copy(from: at, part, frames: n); at += n
                if file.frames + n > WavFile.most { try next(file.rate) }
                try file.add(part, frames: n)
            }
        } catch { self.error = error.localizedDescription; DispatchQueue.main.async { Recorder.shared.broke(self) } }
    }
    private func next(_ rate: Double) throws { done += Double(file.frames) / file.rate; file.close(); file = try WavFile(Recorder.place(name), rate: rate) }
    /// the tap was built again at another rate (its IOProc does not run now): one file has one rate, so the next one begins
    func rate(_ r: Double) {
        q.sync {
            drain(); guard error.isEmpty, r != file.rate else { return }
            do { if file.frames == 0 { try file.retune(r) } else { try next(r) } } catch { self.error = error.localizedDescription }
        }
    }
    func stop() { q.sync { drain(); timer?.cancel(); timer = nil; file.close() } }
    var json: [String: Any] {
        q.sync { ["app": name, "id": id, "file": file.url.path, "seconds": (done + Double(file.frames) / file.rate).rounded(toPlaces: 3), "rate": Int(file.rate), "lost_frames": lost, "error": error] }
    }
}

final class Recorder {
    static let shared = Recorder()
    static var folder = FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSHomeDirectory() + "/Music")
    private var takes: [String: Take] = [:]
    private var rings: [String: KeyRing] = [:]                              // kept: an audio thread may still hold one (as Sidechain.swift)
    private(set) var last: [String: Any] = [:]                              // the take that ended last
    var any: Bool { !takes.isEmpty }
    /// "Google Chrome 2026-12-29 07.49.05.wav"; one that is there already is never written over
    static func place(_ name: String) -> URL {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        var n = String(name.map { "/:\\\n\r".contains($0) ? "-" : $0 }.prefix(80)); while n.hasPrefix(".") { n.removeFirst() }
        let base = (n.isEmpty ? "Channel" : n) + " " + f.string(from: Date())
        var u = folder.appendingPathComponent(base + ".wav"), k = 2
        while FileManager.default.fileExists(atPath: u.path) { u = folder.appendingPathComponent("\(base) \(k).wav"); k += 1 }
        return u
    }
    /// nil = it records (also when it did already), else why not
    func start(_ s: Strip) -> String? {
        if takes[s.id] != nil { return nil }
        if s.tapID == kAudioObjectUnknown, !Bench.on || Bench.real { return "\(s.name) is not tapped now" + (s.error.isEmpty ? "" : ": " + s.error) }
        let ring = rings[s.id] ?? KeyRing(); rings[s.id] = ring
        do { takes[s.id] = try Take(s, ring: ring) } catch { return "no file in \(Self.folder.path): \(error.localizedDescription)" }
        s.dsp.rec = ring; s.recordError = ""; s.recording = true
        return nil
    }
    func stop(_ s: Strip) { end(s.id) }
    private func end(_ id: String, why: String = "") {
        guard let t = takes.removeValue(forKey: id) else { return }
        if let s = Mixer.shared.strips.first(where: { $0.id == id }) { s.dsp.rec = nil; s.recording = false; s.recordError = why }
        t.stop(); last = t.json
    }
    func broke(_ t: Take) { if takes[t.id] === t { end(t.id, why: "The recording stopped: \(t.json["error"] as? String ?? "")") } }
    func rate(_ s: Strip, _ r: Double) { takes[s.id]?.rate(r) }
    /// after a scan: a channel that has left the mixer records no more
    func sweep() { for id in takes.keys where !Mixer.shared.strips.contains(where: { $0.id == id }) { end(id) } }
    func stopAll() { for id in Array(takes.keys) { end(id) } }
    func json(_ s: Strip) -> [String: Any] { takes[s.id]?.json ?? (last["id"] as? String == s.id ? last : [:]) }
    var json: [String: Any] { ["folder": Self.folder.path, "recordings": takes.values.map(\.json), "last": last] }
}

struct RecordButton: View {
    @ObservedObject var s: Strip
    var body: some View {
        Button { if s.recording { Recorder.shared.stop(s) } else if let why = Recorder.shared.start(s) { s.recordError = why } } label: {
            HStack(spacing: 4) { Circle().frame(width: 7, height: 7); Text("REC").font(K.cond(11)).tracking(0.5) }
                .foregroundStyle(s.recording ? Color.black : (s.recordError.isEmpty ? Color(white: 0.62) : K.hot))
                .frame(width: 74, height: 16).background(s.recording ? midiOn : Color(white: 0.20), in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().pressHover()
            .help(!s.recordError.isEmpty ? s.recordError : s.recording ? "\(s.name) is being recorded. Click to stop." : "Record \(s.name) into the Music folder, also while it is off (muted): the sound as the app plays it, before plug-ins and fader.")
            .accessibilityLabel(s.recording ? "Stop recording \(s.name)" : "Record \(s.name)").accessibilityIdentifier(s.id + ".record")
    }
}

extension Api {
    func recordRoute(_ b: [String: Any]) -> (Int, String, Data) {
        guard let q = b["app"] as? String, let s = Mixer.shared.find(q) else { return fail("no such app; GET /apps lists them", 404) }
        guard let on = b["on"] as? Bool, Api.number(b["on"]) == nil else { return fail("on: true or false") }
        if on { if let why = Recorder.shared.start(s) { return fail(why, 409) } } else { Recorder.shared.stop(s) }
        return json(Recorder.shared.json(s).merging(["ok": true, "app": s.name, "recording": s.recording]) { $1 })
    }
}
