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

final class E16Link: ObservableObject {
    static let shared = E16Link()
    @Published var on = UserDefaults.standard.bool(forKey: "e16")
    @Published var state = ""                     // "" | "connected" | "E16 not found"
    /// v21 (Marko, 13.12.2026: "the master brightness for the whole controller for LEDs. In the nighttime, they don't kill my
    /// eyes"): 5 ... 100 %, every colour sent to the E16 is multiplied by it. Kept.
    @Published var brightness: Double = UserDefaults.standard.object(forKey: "e16Brightness") as? Double ?? 1
    static let minBrightness = 0.05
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
    /// What the E16 must show now: MASTER on knob 1, the first row's other three dark, the apps from knob 5, all dimmed by
    /// the LED brightness.
    func look() -> Look {
        let m = Mixer.shared, ms = Master.shared
        let strips = Array(m.strips.prefix(E16Link.stripKnobs))
        let k = max(E16Link.minBrightness, min(1, brightness))
        func ring(_ c: [Int], _ amount: Double) -> Ring {
            Ring(r: Int((Double(c[0]) * k).rounded()), g: Int((Double(c[1]) * k).rounded()), b: Int((Double(c[2]) * k).rounded()), amount: amount)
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
            let knob = Int(b[1]) - 1
            let raw = Int(b[2]), step = raw < 64 ? raw : raw - 128
            if knob == 0 {                                                                  // v21: MASTER, the Mac's volume
                let ms = Master.shared
                ms.set(vol: ms.vol + Float(step) * (shift ? 0.0025 : 0.01))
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

// MARK: v21, the LEDs' brightness. Marko, 13.12.2026: "a slider, exactly the same slider ... popping up when I right-click on
// e16 ... It shows the lightness very sexy with this woo meter, but this time woo meter is making segments, like old W meters
// with multiple square LEDs in that style, to see how much brightness is there. Make it sexy and beautiful, please."

/// the popup: the app's own fader beside a column pair of square LEDs, lit to the brightness, green to amber to red
struct E16Brightness: View {
    @ObservedObject var e = E16Link.shared
    var body: some View {
        let pct = Int((e.brightness * 100).rounded())
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: e.brightness < 0.35 ? "moon.fill" : "sun.max.fill").font(.system(size: 11)).foregroundStyle(.orange)
                Text("E16 LEDs").font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 6)
                Text("\(pct) %").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(.orange)
            }
            HStack(alignment: .top, spacing: 12) {
                Fader(db: Binding(get: { Float(e.brightness) }, set: { e.setBrightness(Double($0)) }), tint: .orange,
                      scale: .linear(Float(E16Link.minBrightness), 1, home: 1)).frame(width: 40)
                SegmentMeter(v: e.brightness).padding(.vertical, 12)
            }.frame(height: 220)
            Text(e.connected ? "Every ring of the E16. Kept." : "Every ring of the E16, when it is connected. Kept.")
                .font(.system(size: 9)).foregroundStyle(K.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 150).background(K.bg).foregroundStyle(.white).preferredColorScheme(.dark)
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
