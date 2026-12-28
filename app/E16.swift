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
// v49 (15.12.2026, Marko: "E16 control is still stuttering, it's not smooth ... It's slow when I start to do things. It's jumpy
// and unsmooth." and "connect my E16 directly to any application using E16 so it works smooth and fast and reliable"):
//   - a turn moves the fader from the very next screen frame: a follower (time constant 25 ms) instead of the spring, which
//     started every turn from standstill (ease-in: half of a click after 76 ms, 90 % after 177 ms) and trailed a running hand
//     by 90 ms. A push keeps the spring (ease in and out, about half a second), as Marko asked in v12.
//   - the ring shows where the knob sent the fader (the target), not where the glide is on its way, and goes out in the
//     same call as the turn (kits/e16-badge E16RingSender: leading edge, only the changed ring, at most 50 a second); until
//     v48 it waited for the 25 Hz timer and carried all sixteen rings.
//   - the E16's messages are stamped on CoreMIDI's thread; GET /e16/latency gives turn -> fader moving -> fader there ->
//     ring sent, median and 95th percentile; POST /e16/inject {test: true} measures it even while another app holds the E16.
//   - the handover follows the owner notification (mantra.e16.changed) at once instead of the next half-second check.
import SwiftUI
import AppKit
import QuartzCore

