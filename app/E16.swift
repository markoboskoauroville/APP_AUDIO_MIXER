// E16.swift (v11, layout v21): the OXI E16 as the mixer's own controller.
// Marko, 12.12.2026: "E16 should be 1:1 automatically mapped to the mixer ... a button, it says E16. When this is green,
// then the E16 become a controller of this application with all its colors. It also get the colors from the application
// ... same colors and same layout on my E16."
// v21 layout (Marko, 13.12.2026: "of course it works with E16 as the first knob, upper left. Then there is nothing in the first
// row, and we are starting controlling my application from the second row."):
//   knob 1 (top left)  = MASTER, the Mac's volume: ring = its level in MASTER's colour (grey when muted), a turn moves it
//                        (1 % a click, 0.25 % with Shift held), a push mutes / un-mutes the Mac. Screen: MSTR.
//   knobs 2, 3, 4      = nothing: dark ring, empty label; a turn or a push does nothing.
//   knobs 5 ... 16     = app strip 1 ... 12: ring = the strip's colour (his own, or the default) where the fader stands; a turn
//                        moves the fader (0.5 dB a click, 0.1 dB with Shift); a push sends it to 0 dB, and from 0 dB to silence
//                        (v12). Screen: the first four letters of the app.
// Every colour sent is scaled by the LED brightness (v21, right-click on the E16 badge): Remote Mode has no brightness command
// of its own (ENTER, EXIT, LED, LED RING, OLED only), so the brightness is in the colours. The screen is not dimmed by it.
// The E16 is held in Remote Mode and given back (EXIT) when the button is switched off or the app quits.
import SwiftUI
import AppKit
import QuartzCore

final class E16Link: ObservableObject {
    static let shared = E16Link()
    @Published var on = UserDefaults.standard.bool(forKey: "e16")
    @Published var state = ""                     // "" | "connected" | "E16 not found"
    /// v21 (Marko, 13.12.2026: "the master brightness for the whole controller for LEDs. In the nighttime, they don't kill my
    /// eyes"): 5 ... 100 %, every colour sent to the E16 is multiplied by it. Kept.
    @Published var brightness: Double = UserDefaults.standard.object(forKey: "e16Brightness") as? Double ?? 1
    /// v25 (Marko, 13.12.2026: "there is no zero. I want to come so far so the LEDs are dark in dark"): 0 = every LED off
    static let minBrightness = 0.0
    /// v25 (Marko: "If brightness of the screen can be controlled, matrix display screen, then I need two faders"): the E16's
    /// screen. Its brightness cannot be set from the computer (OXI's Remote Mode has ENTER, EXIT, LED, LED RING and the OLED
    /// FRAMEBUFFER, LABELS, SCANLINE, RECTANGLE, CLEAR only; no brightness or contrast; the OXI App and the firmware notes have
    /// none either). What can be done: CLEAR = every pixel dark. So SCREEN is 0 (dark) or 100 % (on, at the E16's own
    /// brightness). Kept; sent again on every connect.
    @Published var screen: Double = UserDefaults.standard.object(forKey: "e16Screen") as? Double ?? 1
    func setScreen(_ v: Double) {
        let s = v >= 0.5 ? 1.0 : 0.0
        if s != screen { screen = s }
        UserDefaults.standard.set(s, forKey: "e16Screen")
    }
    private var screenSent: Bool?                 // what the screen shows now: labels (true), cleared (false), unknown (nil)
    /// v25, for GET /e16: the last messages sent to the E16 (time, what, bytes)
    static var sentLog: [(Double, String, Int)] = []
    /// v26: the MIDI sends to the E16 leave the main thread (their own queue, in order); the rings are sent at most 25 times a
    /// second and only when what they show changed
    private let sendQ = DispatchQueue(label: "aam.e16.send", qos: .userInitiated)
    private func send(_ p: E16Port, _ what: String, _ bytes: [UInt8]) {
        sendQ.async { p.send(bytes) }
        E16Link.sentLog.append((CACurrentMediaTime(), what, bytes.count)); if E16Link.sentLog.count > 60 { E16Link.sentLog.removeFirst(E16Link.sentLog.count - 60) }
    }
    func setBrightness(_ v: Double) {
        let b = max(E16Link.minBrightness, min(1, v))
        if b != brightness { brightness = b }
        UserDefaults.standard.set(b, forKey: "e16Brightness")
    }
    static let firstStripKnob = 4                 // 0-based: knob 5 is the first app
    static let stripKnobs = 16 - firstStripKnob   // twelve apps on the E16
    private var port: E16Port?
    private var timer: Timer?
    private var last: Look?
    private var shift = false
    private var connecting = false
    private var ticks = 0
    var connected: Bool { port != nil }

