// Hairline.swift (v46): the hairline VU meter of TTT, under the input and output names in the header.
// Marko, 15.12.2026: "give me also hairline VU meters same as we have in TTT which are just under the text. They are like
// underlined text but they are actual VU meters ... Look at my TTT code ... copy the code and translate to Swift."
// A port of TTT_MINI dictate/ui/MaRecordMeter.kt (MaScopeCanvas): a 3 pt line, the track in the tint at 18 %, the fill
// coloured by level (green, orange above -12 dB, red above -3 dB), smoothed over about 70 ms, and a 2 pt peak hold that
// falls 0.6 dB every 60 ms. Floor -54 dB, as in TTT.
//
// The input meter listens to the Mac's default input with AVAudioEngine only while the header is on screen. That needs the
// Microphone permission (asked once), and macOS shows its orange microphone dot while it listens; with the window closed
// nothing listens. The output meter needs nothing new: it is MASTER's meter (the loudest app after its fader).
import SwiftUI
import AVFoundation

enum HairlineScale {
    static let floor: Float = -54
    static func db(fromAmplitude a: Float) -> Float {
        let v = abs(a); if v <= 0.0005 { return floor }
        return max(floor, min(0, 20 * log10f(v)))
    }
    static func norm(_ db: Float) -> CGFloat { CGFloat(max(0, min(1, (db - floor) / (0 - floor)))) }
    static func colour(_ db: Float) -> Color {
        if db > -3 { return Color(red: 0x9B / 255, green: 0x3B / 255, blue: 0x33 / 255) }
        if db > -12 { return Color(red: 0xF0 / 255, green: 0x88 / 255, blue: 0x3E / 255) }
        return Color(red: 0x56 / 255, green: 0xD3 / 255, blue: 0x64 / 255)
    }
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

/// the Mac's default input, listened to while someone looks at it
final class InputLevel {
    static let shared = InputLevel()
    let meter = HairlineMeter()
    private var engine: AVAudioEngine?
    private var users = 0
    private var device = ""
    private var observer: NSObjectProtocol?

    func appear() { users += 1; if users == 1 { begin() } }
    func disappear() { users = max(0, users - 1); if users == 0 { end() } }
    /// v50: the window put away or shown again
    func shown(_ on: Bool) { guard users > 0 else { return }; if on { if engine == nil { begin() } } else { end(keepUsers: true) } }
    /// the default input changed: listen to the new one
    func deviceChanged(_ uid: String) { guard uid != device else { return }; device = uid; if users > 0 { end(keepUsers: true); begin() } }

    private func begin() {
        if Bench.on { return }
        meter.start()
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: listen()
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok && self.users > 0 { self.listen() } } }
        default: break        // refused: the line stays empty; System Settings > Privacy > Microphone turns it on
        }
    }
    private func listen() {
        guard engine == nil else { return }
        let e = AVAudioEngine(); let input = e.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.channelCount > 0, fmt.sampleRate > 0 else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: fmt) { [weak self] buf, _ in
            guard let ch = buf.floatChannelData else { return }
            var p: Float = 0
            for c in 0 ..< Int(buf.format.channelCount) { let d = ch[c]; for i in 0 ..< Int(buf.frameLength) { p = max(p, abs(d[i])) } }
            let db = HairlineScale.db(fromAmplitude: p)
            DispatchQueue.main.async { self?.meter.feed(db: db) }
        }
        do { try e.start(); engine = e } catch { input.removeTap(onBus: 0) }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in
            guard let self, self.users > 0 else { return }
            self.end(keepUsers: true); self.begin()
        }
    }
    private func end(keepUsers: Bool = false) {
        if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
        if let e = engine { e.inputNode.removeTap(onBus: 0); e.stop(); engine = nil }
        meter.stop()
    }
}

/// the output: MASTER's meter (0...1 over -60...0 dB) brought to the same scale
final class OutputLevel {
    static let shared = OutputLevel()
    let meter = HairlineMeter()
    private var users = 0
    private var timer: Timer?
    func appear() {
        users += 1; guard users == 1 else { return }
        meter.start()
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            let v = max(Master.shared.meterL, Master.shared.meterR)
            self?.meter.feed(db: v <= 0 ? HairlineScale.floor : max(HairlineScale.floor, v * 60 - 60))
        }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    func disappear() { users = max(0, users - 1); if users == 0 { timer?.invalidate(); timer = nil; meter.stop() } }
}
