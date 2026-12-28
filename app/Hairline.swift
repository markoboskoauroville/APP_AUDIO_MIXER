// Hairline.swift (v46): the hairline VU meter of TTT, under the input and output names in the header.
// Marko, 15.12.2026: "give me also hairline VU meters same as we have in TTT which are just under the text. They are like
// underlined text but they are actual VU meters ... Look at my TTT code ... copy the code and translate to Swift."
// A port of TTT_MINI dictate/ui/MaRecordMeter.kt (MaScopeCanvas): a 3 pt line, the track in the tint at 18 %, the fill
// coloured by level (orange, a lighter orange above -12 dB, red above -3 dB), smoothed over about 70 ms, and a 2 pt peak hold that
// falls 0.6 dB every 60 ms. Floor -54 dB, as in TTT.
//
// The input meter listens to the Mac's default input with AVAudioEngine only while the window is shown. That needs the
// Microphone permission (asked once), and macOS shows its orange microphone dot while it listens; with the window closed
// nothing listens. The output meter needs nothing new: it is MASTER's meter (the loudest app after its fader).
import SwiftUI
import AVFoundation
import Combine

enum HairlineScale {
    static let floor: Float = -54
    static func db(fromAmplitude a: Float) -> Float {
        let v = abs(a); if v <= 0.0005 { return floor }
        return max(floor, min(0, 20 * log10f(v)))
    }
    static func norm(_ db: Float) -> CGFloat { CGFloat(max(0, min(1, (db - floor) / (0 - floor)))) }
    /// v90 (AAM-G1, Marko 26.12.2026: "never use in my design these green buttons"): the normal level is the shared orange of "on"
    static func rgb(_ db: Float) -> [Double] {
        if db > -3 { return [Double(0x9B) / 255, Double(0x3B) / 255, Double(0x33) / 255] }
        if db > -12 { return [Double(0xF0) / 255, Double(0x88) / 255, Double(0x3E) / 255] }
        return OnOff.on
    }
    static func colour(_ db: Float) -> Color { FXSlot.colour(rgb(db)) }
}

/// smoothing and peak hold, the same numbers as TTT; fed with dB, ticked by its own 60 ms clock
final class HairlineMeter: ObservableObject {
    @Published private(set) var shown: Float = HairlineScale.floor
    @Published private(set) var peak: Float = HairlineScale.floor
    private var target: Float = HairlineScale.floor
    private var timer: Timer?
    func feed(db: Float) { target = db }
    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 0.06, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func stop() { timer?.invalidate(); timer = nil; target = HairlineScale.floor; shown = HairlineScale.floor; peak = HairlineScale.floor }
    private func tick() {
        // tween(70 ms) at a 60 ms tick is nearly a step; a short glide keeps the line from stuttering
        let s = shown + (target - shown) * 0.85
        if abs(s - shown) > 0.05 { shown = s } else if shown != target { shown = target }
        let p = target > peak ? target : max(HairlineScale.floor, peak - 0.6)
        if p != peak { peak = p }
    }
}

/// the line itself: draw under a text, full width of that text
struct HairlineView: View {
    @ObservedObject var meter: HairlineMeter
    var tint: Color = K.accent
    var body: some View {
        Canvas { ctx, size in
            let h = size.height, full = size.width, r = h / 2
            ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: full, height: h), cornerRadius: r), with: .color(tint.opacity(0.18)))
            let filled = full * HairlineScale.norm(meter.shown)
            if filled > 0 {
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: filled, height: h), cornerRadius: r), with: .color(HairlineScale.colour(meter.shown)))
            }
            if meter.peak > HairlineScale.floor {
                let px = min(max(0, full * HairlineScale.norm(meter.peak)), full - 2)
                ctx.fill(Path(roundedRect: CGRect(x: px, y: 0, width: 2, height: h), cornerRadius: 1), with: .color(HairlineScale.colour(meter.peak).opacity(0.9)))
            }
        }
        .frame(height: 3)
        .allowsHitTesting(false)
    }
}