    func start() {
        // v23: the rings follow at 25 a second (10 until v22: a turning ring moved in visible steps). Common mode: menus and
        // popovers do not stop it.
        let t = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common); timer = t
        if on { connect() }
    }
    func toggle() {
        on.toggle(); UserDefaults.standard.set(on, forKey: "e16")
        if on { connect() } else { disconnect() }
    }
    func connect() {
        guard on, port == nil, !connecting else { return }
        connecting = true
        DispatchQueue.global().async {
            let p = E16Port()
            if let p {
                p.onMessage = { [weak self] b in DispatchQueue.main.async { self?.heard(b) } }
                _ = p.enterRemote(timeout: 2)
            }
            DispatchQueue.main.async {
                self.connecting = false
                guard self.on else { p?.exitRemote(); return }
                self.port = p; self.last = nil; self.screenSent = nil
                self.state = p == nil ? "E16 not found" : "connected"
            }
        }
    }
    func disconnect() {
        port?.exitRemote(); port = nil; last = nil; screenSent = nil; state = ""
    }
    /// What the E16 must show now: MASTER on knob 1, the first row's other three dark, the apps from knob 5, all dimmed by
    /// the LED brightness.
    func look() -> Look {
        let m = Mixer.shared, ms = Master.shared
        let strips = Array(m.strips.prefix(E16Link.stripKnobs))
        let k = max(E16Link.minBrightness, min(1, brightness))
        // at 0 the ring is black AND empty: nothing on the E16 may keep a glow
        func ring(_ c: [Int], _ amount: Double) -> Ring {
            if k <= 0.001 { return Ring(r: 0, g: 0, b: 0, amount: 0) }
            return Ring(r: Int((Double(c[0]) * k).rounded()), g: Int((Double(c[1]) * k).rounded()), b: Int((Double(c[2]) * k).rounded()), amount: amount)
        }
        let grey = [14, 14, 14]
        var labels: [String] = [], rings: [Ring] = []
        labels.append("MSTR")
        rings.append(ring(ms.mute ? grey : m.rgb7(Master.id), Double(ms.vol)))
        for _ in 1..<E16Link.firstStripKnob { labels.append(""); rings.append(Ring(r: 0, g: 0, b: 0, amount: 0)) }
        for i in 0..<E16Link.stripKnobs {
            guard i < strips.count else { labels.append(""); rings.append(Ring(r: 0, g: 0, b: 0, amount: 0)); continue }
            let s = strips[i]
            labels.append(String(s.name.replacingOccurrences(of: " ", with: "").prefix(4)))
            rings.append(ring(s.mute ? grey : m.rgb7(s.id), Double(Fader.pos(s.db))))
        }
        return Look(name: "mixer", title: "AUDIO MIXER", labels: labels, rings: rings)
    }
    /// what the E16 shows (for GET /e16): the last look sent, or the one it would get
    var shown: Look { last ?? look() }
    private func tick() {
        ticks += 1
        if on, port == nil, ticks % 75 == 0 { connect() }                                    // plugged in later: found within 3 s
        guard let port else { return }
        if ticks % 75 == 0, E16Port.endpoint(destinations: true, port: 1) == nil {           // unplugged
            self.port = nil; last = nil; screenSent = nil; state = "E16 not found"; return
        }
        let l = look()
        let screenOn = screen >= 0.5
        if l == last && screenSent == screenOn { return }
        if !screenOn {
            if screenSent != false { send(port, "OLED CLEAR (screen 0)", E16Message.clear); screenSent = false }
        } else if screenSent != true || last == nil || l.labels != last!.labels {
            send(port, "LABELS", E16Message.labels(title: l.title, labels: l.labels)); screenSent = true
        }
        if l != last {
            let lit = l.rings.filter { $0.r + $0.g + $0.b > 0 && $0.amount > 0 }.count
            send(port, "LED RING x16, lit \(lit), brightest \(l.rings.map { max($0.r, $0.g, $0.b) }.max() ?? 0)", E16Message.rings(l.rings))
        }
        last = l
    }
    /// v23: every message from the E16 as it arrived (time, bytes), the last 400, for GET /e16/log
    static var rawLog: [(Double, [UInt8])] = []
    /// POST /e16/inject: the same path as a real turn or push (tests without a hand on the knob)
    func inject(_ b: [UInt8]) { heard(b) }
    private func heard(_ b: [UInt8]) {
        E16Link.rawLog.append((CACurrentMediaTime(), b)); if E16Link.rawLog.count > 400 { E16Link.rawLog.removeFirst(E16Link.rawLog.count - 400) }
        guard on, b.count >= 3 else { return }
        let m = Mixer.shared
        let kind = b[0] & 0xF0
        if kind == 0xB0, (1...16).contains(Int(b[1])) {                                     // a turn, relative
            let knob = Int(b[1]) - 1
            let raw = Int(b[2]), step = raw < 64 ? raw : raw - 128
            // v21: MASTER, the Mac's volume. OXI Remote Mode sends a turn as a relative CC: clockwise 0x01...0x08, counter-
            // clockwise 0x7F...0x78 (two's complement), so step > 0 = clockwise = louder. v23: it glides there (the same Glide
            // as the strips) instead of jumping a step per message.
            if knob == 0 {
                m.glideMaster(to: m.masterTarget() + Float(step) * (shift ? 0.0025 : 0.01))
                return
            }
            let i = knob - E16Link.firstStripKnob
            guard i >= 0, i < m.strips.count else { return }                                // knobs 2-4: nothing
            let s = m.strips[i]
            m.glide(s, to: m.glideTarget(s) + Float(step) * (shift ? 0.1 : 0.5), quick: true)
        } else if kind == 0x90 || kind == 0x80 {
            let note = Int(b[1]), down = kind == 0x90 && b[2] > 0
            if note == 16 { shift = down; return }
            if down, note == 0 { let ms = Master.shared; ms.set(mute: !ms.mute); return }   // v21: MASTER's push = mute
            // v12 (Marko, 12.12.2026: "one press is zero, second press is infinity silence ... driving the fader itself"):
            // a push moves the fader: to 0 dB, and from 0 dB down to silence. It never switches the channel off.
            let i = note - E16Link.firstStripKnob
            if down, i >= 0, i < m.strips.count, note < 16 {
                let s = m.strips[i]
                if s.mute { m.set(s, mute: false) }
                // v13: "at zero" means within 1 dB of it: after a turn a fader stood at -0.5 or +0.5 and the push only crept to 0
                m.glide(s, to: abs(m.glideTarget(s)) <= 1.0 ? -60 : 0, quick: false)
            }
        }
    }
}

