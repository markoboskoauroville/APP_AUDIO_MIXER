// E16.swift (v11): the OXI E16 as the mixer's own controller, one to one.
// Marko, 12.12.2026: "E16 should be 1:1 automatically mapped to the mixer ... a button, it says E16. When this is green,
// then the E16 become a controller of this application with all its colors. It also get the colors from the application
// ... same colors and same layout on my E16."
// Knob n is strip n (the first sixteen): its ring has the strip's colour and stands where the fader stands; a turn moves the
// fader (0.5 dB a click, 0.1 dB with Shift held); a push switches the channel off or on (the ring goes grey), as the name tile
// does. The screen shows the first four letters of each app. The E16 is held in Remote Mode and given back (EXIT) when the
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
            m.set(s, db: s.db + Float(step) * (shift ? 0.1 : 0.5))
        } else if kind == 0x90 || kind == 0x80 {
            let note = Int(b[1]), down = kind == 0x90 && b[2] > 0
            if note == 16 { shift = down; return }
            if down, note < m.strips.count, note < 16 { let s = m.strips[note]; m.set(s, mute: !s.mute) }
        }
    }
}
