// Application Audio Mixer (Mantra). Marko, 12.12.2026: "You're going to develop a special Swift app. It's called Application
// Audio Mixer ... next to each fader there will be a meter, and everything will be in a vertical way ... vertical sliders, like
// a normal mixer, for a front-of-the-house mixer in the concerts." and "Call through API to application audio mixer."
// One strip per app that makes sound; the voice asks POST /duck and every other app goes down while it speaks.
import SwiftUI
import AppKit
import QuartzCore

let VERSION = 35
let APP_NAME = "Application Audio Mixer (Mantra)"

struct K {
    // v35 (Marko, 14.12.2026): the LiquidSonics / Illusion design language (MANTRA_MANIFEST modules/audio-design-language.md):
    // deep navy panels with soft gradients, bright blue accents. Audio apps are exempt from the warm palette.
    static let bg = LinearGradient(colors: [Color(red: 0.075, green: 0.105, blue: 0.170), Color(red: 0.045, green: 0.062, blue: 0.105)], startPoint: .top, endPoint: .bottom)
    static let strip = Color(red: 0.105, green: 0.140, blue: 0.220)
    static let stripFill = LinearGradient(colors: [Color(red: 0.125, green: 0.165, blue: 0.255), Color(red: 0.085, green: 0.115, blue: 0.188)], startPoint: .top, endPoint: .bottom)
    static let well = Color(red: 0.030, green: 0.045, blue: 0.085), line = Color(red: 0.45, green: 0.62, blue: 1).opacity(0.16), dim = Color(red: 0.62, green: 0.72, blue: 0.88).opacity(0.65)
    static let ink = Color(red: 0.86, green: 0.91, blue: 0.98)
    static let ledOff = Color(red: 0.10, green: 0.14, blue: 0.23)
    /// the strip colours as numbers: the window and the E16's rings use the same ones. v35: Illusion's blues and teals, a few muted accents
    static let rgb: [(Double, Double, Double)] = [(0.20, 0.55, 1.00), (0.22, 0.76, 0.84), (0.42, 0.48, 0.95), (0.30, 0.78, 0.62), (0.66, 0.52, 0.88), (0.86, 0.66, 0.44)]
    static let accent = Color(red: 0.20, green: 0.55, blue: 1.0)
    static let colours: [Color] = rgb.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
}

/// v26: a fader's value as the screen shows it, in a small object of its own: only the cap and the number watch it, so a
/// glide redraws them and nothing else (Marko, 13.12.2026: "moving sliders smoothly ... It must be smooth.")
final class Live: ObservableObject {
    @Published var v: Float
    init(_ v: Float) { self.v = v }
}
/// v26: a strip's two meter values, the same idea: 25 updates a second redraw the two bars only
final class Levels: ObservableObject {
    @Published var l: Float = 0
    @Published var r: Float = 0
}
struct MeterPair: View {
    @ObservedObject var lv: Levels
    var body: some View { HStack(spacing: 2) { Meter(v: lv.l); Meter(v: lv.r) } }
}
/// a text that follows a Live value (the dB readout, MASTER's %)
struct LiveText: View {
    @ObservedObject var live: Live
    let text: (Float) -> String
    var body: some View { Text(text(live.v)) }
}
/// v26, for GET /e16/log: when a cap was drawn again (time), the last 2000
enum CapTrace {
    static var times: [Double] = []
    static func note() { times.append(CACurrentMediaTime()); if times.count > 2400 { times.removeFirst(400) } }
}

/// one meter column as LED dots (v35): green, amber from -12 dB, red from -3 dB; v = 0...1 over -60...0 dB
struct Meter: View {
    let v: Float
    var body: some View {
        Canvas { ctx, size in
            let n = 36, gap: CGFloat = 1.5
            let h = (size.height - gap * CGFloat(n - 1)) / CGFloat(n)
            for i in 0..<n {
                let frac = Float(i) / Float(n)
                let y = size.height - CGFloat(i + 1) * h - CGFloat(i) * gap
                let lit = frac < v
                let on: Color = frac >= 0.96 ? .red : (frac >= 0.80 ? Color(red: 1, green: 0.76, blue: 0.22) : Color(red: 0.30, green: 0.85, blue: 0.48))
                ctx.fill(Path(roundedRect: CGRect(x: 0, y: y, width: size.width, height: max(1, h)), cornerRadius: 1.5), with: .color(lit ? on : K.ledOff))
            }
        }.frame(width: 7)
    }
}