// v12: faders with inertia. Marko, 12.12.2026: "driving the faders should be ease in and ease out, like in real world. We
// have kind of inertia in the faders." A fader asked to go somewhere (an E16 turn or push) is pulled there like a weight on
// a spring that does not overshoot: it starts softly, runs, and settles softly. It moves in fader travel, not in dB, so it
// looks like a hand on a fader. A drag with the mouse is direct and ends a glide.
// v23: MASTER glides too (Marko, 13.12.2026: "you can interpolate ... data so it's not stuttering. It must be smooth"). Its glide
// keeps its own position (`pos`): the device answers in its own steps and a glide that read the device back would stall on
// them. Each frame writes the Mac's volume as a float. The step uses the real time between frames, in small sub-steps, on a
// timer that menus and popovers do not stop.
final class Glide {
    var target: CGFloat; var vel: CGFloat = 0; var w: CGFloat; var pos: CGFloat?
    init(target: CGFloat, w: CGFloat) { self.target = target; self.w = w }
}

/// v26: the glides are driven by the display itself (CADisplayLink of the screen, macOS 14+), not by a Timer: one step per
/// frame the screen really shows, timed by the frame's own timestamp, so the cap moves at the screen's rate with even steps.
/// Runs only while something glides. A Timer at 60 Hz is the fallback when there is no screen.
final class FrameClock: NSObject {
    static let shared = FrameClock()
    private var link: CADisplayLink?
    private var timer: Timer?
    private var lastTarget: CFTimeInterval = 0
    private var lastCall: CFTimeInterval = 0
    var onFrame: ((CGFloat) -> Void)?
    /// for GET /e16/log: every frame while gliding (time, ms since the frame before, as the main thread got it)
    static var log: [(Double, Double)] = []
    var running: Bool { link != nil || timer != nil }
    func start() {
        guard !running else { return }
        lastTarget = 0; lastCall = 0
        if let screen = Shell.shared.window?.screen ?? NSScreen.main {
            let l = screen.displayLink(target: self, selector: #selector(frame(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        } else {
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step(CACurrentMediaTime()) }
            RunLoop.main.add(t, forMode: .common); timer = t
        }
    }
    func stop() { link?.invalidate(); link = nil; timer?.invalidate(); timer = nil }
    @objc private func frame(_ l: CADisplayLink) { step(l.targetTimestamp) }
    private func step(_ target: CFTimeInterval) {
        let now = CACurrentMediaTime()
        if lastCall > 0 {
            FrameClock.log.append((now, (now - lastCall) * 1000)); if FrameClock.log.count > 1200 { FrameClock.log.removeFirst(FrameClock.log.count - 1200) }
        }
        lastCall = now
        let dt = lastTarget > 0 ? CGFloat(min(0.1, max(0, target - lastTarget))) : 1.0 / 60
        lastTarget = target
        onFrame?(dt)
    }
}