final class E16Link: ObservableObject {
    static let shared = E16Link()
    /// v27 (Marko, 13.12.2026: "disabling OX E16 is not needed. It's always enabled"): always on; AAM takes the E16 whenever
    /// it is plugged in. A saved "off" from v11-v26 is migrated to on (E16Link.init).
    @Published private(set) var on = true
    @Published var state = ""                     // "" | "connected" | "E16 not found"
    /// v21 (Marko, 13.12.2026: "the master brightness for the whole controller for LEDs. In the nighttime, they don't kill my
    /// eyes"): every colour sent to the E16 is multiplied by it. Kept. v27: 1 ... 100 %; darkness only by the mute below
    /// (Marko: "Light control needs to actually control lights ... only visibility. Under this visibility slider, there will be
    /// only a slider like a mute, and when I click this mute on the label of this slider, it is actually dark. It's no light.")
    /// v43 (14.12.2026): the lights are the same for every app that uses the E16 (kits/e16-badge E16Light,
    /// ~/.config/mantra-e16-light.json); AAM's own settings of v21-v27 seed that file once (E16Link.migrate).
    static let minBrightness = E16Light.minBrightness
    var brightness: Double { E16Light.shared.brightness }
    var ledsMuted: Bool { E16Light.shared.ledsMuted }
    var screen: Double { E16Light.shared.screen }
    func setLedsMuted(_ m: Bool) { E16Light.shared.setLedsMuted(m) }
    var ledLevel: Double { E16Light.shared.ledLevel }
    /// v27, once: the E16 switch is gone (saved "off" -> on); a v25 brightness of 0 becomes the mute (with 30 % behind it).
    /// v43: then the old settings seed the shared light file (only when it does not exist yet).
    static func migrate() {
        let d = UserDefaults.standard
        if !d.bool(forKey: "e16Migrated27") {
            d.set(true, forKey: "e16")
            if let b = d.object(forKey: "e16Brightness") as? Double, b < 0.01 { d.set(0.3, forKey: "e16Brightness"); d.set(true, forKey: "e16LedsMuted") }
            d.set(true, forKey: "e16Migrated27")
        }
        E16Light.shared.seed(brightness: d.object(forKey: "e16Brightness") as? Double ?? 1, ledsMuted: d.bool(forKey: "e16LedsMuted"),
                             screen: d.object(forKey: "e16Screen") as? Double ?? 1)
    }
    func setScreen(on: Bool) { E16Light.shared.setScreen(on: on) }
    func setScreen(_ v: Double) { E16Light.shared.setScreen(on: v >= 0.5) }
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
    /// POST /e16 brightness: 1 ... 100 %; 0 = dark (the mute)
    func setBrightness(_ v: Double) { E16Light.shared.setBrightness(v) }
    static let firstStripKnob = 4                 // 0-based: knob 5 is the first app
    static let stripKnobs = 16 - firstStripKnob   // twelve apps on the E16
    private var port: E16Port?
    /// v49: the rings go out through the kit's sender (leading edge, only the changed rings, at most 50 a second)
    private var rings: E16RingSender?
    /// v49: the same sender with no device behind it, for POST /e16/inject {test: true} while another app holds the E16
    private lazy var dryRings: E16RingSender = { let r = E16RingSender { _ in }; r.onSent = { t, k in DispatchQueue.main.async { E16Probe.ringSent(t, k) } }; return r }()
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
        // v49: a click on any app's badge is heard at once (the kit posts it), not at the next half-second check
        DistributedNotificationCenter.default().addObserver(forName: E16Owner.changed, object: nil, queue: .main) { [weak self] _ in self?.checkOwner() }
        if on { connect() }
    }
    func connect() {
        guard !Bench.on, on, port == nil, !connecting, yieldedTo == nil else { return }      // v105: the bench follows the owner, never opens the device
        if let other = E16Link.otherOwner() { yieldedTo = other; state = "given to " + other; return }
        connecting = true
        DispatchQueue.global().async {
            let p = E16Port()
            if let p {
                p.onTimed = { [weak self] b, t in DispatchQueue.main.async { self?.heard(b, at: t) } }
                _ = p.enterRemote(timeout: 2)
            }
            DispatchQueue.main.async {
                self.connecting = false
                guard self.on else { p?.exitRemote(); return }
                guard self.yieldedTo == nil else { return }                                  // taken meanwhile: no EXIT
                self.port = p; self.last = nil; self.screenSent = nil
                self.rings = p.map { p in
                    let r = E16RingSender { [weak p] bytes in p?.send(bytes) }
                    r.onSent = { t, k in DispatchQueue.main.async { E16Probe.ringSent(t, k); E16Link.logSent(t, "LED RING x\(k.count)", 7 * k.count + 12) } }
                    return r
                }
                self.state = p == nil ? "E16 not found" : "connected"
            }
        }
    }
    func disconnect() {
        port?.exitRemote(); port = nil; rings = nil; last = nil; screenSent = nil; state = ""
    }
    static func logSent(_ t: Double, _ what: String, _ n: Int) {
        sentLog.append((t, what, n)); if sentLog.count > 60 { sentLog.removeFirst(sentLog.count - 60) }
    }
    /// What the E16 must show now: MASTER on knob 1, the first row's other three dark, the apps from knob 5, all dimmed by
    /// the LED brightness.
    func look() -> Look {
        let m = Mixer.shared, ms = Master.shared
        let strips = Array(m.strips.prefix(E16Link.stripKnobs))
        let k = max(0, min(1, ledLevel))
        // at 0 the ring is black AND empty: nothing on the E16 may keep a glow
        func ring(_ c: [Int], _ amount: Double) -> Ring {
            if k <= 0.001 { return Ring(r: 0, g: 0, b: 0, amount: 0) }
            return Ring(r: Int((Double(c[0]) * k).rounded()), g: Int((Double(c[1]) * k).rounded()), b: Int((Double(c[2]) * k).rounded()), amount: amount)
        }
        let grey = [14, 14, 14]
        var labels: [String] = [], rings: [Ring] = []
        labels.append("MSTR")
        rings.append(ring(ms.mute ? grey : m.rgb7(Master.id), Double(Fader.pos(m.masterTarget()))))   // v49: where the knob sent it
        for _ in 1..<E16Link.firstStripKnob { labels.append(""); rings.append(Ring(r: 0, g: 0, b: 0, amount: 0)) }
        for i in 0..<E16Link.stripKnobs {
            guard i < strips.count else { labels.append(""); rings.append(Ring(r: 0, g: 0, b: 0, amount: 0)); continue }
            let s = strips[i]
            labels.append(String(s.name.replacingOccurrences(of: " ", with: "").prefix(4)))
            rings.append(ring(s.mute ? grey : m.rgb7(s.id), Double(Fader.pos(m.glideTarget(s)))))      // v49: the target, at once
        }
        for x in MidiMap.shared.onE16 {                                                             // v105: a mapped knob shows its control
            labels[x.knob] = x.label; rings[x.knob] = x.label.isEmpty ? Ring(r: 0, g: 0, b: 0, amount: 0) : ring(x.grey ? grey : m.rgb7(x.colour), x.amount)
        }
        return Look(name: "mixer", title: E16Tag.title("AUDIO MIXER", app: APP_NAME), labels: labels, rings: rings)   // v44: AAM in the right corner
    }
    /// what the E16 shows (for GET /e16): the last look sent, or the one it would get
    var shown: Look { last ?? look() }
    /// v42 (14.12.2026): the E16 has ONE owner. Ableton Live Assistant's E16 MODES (helpers/e16_modes.py) writes
    /// ~/.config/mantra-e16-owner.json while it holds the E16 (MIXING for Live); AAM then lets go without a word to the
    /// device (no EXIT: the other app holds Remote Mode), ignores the knobs, and takes the E16 again within 3 s when the
    /// file is gone or its pid is dead. Marko, 14.12.2026: "When I press Mixing on my E16 ... I'm controlling my mixer".
    private(set) var yieldedTo: String?
    /// v43: through the kit (kits/e16-badge): the holder chosen by a click on any app's badge; nobody chosen = AAM (default)
    static func otherOwner() -> String? {
        guard let h = E16Owner.holderName(), h != APP_NAME else { return nil }
        return h
    }
    /// who holds the E16: on the kit's notification (v49) and every half second
    private func checkOwner() {
        let other = E16Link.otherOwner()
        guard other != yieldedTo else { return }
        yieldedTo = other
        if let other {
            port?.onTimed = nil; port = nil; rings = nil; last = nil; screenSent = nil; state = "given to " + other   // the old port hears nothing more
            NSLog("AAM E16 yield: held by %@", other)
        } else {
            state = ""; NSLog("AAM E16 yield over: the E16 comes back")
            if on { connect() }
        }
    }
    private func tick() {
        ticks += 1
        if ticks % 12 == 0 { checkOwner() }
        if yieldedTo != nil { return }
        if on, port == nil, ticks % 75 == 0 { connect() }                                    // plugged in later: found within 3 s
        guard let port else { return }
        if ticks % 75 == 0, E16Port.endpoint(destinations: true, port: 1) == nil {           // unplugged
            self.port = nil; rings = nil; last = nil; screenSent = nil; state = "E16 not found"; return
        }
        let l = look()
        let screenOn = screen >= 0.5
        if l == last && screenSent == screenOn { return }
        if !screenOn {
            if screenSent != false { send(port, "OLED CLEAR (screen 0)", E16Message.clear); screenSent = false }
        } else if screenSent != true || last == nil || l.labels != last!.labels {
            send(port, "LABELS", E16Message.labels(title: l.title, labels: l.labels)); screenSent = true
        }
        if last == nil { rings?.reset() }
        if l != last { rings?.update(l.rings) }                                            // v49: the sender diffs and paces
        last = l
    }
    /// v49: the rings follow the hand in the same call (the sender paces them), not at the next 40 ms tick
    private func pushRings(test: Bool) {
        let l = look()
        if let rings, yieldedTo == nil { rings.update(l.rings) } else if test { dryRings.update(l.rings) }
    }
    /// v23: every message from the E16 as it arrived (time, bytes), the last 400, for GET /e16/log
    static var rawLog: [(Double, [UInt8])] = []
    /// POST /e16/inject: the same path as a real turn or push (tests without a hand on the knob)
    /// v49: `test` = a measurement: it works while another app holds the E16 (the faders move, nothing goes to the device; the
    /// rings go to a sender with no device behind it so their timing is still measured)
    func inject(_ b: [UInt8], test: Bool = false) { heard(b, at: CACurrentMediaTime(), test: test) }
    private func heard(_ b: [UInt8], at t0: Double, test: Bool = false) {
        E16Link.rawLog.append((t0, b)); if E16Link.rawLog.count > 400 { E16Link.rawLog.removeFirst(E16Link.rawLog.count - 400) }
        guard on, yieldedTo == nil || test, b.count >= 3 else { return }
        defer { pushRings(test: test) }
        if yieldedTo == nil, MidiMap.shared.heardE16(b, fine: shift) { return }                  // v105: a mapping wins over the fixed job
        let m = Mixer.shared
        let kind = b[0] & 0xF0
        if kind == 0xB0, (1...16).contains(Int(b[1])) {                                     // a turn, relative
            let knob = Int(b[1]) - 1
            let step = E16Message.step(b[2])
            E16Probe.turn(knob: knob, at: t0, step: step)
            // v21: MASTER, the Mac's volume. OXI Remote Mode sends a turn as a relative CC: clockwise 0x01...0x08, counter-
            // clockwise 0x7F...0x78 (two's complement), so step > 0 = clockwise = louder. v23: it glides there (the same Glide
            // as the strips) instead of jumping a step per message.
            if knob == 0 {
                m.glideMaster(to: m.masterTarget() + Float(step) * (shift ? 0.1 : 0.5))   // v33: dB, as every strip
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
    /// v49: a turn FOLLOWS (time constant `tau`, seconds): it moves from the first frame, no ease-in; nil = the spring (a push)
    var tau: CGFloat?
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
    func masterTarget() -> Float { Mixer.glides[Master.id].map { Fader.val($0.target) } ?? Master.shared.dbValue() }   // dB
    func stopMasterGlide() { Mixer.glides[Master.id] = nil }
    func glideMaster(to v: Float) {
        let ms = Master.shared
        guard ms.settable else { return }
        if ms.mute && v > -59.5 { ms.set(mute: false) }
        let t = Fader.pos(max(-60, min(12, v)))
        // v24: a new glide starts where the DEVICE is (the fader can be behind a change from outside)
        if let g = Mixer.glides[Master.id] { g.target = t; g.w = 22 } else { let g = Glide(target: t, w: 22); g.pos = Fader.pos(ms.dbValue()); Mixer.glides[Master.id] = g }
        Mixer.glides[Master.id]?.tau = Mixer.followTau; Mixer.glides[Master.id]?.vel = 0                 // v49: a turn follows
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
        let t = Fader.pos(max(-60, min(12, db)))
        let w: CGFloat = quick ? 22 : 9                 // a turn follows the hand closely; a push takes about half a second
        if let g = Mixer.glides[s.id] { g.target = t; g.w = w } else { let g = Glide(target: t, w: w); g.pos = Fader.pos(s.db); Mixer.glides[s.id] = g }
        // v49: a turn (quick) follows from the next frame; a push keeps the spring (ease in, ease out)
        if let g = Mixer.glides[s.id] { if quick { g.tau = Mixer.followTau; g.vel = 0 } else { g.tau = nil } }
        startGlideClock()
    }
    /// v49: the turn follower's time constant: 25 ms (63 % of a click in the first 25 ms, 95 % in 75 ms, a running hand
    /// trailed by 25 ms instead of the spring's 90 ms); big device steps (4 clicks at once) still arrive as a short slide
    static let followTau: CGFloat = 0.025
    /// one critically damped spring step over dt, in sub-steps of at most 1/240 s (stable at any frame time); v49: a follower
    /// glide (tau) moves exponentially toward the target, from the first frame
    private static func spring(_ g: Glide, _ x0: CGFloat, _ dt: CGFloat) -> CGFloat {
        if let tau = g.tau { g.vel = 0; return x0 + (g.target - x0) * (1 - exp(-dt / tau)) }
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
                var x = Mixer.spring(g, g.pos ?? Fader.pos(Master.shared.dbValue()), dt)
                if abs(g.target - x) < 0.0015 && abs(g.vel) < 0.01 {
                    x = g.target; Mixer.glides[id] = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { Master.shared.read() }   // the fader follows the device again
                }
                x = max(0, min(1, x)); g.pos = x
                Master.shared.applyDb(Fader.val(x))
                E16Probe.frame(id: id, pos: x)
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
            E16Probe.frame(id: id, pos: x)
        }
        if Mixer.glides.isEmpty { FrameClock.shared.stop() }
    }
}

// MARK: the light popup (v21-v27) and its parts (LightButton, SegmentMeter, Led) moved to MANTRA_MANIFEST kits/e16-badge
// (E16Kit.swift, v43, 14.12.2026): the same panel opens from the E16 badge of every app.

/// v49: the latency of a turn, measured inside the app (GET /e16/latency, POST /e16/latency/reset). Per turn: t0 = when CoreMIDI
/// delivered it (or the inject), `main` = when the main thread handled it, `move` = the first frame that moved that fader,
/// `there` = the first frame within 0.1 dB of where that turn sent it (or past it), `ring` = the first ring message carrying
/// that knob. Also the fader's positions frame by frame (the step sequence) for the last test.
enum E16Probe {
    struct Turn { let knob: Int; let id: String; let t0: Double; let main: Double; let target: Float; let dir: Float
        var move: Double?; var there: Double?; var ring: Double?; let startPos: CGFloat }
    static var turns: [Turn] = []
    static var trace: [(Double, String, Double)] = []          // (time, id, dB) every frame while a fader moves
    static func id(knob: Int) -> String? {
        if knob == 0 { return Master.id }
        let i = knob - E16Link.firstStripKnob, m = Mixer.shared
        return i >= 0 && i < m.strips.count ? m.strips[i].id : nil
    }
    /// called before the turn moves the target: records where it will send the fader
    static func turn(knob: Int, at t0: Double, step: Int) {
        guard let id = id(knob: knob) else { return }
        let m = Mixer.shared
        let from: Float = id == Master.id ? m.masterTarget() : (m.strips.first { $0.id == id }.map { m.glideTarget($0) } ?? 0)
        let to = max(-60, min(12, from + Float(step) * 0.5))
        let pos = Mixer.glides[id]?.pos ?? Fader.pos(id == Master.id ? Master.shared.dbValue() : (m.strips.first { $0.id == id }?.db ?? 0))
        turns.append(Turn(knob: knob, id: id, t0: t0, main: CACurrentMediaTime(), target: to, dir: to >= from ? 1 : -1, startPos: pos))
        if turns.count > 2000 { turns.removeFirst(turns.count - 2000) }
    }
    static func frame(id: String, pos: CGFloat) {
        let now = CACurrentMediaTime(), db = Fader.val(pos)
        trace.append((now, id, Double(db))); if trace.count > 4000 { trace.removeFirst(trace.count - 4000) }
        for i in turns.indices.reversed() where turns[i].id == id {
            if now - turns[i].t0 > 3 { break }
            if turns[i].move == nil, abs(pos - turns[i].startPos) > 0.00001 { turns[i].move = now }
            if turns[i].there == nil, (db - turns[i].target) * turns[i].dir >= -0.1 { turns[i].there = now }
        }
    }
    static func ringSent(_ t: Double, _ knobs: [Int]) {
        for i in turns.indices.reversed() {
            if t - turns[i].t0 > 3 { break }
            if turns[i].ring == nil, turns[i].t0 <= t, knobs.contains(turns[i].knob) { turns[i].ring = t }
        }
    }
    static func reset() { turns = []; trace = [] }
    static func stats(_ xs: [Double]) -> [String: Any] {
        let v = xs.sorted(); guard !v.isEmpty else { return ["n": 0] }
        func q(_ p: Double) -> Double { (v[min(v.count - 1, Int((Double(v.count - 1) * p).rounded()))] * 1000).rounded(toPlaces: 1) }
        return ["n": v.count, "median_ms": q(0.5), "p95_ms": q(0.95), "max_ms": q(1)]
    }
    static var json: [String: Any] {
        ["turns": turns.count,
         "main_thread": stats(turns.map { $0.main - $0.t0 }),
         "fader_moves": stats(turns.compactMap { t in t.move.map { $0 - t.t0 } }),
         "fader_there": stats(turns.compactMap { t in t.there.map { $0 - t.t0 } }),
         "ring_sent": stats(turns.compactMap { t in t.ring.map { $0 - t.t0 } }),
         "step_sequence_t_id_db": trace.suffix(1500).map { [$0.0.rounded(toPlaces: 4), $0.1, $0.2.rounded(toPlaces: 3)] as [Any] }]
    }
}