/// what a fader's travel means (v21): dB for the app strips, a plain 0...1 for MASTER (the Mac's volume) and for the E16's
/// LED brightness. One Fader for all of them, never a second copy.
struct FaderScale {
    let lo: Float, hi: Float
    let marks: [Float]
    let strong: Float?                 // the mark drawn brighter (0 dB)
    let label: ((Float) -> String)?    // v33: the text printed beside each tick (nil = none)
    let home: Float?                   // where a double click sends it (nil = nowhere)
    let pos: (Float) -> CGFloat
    let val: (CGFloat) -> Float
    /// v33 (Marko, 14.12.2026): ONE scale for every channel and MASTER: -inf at the bottom to +12 dB at the top, the ticks printed
    static let db = FaderScale(lo: -60, hi: 12, marks: [12, 6, 0, -6, -12, -24, -40, -60], strong: 0, label: { dbMark($0) }, home: 0, pos: Fader.pos, val: Fader.val)
    static func linear(_ lo: Float, _ hi: Float, home: Float?) -> FaderScale {
        let span = hi - lo
        let marks: [Float] = [0.25, 0.5, 0.75, 1].map { lo + span * $0 }
        return FaderScale(lo: lo, hi: hi, marks: marks, strong: nil, label: nil, home: home,
                          pos: { v in CGFloat((v - lo) / span) }, val: { p in lo + Float(p) * span })
    }
}

/// a vertical fader, -60 (off) at the bottom, 0 dB at 80 % of the travel, +6 at the top; double click = 0 dB
struct Fader: View {
    @Binding var db: Float
    @State private var lastTap = Date.distantPast
    let tint: Color
    let scale: FaderScale
    /// v26: when given, the cap watches this value on its own (only the cap redraws while it moves)
    let live: Live?
    /// explicit: the private @State would make the memberwise init file-private, and E16.swift uses this fader too
    init(db: Binding<Float>, tint: Color, scale: FaderScale = .db, live: Live? = nil) { _db = db; self.tint = tint; self.scale = scale; self.live = live }
    /// v33: a console taper, wider near 0 dB: (dB, travel) corners, straight between them. -60 is "-inf" (silence), +12 the top.
    static let taper: [(Float, CGFloat)] = [(-60, 0), (-40, 0.16), (-24, 0.34), (-12, 0.52), (-6, 0.64), (0, 0.76), (6, 0.88), (12, 1)]
    static func pos(_ db: Float) -> CGFloat {
        let d = max(-60, min(12, db))
        for i in 1..<taper.count where d <= taper[i].0 {
            let a = taper[i - 1], b = taper[i]
            return a.1 + (b.1 - a.1) * CGFloat((d - a.0) / (b.0 - a.0))
        }
        return 1
    }
    static func val(_ p: CGFloat) -> Float {
        let q = max(0, min(1, p))
        for i in 1..<taper.count where q <= taper[i].1 {
            let a = taper[i - 1], b = taper[i]
            return a.0 + (b.0 - a.0) * Float((q - a.1) / (b.1 - a.1))
        }
        return 12
    }
    var body: some View {
        GeometryReader { g in
            let h = g.size.height - 34
            let sc = scale
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 2.5).fill(K.well).overlay(RoundedRectangle(cornerRadius: 2.5).stroke(K.line, lineWidth: 1)).frame(width: 5).frame(maxHeight: .infinity).padding(.vertical, 17).offset(x: 15)
                ForEach(sc.marks, id: \.self) { m in
                    let strong = sc.strong == m
                    HStack(spacing: 2) {
                        Rectangle().fill(strong ? K.accent : K.dim.opacity(0.7)).frame(width: strong ? 8 : 5, height: 1)
                        if let t = sc.label?(m) { Text(t).font(.system(size: 8, weight: strong ? .bold : .regular).monospacedDigit()).foregroundStyle(strong ? K.accent : K.dim).fixedSize() }
                    }.offset(x: 35, y: 17 + h * (1 - sc.pos(m)) - 5)
                }
                if let live {
                    FaderCap(live: live, h: h, tint: tint, pos: sc.pos).offset(x: 2)
                } else {
                    FaderCapShape(tint: tint).offset(x: 2, y: h * (1 - max(0, min(1, sc.pos(db)))))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { e in
                    let p = max(0, min(1, 1 - (e.location.y - 17) / h))
                    db = max(sc.lo, min(sc.hi, sc.val(p)))
                }
                .onEnded { e in                                   // a double click puts the fader back home (0 dB)
                    guard abs(e.translation.height) < 3, abs(e.translation.width) < 3, let home = sc.home else { return }
                    if Date().timeIntervalSince(lastTap) < 0.4 { db = home; lastTap = .distantPast } else { lastTap = Date() }
                })
        }
    }
}