extension Mixer {
    static var glides: [String: Glide] = [:]
    /// v23, for GET /e16/log: MASTER's glide frame by frame (time, target, position written)
    static var masterTrace: [(Double, Double, Double)] = []
    func masterTarget() -> Float { Mixer.glides[Master.id].map { Float($0.target) } ?? (Master.shared.deviceVolume() ?? Master.shared.vol) }
    func stopMasterGlide() { Mixer.glides[Master.id] = nil }
    func glideMaster(to v: Float) {
        let ms = Master.shared
        guard ms.settable else { return }
        if ms.mute && v > ms.vol { ms.set(mute: false) }
        let t = CGFloat(max(0, min(1, v)))
        // v24: a new glide starts where the DEVICE is (the fader can be behind a change from outside)
        if let g = Mixer.glides[Master.id] { g.target = t; g.w = 22 } else { let g = Glide(target: t, w: 22); g.pos = CGFloat(ms.deviceVolume() ?? ms.vol); Mixer.glides[Master.id] = g }
        startGlideClock()
    }
    private func startGlideClock() {
        let c = FrameClock.shared
        if c.onFrame == nil { c.onFrame = { [weak self] dt in self?.glideStep(dt) } }
        c.start()
    }
    /// where the fader is going (its place now when it is not moving), in dB
    func glideTarget(_ s: Strip) -> Float { Mixer.glides[s.id].map { Fader.val($0.target) } ?? s.db }
    func stopGlide(_ s: Strip) { Mixer.glides[s.id] = nil }
    func glide(_ s: Strip, to db: Float, quick: Bool) {
        let t = Fader.pos(max(-60, min(6, db)))
        let w: CGFloat = quick ? 22 : 9                 // a turn follows the hand closely; a push takes about half a second
        if let g = Mixer.glides[s.id] { g.target = t; g.w = w } else { let g = Glide(target: t, w: w); g.pos = Fader.pos(s.db); Mixer.glides[s.id] = g }
        startGlideClock()
    }
    /// one critically damped spring step over dt, in sub-steps of at most 1/240 s (stable at any frame time)
    private static func spring(_ g: Glide, _ x0: CGFloat, _ dt: CGFloat) -> CGFloat {
        var x = x0, left = dt
        while left > 0 {
            let h = min(left, 1.0 / 240)
            g.vel += ((g.target - x) * g.w * g.w - 2 * g.w * g.vel) * h
            x += g.vel * h
            left -= h
        }
        return x
    }
    private func glideStep(_ dt: CGFloat) {
        for (id, g) in Mixer.glides {
            if id == Master.id {
                var x = Mixer.spring(g, g.pos ?? CGFloat(Master.shared.vol), dt)
                if abs(g.target - x) < 0.0005 && abs(g.vel) < 0.005 {
                    x = g.target; Mixer.glides[id] = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Master.shared.read() }   // the fader follows the device again
                }
                x = max(0, min(1, x)); g.pos = x
                Master.shared.write(vol: Float(x))
                Mixer.masterTrace.append((CACurrentMediaTime(), Double(g.target), Double(x)))
                if Mixer.masterTrace.count > 600 { Mixer.masterTrace.removeFirst(Mixer.masterTrace.count - 600) }
                continue
            }
            guard let s = strips.first(where: { $0.id == id }) else { Mixer.glides[id] = nil; continue }
            // v26: the glide keeps its own position (a fader's dB is rounded nowhere, but the cap must never be read back)
            var x = Mixer.spring(g, g.pos ?? Fader.pos(s.db), dt)                     // critically damped: no overshoot
            if abs(g.target - x) < 0.0015 && abs(g.vel) < 0.01 { x = g.target; Mixer.glides[id] = nil }
            x = max(0, min(1, x)); g.pos = x
            set(s, db: Fader.val(x))
        }
        if Mixer.glides.isEmpty { FrameClock.shared.stop() }
    }
}

