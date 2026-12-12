// E16.swift (v11): the OXI E16 as the mixer's own controller, one to one.
// Marko, 12.12.2026: "E16 should be 1:1 automatically mapped to the mixer ... a button, it says E16. When this is green,
// then the E16 become a controller of this application with all its colors. It also get the colors from the application
// ... same colors and same layout on my E16."
// Knob n is strip n (the first sixteen): its ring has the strip's colour and stands where the fader stands; a turn moves the
// fader (0.5 dB a click, 0.1 dB with Shift held); a push sends the fader to 0 dB, and from 0 dB to silence (v12). The screen shows the first four letters of each app. The E16 is held in Remote Mode and given back (EXIT) when the
// button is switched off or the app quits.
import SwiftUI
import AppKit

final class E16Link: ObservableObject {
    static let shared = E16Link()
    @Published var on = UserDefaults.standard.bool(forKey: "e16")
    @Published var state = ""                     // "" | "connected" | "E16 not found"
    private var port: E16Port?
    private var timer: Timer?
    private var last: Look?
    private var shift = false
    private var connecting = false
    private var ticks = 0
    var connected: Bool { port != nil }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.tick() }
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
                self.port = p; self.last = nil
                self.state = p == nil ? "E16 not found" : "connected"
            }
        }
    }
    func disconnect() {
        port?.exitRemote(); port = nil; last = nil; state = ""
    }
    /// What the E16 must show now: the mixer's own layout and colours.
    func look() -> Look {
        let strips = Array(Mixer.shared.strips.prefix(16))
        var labels: [String] = [], rings: [Ring] = []
        for i in 0..<16 {
            guard i < strips.count else { labels.append(""); rings.append(Ring(r: 0, g: 0, b: 0, amount: 0)); continue }
            let s = strips[i]
            labels.append(String(s.name.replacingOccurrences(of: " ", with: "").prefix(4)))
            let c = K.rgb[i % K.rgb.count]
            let amount = Double(Fader.pos(s.db))
            if s.mute { rings.append(Ring(r: 14, g: 14, b: 14, amount: amount)) }
            else { rings.append(Ring(r: Int(c.0 * 127), g: Int(c.1 * 127), b: Int(c.2 * 127), amount: amount)) }
        }
        return Look(name: "mixer", title: "AUDIO MIXER", labels: labels, rings: rings)
    }
    private func tick() {
        ticks += 1
        if on, port == nil, ticks % 30 == 0 { connect() }                                    // plugged in later: found within 3 s
        guard let port else { return }
        if ticks % 30 == 0, E16Port.endpoint(destinations: true, port: 1) == nil {           // unplugged
            self.port = nil; last = nil; state = "E16 not found"; return
        }
        let l = look()
        if l == last { return }
        if last == nil || l.labels != last!.labels { port.send(E16Message.labels(title: l.title, labels: l.labels)) }
        port.send(E16Message.rings(l.rings))
        last = l
    }
    private func heard(_ b: [UInt8]) {
        guard on, b.count >= 3 else { return }
        let m = Mixer.shared
        let kind = b[0] & 0xF0
        if kind == 0xB0, (1...16).contains(Int(b[1])) {                                     // a turn, relative
            let i = Int(b[1]) - 1
            guard i < m.strips.count else { return }
            let raw = Int(b[2]), step = raw < 64 ? raw : raw - 128
            let s = m.strips[i]
            m.glide(s, to: m.glideTarget(s) + Float(step) * (shift ? 0.1 : 0.5), quick: true)
        } else if kind == 0x90 || kind == 0x80 {
            let note = Int(b[1]), down = kind == 0x90 && b[2] > 0
            if note == 16 { shift = down; return }
            // v12 (Marko, 12.12.2026: "one press is zero, second press is infinity silence ... driving the fader itself"):
            // a push moves the fader: to 0 dB, and from 0 dB down to silence. It never switches the channel off.
            if down, note < m.strips.count, note < 16 {
                let s = m.strips[note]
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
final class Glide { var target: CGFloat; var vel: CGFloat = 0; var w: CGFloat; init(target: CGFloat, w: CGFloat) { self.target = target; self.w = w } }
extension Mixer {
    private static var glides: [String: Glide] = [:]
    private static var glideTimer: Timer?
    /// where the fader is going (its place now when it is not moving), in dB
    func glideTarget(_ s: Strip) -> Float { Mixer.glides[s.id].map { Fader.val($0.target) } ?? s.db }
    func stopGlide(_ s: Strip) { Mixer.glides[s.id] = nil }
    func glide(_ s: Strip, to db: Float, quick: Bool) {
        let t = Fader.pos(max(-60, min(6, db)))
        let w: CGFloat = quick ? 22 : 9                 // a turn follows the hand closely; a push takes about half a second
        if let g = Mixer.glides[s.id] { g.target = t; g.w = w } else { Mixer.glides[s.id] = Glide(target: t, w: w) }
        if Mixer.glideTimer == nil {
            Mixer.glideTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.glideStep(1.0 / 60) }
        }
    }
    private func glideStep(_ dt: CGFloat) {
        for (id, g) in Mixer.glides {
            guard let s = strips.first(where: { $0.id == id }) else { Mixer.glides[id] = nil; continue }
            var x = Fader.pos(s.db)
            g.vel += ((g.target - x) * g.w * g.w - 2 * g.w * g.vel) * dt        // critically damped: no overshoot
            x += g.vel * dt
            if abs(g.target - x) < 0.0015 && abs(g.vel) < 0.01 { x = g.target; Mixer.glides[id] = nil }
            set(s, db: Fader.val(max(0, min(1, x))))
        }
        if Mixer.glides.isEmpty { Mixer.glideTimer?.invalidate(); Mixer.glideTimer = nil }
    }
}