/// v33: the text on a fader's tick, and the dB readout of every channel and MASTER ("-3.5 dB", never a percent)
func dbMark(_ v: Float) -> String { v <= -59.5 ? "-inf" : (v > 0 ? "+\(Int(v))" : "\(Int(v))") }
func dbText(_ v: Float) -> String { v <= -59.5 ? "-inf dB" : String(format: "%+.1f dB", v) }

/// the cap of a fader
struct FaderCapShape: View {
    let tint: Color
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Color(red: 0.26, green: 0.31, blue: 0.42), Color(red: 0.11, green: 0.14, blue: 0.21)], startPoint: .top, endPoint: .bottom))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(K.line.opacity(2), lineWidth: 1))
            .overlay(Capsule().fill(Color.white.opacity(0.92)).frame(width: 20, height: 2))
            .overlay(alignment: .bottom) { Capsule().fill(tint).frame(width: 20, height: 3).padding(.bottom, 4) }
            .frame(width: 30, height: 34).shadow(color: .black.opacity(0.6), radius: 3, y: 2)
    }
}
/// v26: the cap that watches its Live value: the one view that redraws on every frame of a glide
struct FaderCap: View {
    @ObservedObject var live: Live
    let h: CGFloat
    let tint: Color
    let pos: (Float) -> CGFloat
    var body: some View {
        CapTrace.note()
        let p = max(0, min(1, pos(live.v)))
        return FaderCapShape(tint: tint).offset(y: h * (1 - p))
    }
}

struct StripView: View {
    @ObservedObject var s: Strip
    @ObservedObject var m = Mixer.shared
    @State private var picking = false
    var body: some View {
        let tint = m.tint(s.id)
        let tile = m.rgb7(s.id)
        VStack(spacing: 6) {
            Group { if let i = s.icon { Image(nsImage: i).resizable() } else { Image(systemName: "waveform").resizable().scaledToFit().padding(6) } }
                .frame(width: 30, height: 30).opacity(s.sounding ? 1 : 0.4)
            LiveText(live: s.live) { dbText($0) }.font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(s.clip ? Color.white : K.accent)
                .frame(width: 70, height: 20).background(s.clip ? Color.red.opacity(0.85) : K.well, in: RoundedRectangle(cornerRadius: 3))
                .help(s.clip ? "CLIP: this channel is above full scale; the limiter holds it" : "")
            StripOutMenu(s: s)
            RackView(s: s, tint: tint)
            HStack(spacing: 5) {
                MeterPair(lv: s.levels).padding(.vertical, 17)
                Fader(db: Binding(get: { s.db }, set: { m.stopGlide(s); m.set(s, db: $0) }), tint: tint, live: s.live).frame(width: 66)
            }.frame(maxHeight: .infinity)
            Text(m.ducked(s) ? "DUCKED" : " ").font(.system(size: 9, weight: .bold)).foregroundStyle(K.accent)
            // v10 (Marko, 12.12.2026): the name tile is the channel's on/off button, as the track button in Ableton Live:
            // a click greys it out and the channel is silent; a click again brings it back.
            // v21: a right click on the name tile chooses the channel's colour (the E16's colours), kept for this app
            Button { m.set(s, mute: !s.mute) } label: {
                Text(s.name).font(.system(size: 11, weight: .semibold)).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 74, height: 34)
                    .background(s.mute ? Color(white: 0.28) : tint.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(s.mute ? Color(white: 0.55) : E16Palette.ink(tile))
            }.buttonStyle(.plain).pressHover()
                .overlay(RightClick { picking = true })
                .popover(isPresented: $picking, arrowEdge: .bottom) { ColourPicker(id: s.id, name: s.name) }
                .help(s.error.isEmpty ? (s.mute ? "\(s.name): off. Click to switch the channel on. Right-click: its colour." : "\(s.name): click to switch the channel off. Right-click: its colour.") : s.error)
        }
        .padding(.vertical, 10).frame(width: 112).background(K.stripFill, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(K.line, lineWidth: 1))
        .overlay(alignment: .top) { if !s.error.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).padding(2) } }
    }
}