// MARK: v21, the LEDs' brightness. Marko, 13.12.2026: "a slider, exactly the same slider ... popping up when I right-click on
// e16 ... It shows the lightness very sexy with this woo meter, but this time woo meter is making segments, like old W meters
// with multiple square LEDs in that style, to see how much brightness is there. Make it sexy and beautiful, please."

/// the popup: the app's own fader beside a column pair of square LEDs, lit to the brightness, green to amber to red
struct E16Brightness: View {
    @ObservedObject var e = E16Link.shared
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: e.brightness < 0.35 ? "moon.fill" : "sun.max.fill").font(.system(size: 11)).foregroundStyle(.orange)
                Text("E16").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 6)
            }
            // v25: two faders, LEDS and SCREEN, each with its own LED meter
            HStack(alignment: .top, spacing: 18) {
                column("LEDS", e.brightness, enabled: true) { e.setBrightness(Double($0)) }
                column("SCREEN", e.screen, enabled: true) { e.setScreen(Double($0)) }
            }
            Text("LEDS: every ring, 0 = all dark. SCREEN: the E16 does not accept screen brightness from the computer, so it is on or dark (0). Both kept.")
                .font(.system(size: 9)).foregroundStyle(K.dim).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 214).background(K.bg).foregroundStyle(.white).preferredColorScheme(.dark)
    }
    private func column(_ name: String, _ v: Double, enabled: Bool, set: @escaping (Float) -> Void) -> some View {
        let pct = Int((v * 100).rounded())
        return VStack(spacing: 6) {
            Text(pct == 0 ? "off" : "\(pct) %").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(pct == 0 ? K.dim : .orange)
            HStack(alignment: .top, spacing: 10) {
                Fader(db: Binding(get: { Float(v) }, set: set), tint: .orange, scale: .linear(0, 1, home: 1)).frame(width: 40)
                SegmentMeter(v: v).padding(.vertical, 12)
            }.frame(height: 220)
            Text(name).font(.system(size: 10, weight: .bold)).tracking(1).foregroundStyle(K.dim)
        }.opacity(enabled ? 1 : 0.4).allowsHitTesting(enabled)
    }
}

/// an old hardware meter: square LEDs in two columns, lit from the bottom; the top ones amber and red; unlit ones glass-dark
struct SegmentMeter: View {
    let v: Double                       // 0 ... 1
    var count = 16
    static func colour(_ i: Int, _ n: Int) -> Color {
        let f = Double(i + 1) / Double(n)
        if f > 0.875 { return Color(red: 1.0, green: 0.22, blue: 0.16) }
        if f > 0.625 { return Color(red: 1.0, green: 0.68, blue: 0.10) }
        return Color(red: 0.25, green: 0.95, blue: 0.38)
    }
    var body: some View {
        GeometryReader { g in
            let gap: CGFloat = 3
            let side = max(4, (g.size.height - 10 - gap * CGFloat(count - 1)) / CGFloat(count))
            let lit = Int((v * Double(count)).rounded(.up))
            HStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(spacing: gap) {
                        ForEach(Array((0..<count).reversed()), id: \.self) { i in
                            Led(on: i < lit, colour: SegmentMeter.colour(i, count), side: side)
                        }
                    }
                }
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.55)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(0.07), lineWidth: 1))
        }.frame(width: 2 * 10 + 3 + 10)
        .animation(.easeOut(duration: 0.08), value: v)
    }
}

struct Led: View {
    let on: Bool
    let colour: Color
    let side: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: 1.5)
            .fill(on ? colour : colour.opacity(0.10))
            .overlay(RoundedRectangle(cornerRadius: 1.5).fill(LinearGradient(colors: [Color.white.opacity(on ? 0.45 : 0.06), .clear], startPoint: .top, endPoint: .center)))
            .overlay(RoundedRectangle(cornerRadius: 1.5).stroke(Color.black.opacity(0.5), lineWidth: 0.5))
            .frame(width: min(side, 10), height: side)
            .shadow(color: on ? colour.opacity(0.85) : .clear, radius: on ? 3 : 0)
    }
}