/// the Mac's default input, listened to while the mixer's window is shown.
/// v62 (AAM-X1): it belongs to the WINDOW (Shell shows and hides it), never to a view. The header has three layouts in a ViewThatFits and
/// a resize swaps them: until v61 each swap let the microphone go and took it again on the main thread, and the mixer hung. The engine is
/// opened and closed on a queue of its own; the main thread never waits for it.
final class InputLevel {
    static let shared = InputLevel()
    let meter = HairlineMeter()
    private let q = DispatchQueue(label: "aam.input-level", qos: .utility)
    private var shown = false, watch: AnyCancellable?                                   // main thread
    private var want = false, engine: AVAudioEngine?, observer: NSObjectProtocol?, benchEar = false      // on q
    private let lock = NSLock()
    private var listens = 0, ends = 0, onMain = 0, listening = false                     // under the lock
    /// how often the microphone was taken and let go, and how often on the main thread (GET /status `input_level`)
    var json: [String: Any] { lock.lock(); defer { lock.unlock() }; return ["listens": listens, "ends": ends, "on_main": onMain, "listening": listening] }
    private func note(_ on: Bool, opened: Int = 0, closed: Int = 0) {
        lock.lock(); listens += opened; ends += closed; listening = on; if Thread.isMainThread { onMain += 1 }; lock.unlock()
    }

    /// the window shown or put away
    func shown(_ on: Bool) {
        guard on != shown else { return }
        shown = on
        if on { meter.start() } else { meter.stop() }
        if watch == nil { watch = Inputs.shared.$def.removeDuplicates().dropFirst().sink { [weak self] _ in self?.again() } }      // another default input: listen to that one
        q.async { self.want = on; if on { self.open() } else { self.close() } }
    }
    private func again() { q.async { guard self.want else { return }; self.close(); self.open() } }

    private func open() {
        dispatchPrecondition(condition: .onQueue(q))
        guard want, engine == nil, !benchEar else { return }
        if Bench.on { note(true, opened: 1); benchEar = true; Thread.sleep(forTimeInterval: Bench.earOpens); return }      // no microphone on the bench: a stand-in that blocks as CoreAudio does
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: listen()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in if ok { self.q.async { self.open() } } }
        default: break        // refused: the line stays empty; System Settings > Privacy > Microphone turns it on
        }
    }
    private func listen() {
        let e = AVAudioEngine(); let input = e.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.channelCount > 0, fmt.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let ch = buf.floatChannelData else { return }
            var p: Float = 0
            for c in 0 ..< Int(buf.format.channelCount) { let d = ch[c]; for i in 0 ..< Int(buf.frameLength) { p = max(p, abs(d[i])) } }
            let db = HairlineScale.db(fromAmplitude: p)
            DispatchQueue.main.async { if let self, self.shown { self.meter.feed(db: db) } }
        }
        do { try e.start() } catch { input.removeTap(onBus: 0); return }
        engine = e; note(true, opened: 1)
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: nil) { [weak self, weak e] _ in
            guard let self else { return }
            self.q.async { if let e, e === self.engine { self.close(); self.open() } }      // only the engine that is open now
        }
    }
    private func close() {
        dispatchPrecondition(condition: .onQueue(q))
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        guard engine != nil || benchEar else { return }
        if benchEar { benchEar = false; Thread.sleep(forTimeInterval: Bench.earCloses) }
        if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop(); engine = nil }
        note(false, closed: 1)
    }
}

/// the output: MASTER's meter (0...1 over -60...0 dB) brought to the same scale; it runs while the window is shown (v62)
final class OutputLevel {
    static let shared = OutputLevel()
    let meter = HairlineMeter()
    private var timer: Timer?
    func shown(_ on: Bool) {
        guard on != (timer != nil) else { return }
        guard on else { timer?.invalidate(); timer = nil; meter.stop(); return }
        meter.start()
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            let v = max(Master.shared.meterL, Master.shared.meterR)
            self?.meter.feed(db: v <= 0 ? HairlineScale.floor : max(HairlineScale.floor, v * 60 - 60))
        }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
}