/// The one mixer view (v17): the same Root is the panel under the menu-bar icon (inWindow false) and the detached window
/// (inWindow true, with the plugin drawer). Never a second copy.
struct Root: View {
    @ObservedObject var m = Mixer.shared
    @ObservedObject var shell = Shell.shared
    var inWindow = true
    var body: some View {
        HStack(spacing: 0) {
            main
            if inWindow && m.drawerOpen { Divider(); Drawer() }
        }.background(K.bg).foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark)
        .onChange(of: m.drawerOpen) { _ in if inWindow { DispatchQueue.main.async { m.fitWindow() } } }
        .onChange(of: m.panelUnit?.id) { _ in if inWindow { DispatchQueue.main.async { m.fitWindow() } } }
        .onChange(of: m.panelStrip?.fx.count) { _ in if inWindow { DispatchQueue.main.async { m.fitWindow() } } }
    }
    // the header in four groups (v18), each laid out at its full width
    var title: some View {
        HStack(spacing: 12) {
            // v32: RESET, the first button at the upper left
            Button { m.resetAll() } label: {
                Text("RESET").font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(K.accent)
                    .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().pressHover().help("Reset: every app fader to 0 dB (no gain, no cut) and un-muted")
                .accessibilityLabel("Reset all faders").accessibilityIdentifier("reset")
            // v17 (Marko, 12.12.2026: "you don't write the full name ... Just first letters, three letters"): AAM
            HStack(spacing: 6) {
                if !inWindow { Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(K.dim) }
                Text(Shell.title).font(.system(size: 15, weight: .thin)).tracking(8); Text("v\(VERSION)").font(.system(size: 11)).foregroundStyle(K.dim)
            }
            .padding(.horizontal, 4).padding(.vertical, 3)
            .overlay(DragOut(tip: inWindow ? "\(APP_NAME). Drag to move the window." : "\(APP_NAME). Drag away from the menu bar to detach."))
            if m.duckDb < 0 { Text("DUCK \(Int(m.duckDb)) dB").font(.system(size: 11, weight: .bold)).foregroundStyle(K.accent) }
        }.fixedSize()
    }
    var levels: some View {
        HStack(spacing: 12) {
            KnobArc(frac: Double(m.duckDepth + 60) / 57).frame(width: 24, height: 24)
            Text("DUCK DEPTH").font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(K.dim)
            Stepper(value: Binding(get: { m.duckDepth }, set: { m.duckDepth = max(-60, min(-3, $0)); UserDefaults.standard.set(m.duckDepth, forKey: "duckDepth") }), in: -60 ... -3, step: 3) {
                Text("\(Int(m.duckDepth)) dB").font(.system(size: 11).monospacedDigit()).foregroundStyle(K.accent)
            }
            DefaultOutMenu()
            E16Button().pressHover()
        }.fixedSize()
    }
    var actions: some View {
        HStack(spacing: 12) {
            Button("Close all other audio processing") { m.takeOver() }.controlSize(.small).help("Quits SoundSource and other per-app sound processors, so this mixer alone controls the output")
            Button("Test duck") { if m.duckDb < 0 { m.unduck() } else { m.duck(db: nil, exceptPids: [], exceptNames: [], seconds: 5) } }.controlSize(.small)
        }.fixedSize()
    }
    var icons: some View {
        HStack(spacing: 8) {
            // the plugin drawer needs the window: from the menu-bar panel this button detaches and opens it
            HeadIcon(symbol: "sidebar.right", tint: inWindow && m.drawerOpen ? K.accent : .white,
                     help: "Plugin panel: Mantra PatchWork and the plugin you work on", id: "drawer") { if inWindow { m.drawerOpen.toggle() } else { m.drawerOpen = true } }
            if inWindow {
                TopButton()
                HeadIcon(symbol: "menubar.arrow.up.rectangle", help: "Attach to menu bar", id: "attach") { shell.attach() }
            } else {
                HeadIcon(symbol: "macwindow.on.rectangle", help: "Detach: the mixer in its own window", id: "detach") { shell.detach() }
            }
            GearButton { Button("Check for an update") { Updater.checkAtStart(delay: 0, manual: true) } }.pressHover()
            QuitX().pressHover()
        }.fixedSize()
    }
    var main: some View {
        VStack(spacing: 0) {
            // v18: the header never cuts a word. One row when the width allows, else two, else three (in the 640 pt panel of
            // the menu bar v17 showed "AA M", "Duc k dep th" and two buttons as "…").
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; Spacer(minLength: 8); levels; actions; icons }
                VStack(spacing: 6) {
                    HStack(spacing: 12) { title; Spacer(minLength: 8); icons }
                    HStack(spacing: 12) { levels; Spacer(minLength: 8); actions }
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) { title; Spacer(minLength: 8); icons }
                    HStack(spacing: 12) { levels; Spacer(minLength: 0) }
                    HStack(spacing: 12) { actions; Spacer(minLength: 0) }
                }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if !m.rivalConflict.isEmpty { Text(m.rivalConflict).font(.system(size: 12)).foregroundStyle(.orange).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
            if !m.permission.isEmpty { Text(m.permission).font(.system(size: 12)).foregroundStyle(.yellow).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(K.well) }
            // v21: MASTER first on the left, then a wider gap and a hairline, then the apps (they scroll, MASTER stays)
            HStack(spacing: 0) {
                MasterStrip().padding(.leading, 10).padding(.vertical, 10)
                Rectangle().fill(K.line).frame(width: 1).padding(.vertical, 18).padding(.horizontal, 9)
                if m.strips.isEmpty {
                    Text("No app is making sound. A strip appears when one does.").font(.system(size: 13)).foregroundStyle(K.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.horizontal) {
                        HStack(spacing: 6) {
                            ForEach(m.strips) { s in StripView(s: s) }
                        }.padding(.vertical, 10).padding(.trailing, 10)
                    }
                }
            }
        }
        .background(K.bg).foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark).frame(minWidth: 520, minHeight: 500)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        E16Link.migrate(); Master.shared.start(); Mixer.shared.start(); Api.shared.start(); Updater.checkAtStart(); E16Link.shared.start()
        // the mixer in the menu bar (Marko, 12.12.2026: "the icon for the menu bar ... very similar as SoundSource"), and since
        // v17 detachable into its own window (Detach.swift)
        Shell.shared.start()
    }
    /// a click on the Dock icon shows the mixer's window, as the window of v16 did
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Shell.shared.detach() }
        return true
    }
    func applicationWillTerminate(_ n: Notification) { Shell.shared.willQuit(); Mixer.shared.flushSaves(); E16Link.shared.disconnect(); Mixer.shared.saveAllRacks(); Mixer.shared.teardownAll() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

@main struct AppAudioMixer: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var d
    // v17: no SwiftUI window; the one window is Shell's (detached mixer), the panel is the menu-bar popover
    // v20: the Settings scene's own "Settings…" (⌘,) opened an empty window; it now opens the mixer's window, whose gear holds
    // the app's settings (Check for an update, Uninstall). No empty window anywhere.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) { Button("Settings…") { Shell.shared.detach() }.keyboardShortcut(",") } }
    }
}

/// "E16": green = the OXI E16 is connected and controls this mixer; amber = not found (it connects when plugged in).
/// v27 (Marko, 13.12.2026: "disabling OX E16 is not needed. It's always enabled, and now left-click is opening up light
/// control"): no on/off any more; a left click (and a right click, as before) opens the light control (E16Brightness).
struct E16Button: View {
    @ObservedObject var e = E16Link.shared
    @State private var bright = false
    var body: some View {
        Button { bright.toggle() } label: {
            // v27b (Marko, 13.12.2026: "just make it the same as before, same look"): the v26 badge, word only
            Text("E16").font(.system(size: 11, weight: .bold)).frame(width: 38, height: 20)
                .background(e.connected ? Color.green : Color.orange, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.black)
        }.buttonStyle(.plain)
        .overlay(RightClick { bright = true })
        .popover(isPresented: $bright, arrowEdge: .bottom) { E16Brightness() }
        .help(e.connected ? "The OXI E16 controls this mixer: knob 1 = MASTER, knobs 5-16 = the apps. Click: its lights and screen." : "The OXI E16 is not found. It connects by itself when it is plugged in. Click: its lights and screen.")
    }
}

/// v21 MASTER: the Mac's own volume (Master.swift), the first strip, in the same look as the app strips. Nothing is captured.
struct MasterStrip: View {
    @ObservedObject var ms = Master.shared
    @ObservedObject var m = Mixer.shared
    @State private var picking = false
    var body: some View {
        let tint = m.tint(Master.id)
        let tile = m.rgb7(Master.id)
        VStack(spacing: 6) {
            Image(systemName: ms.mute ? "speaker.slash.fill" : "speaker.wave.3.fill").font(.system(size: 18)).frame(width: 30, height: 30)
                .foregroundStyle(ms.mute ? K.dim : tint)
            LiveText(live: ms.live) { [mute = ms.mute, settable = ms.settable] v in settable ? (mute ? "muted" : dbText(v)) : "fixed" }.font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(m.strips.contains { $0.clip } ? Color.white : K.accent)
                .frame(width: 70, height: 20).background(m.strips.contains { $0.clip } ? Color.red.opacity(0.85) : K.well, in: RoundedRectangle(cornerRadius: 3))
            Text(ms.device.isEmpty ? "no output" : ms.device).font(.system(size: 9, weight: .medium)).lineLimit(1).foregroundStyle(K.dim)
                .frame(width: 74, height: 14).help("The Mac's default output: MASTER is its volume")
            Text("SYSTEM").font(.system(size: 9, weight: .bold)).foregroundStyle(K.dim).frame(width: 70, height: 16)
                .background(K.well.opacity(0.5), in: RoundedRectangle(cornerRadius: 3))
            HStack(spacing: 5) {
                MeterPair(lv: ms.levels).padding(.vertical, 17)
                    .help("The loudest app after its fader: what this mixer hands the output, before the system volume")
                Fader(db: Binding(get: { ms.live.v }, set: { ms.set(db: $0) }), tint: tint, live: ms.live).frame(width: 66)
                    .allowsHitTesting(ms.settable).opacity(ms.settable ? 1 : 0.35)
            }.frame(maxHeight: .infinity)
            // v26: the same fixed place also says when another app changes the volume while MASTER moves (no layout shift)
            Text(!ms.settable ? "No volume on this device" : (ms.warning.isEmpty ? " " : ms.warning)).font(.system(size: 9, weight: .medium)).foregroundStyle(.orange)
                .lineLimit(2).multilineTextAlignment(.center).frame(width: 78, height: 24).minimumScaleFactor(0.7)
                .help(ms.warning.isEmpty ? "" : "Another app moved the Mac's volume while MASTER was moving; MASTER kept its own value. The volume keys, Control Centre, or MIDI to Key Stroke listening to the E16's knob 1.")
            Button { ms.set(mute: !ms.mute) } label: {
                Text("MASTER").font(.system(size: 11, weight: .bold)).tracking(1)
                    .frame(width: 74, height: 34)
                    .background(ms.mute ? Color(white: 0.28) : tint.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(ms.mute ? Color(white: 0.55) : E16Palette.ink(tile))
            }.buttonStyle(.plain).pressHover().disabled(!ms.canMute)
                .overlay(RightClick { picking = true })
                .popover(isPresented: $picking, arrowEdge: .bottom) { ColourPicker(id: Master.id, name: "MASTER") }
                .help(ms.mute ? "MASTER: the Mac is muted. Click to un-mute. Right-click: its colour." : "MASTER: the Mac's volume (the same as the volume keys). Click to mute the Mac. Right-click: its colour.")
        }
        .padding(.vertical, 10).frame(width: 112)
        .background(K.stripFill, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(K.line, lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.35), lineWidth: 1))
    }
}

/// v35: a knob in the Illusion manner: a dark round cap, a short white pointer and a lit arc in the accent colour showing the value (frac 0...1)
struct KnobArc: View {
    let frac: Double
    var body: some View {
        let f = max(0, min(1, frac))
        ZStack {
            Circle().trim(from: 0.125, to: 0.875).stroke(K.ledOff, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(90))
            Circle().trim(from: 0.125, to: 0.125 + 0.75 * f).stroke(K.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(90))
            Circle().fill(LinearGradient(colors: [Color(red: 0.24, green: 0.28, blue: 0.38), Color(red: 0.08, green: 0.10, blue: 0.16)], startPoint: .top, endPoint: .bottom)).padding(4)
            Capsule().fill(Color.white).frame(width: 1.5, height: 6).offset(y: -5).rotationEffect(.degrees(-135 + 270 * f))
        }
    }
}
