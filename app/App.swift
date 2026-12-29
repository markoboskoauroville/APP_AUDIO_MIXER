// Application Audio Mixer (Mantra). Marko, 12.12.2026: "You're going to develop a special Swift app. It's called Application
// Audio Mixer ... next to each fader there will be a meter, and everything will be in a vertical way ... vertical sliders, like
// a normal mixer, for a front-of-the-house mixer in the concerts." and "Call through API to application audio mixer."
// One strip per app that makes sound; the voice asks POST /duck and every other app goes down while it speaks.
import SwiftUI
import AppKit
import QuartzCore

let VERSION = 110
let APP_NAME = "Application Audio Mixer (Mantra)"

struct K {
    // v36 (Marko, 14.12.2026): the looks come from the shared skin kit (Skins.swift, MANTRA_MANIFEST kits/audio-skins): PLATES (the
    // default, "forget the blue this is a role model"), FOUNDRY, HEAVEN, COPPER. Everything here is read live from the skin in force.
    static var sk: Skin { SkinStore.shared.skin }
    static var bg: LinearGradient { sk.bg }
    static var strip: Color { sk.panelTop }
    static var stripFill: LinearGradient { sk.panelFill }
    static var glow: RadialGradient { sk.glow }
    static var well: Color { sk.well }
    static var line: Color { sk.line }
    static var dim: Color { sk.dim }
    static var ink: Color { sk.ink }
    static var ledOff: Color { sk.ledOff }
    /// the strip colours as numbers: the window and the E16's rings use the same ones
    static var rgb: [(Double, Double, Double)] { sk.strips }
    static var accent: Color { sk.accent }
    static var accent2: Color { sk.accent2 }
    static var meterBar: Color { sk.meterBar }
    static var hot: Color { sk.hot }
    static var clipRed: Color { sk.clip }
    static var colours: [Color] { rgb.map { Color(red: $0.0, green: $0.1, blue: $0.2) } }
    /// titles, labels and names; numbers and readouts
    static func cond(_ size: CGFloat) -> Font { sk.label(size) }
    static func val(_ size: CGFloat) -> Font { sk.value(size) }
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
    var body: some View {
        // v36: the scale, the two bars, and a red clip light over them that lights at 0 dB
        HStack(spacing: 2) { MeterScale(); Meter(v: lv.l); Meter(v: lv.r) }
            .overlay(alignment: .top) {
                let clip = max(lv.l, lv.r) >= 0.995
                Circle().fill(clip ? K.clipRed : K.ledOff).frame(width: 6, height: 6)
                    .shadow(color: clip ? K.clipRed.opacity(0.9) : .clear, radius: 4).offset(x: 9, y: -14)
            }
    }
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

/// one meter bar: the skin's own (solid bars or LED dots). v = 0...1 over -60...0 dB
struct Meter: View {
    let v: Float
    var body: some View { SkinMeter(v: v, width: 7) }
}
/// the printed dB scale of the meters: -60 ... 0 (the bar's own scale), in small condensed figures
struct MeterScale: View {
    static let marks: [Int] = [0, -12, -24, -36, -48, -60]
    var body: some View {
        GeometryReader { g in
            ForEach(MeterScale.marks, id: \.self) { d in
                Text("\(d)").font(K.val(9)).foregroundStyle(d == 0 ? K.accent : K.dim).fixedSize()
                    .frame(width: 16, alignment: .trailing)
                    .position(x: 8, y: g.size.height * CGFloat(Float(-d) / 60))
            }
        }.frame(width: 16)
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
    @State private var dragging = false          // v47: while the hand is on the fader, the mark it passes lights up
    let tint: Color
    let scale: FaderScale
    /// v26: when given, the cap watches this value on its own (only the cap redraws while it moves)
    let live: Live?
    var noteAs: String? = nil        // v109: the strip whose scale marks are noted, for GET /ui fader_boxes
    /// explicit: the private @State would make the memberwise init file-private, and E16.swift uses this fader too
    init(db: Binding<Float>, tint: Color, scale: FaderScale = .db, live: Live? = nil, noteAs: String? = nil) { _db = db; self.tint = tint; self.scale = scale; self.live = live; self.noteAs = noteAs }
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
                    // v47 (Marko, 15.12.2026: "while I'm dragging my faders ... any dB level I'm passing by light up when I'm on
                    // it"): the mark within about 3 pt of the cap lights in the strip's colour, bigger and glowing, and fades out
                    let on = dragging && abs(sc.pos(db) - sc.pos(m)) * h < 3.5
                    HStack(spacing: 2) {
                        Rectangle().fill(on ? tint : (strong ? K.accent : K.dim.opacity(0.7))).frame(width: on ? 10 : (strong ? 8 : 5), height: on ? 2 : 1)
                        if let t = sc.label?(m) {
                            Text(t).font(K.val(on ? 13 : (strong ? 11 : 10))).foregroundStyle(on ? Color.white : (strong ? K.accent : K.dim)).fixedSize()
                                .shadow(color: on ? tint.opacity(0.95) : .clear, radius: on ? 5 : 0)
                        }
                    }.background { if let n = noteAs { Color.clear.noted(n, "mark.\(Int(m))") } }
                    .offset(x: 35, y: 17 + h * (1 - sc.pos(m)) - (on ? 6 : 5))
                    .animation(.easeOut(duration: on ? 0.05 : 0.35), value: on)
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
                    if !dragging { dragging = true }
                    let p = max(0, min(1, 1 - (e.location.y - 17) / h))
                    db = max(sc.lo, min(sc.hi, sc.val(p)))
                }
                .onEnded { e in                                   // a double click puts the fader back home (0 dB)
                    dragging = false
                    guard abs(e.translation.height) < 3, abs(e.translation.width) < 3, let home = sc.home else { return }
                    if Date().timeIntervalSince(lastTap) < 0.4 { db = home; lastTap = .distantPast } else { lastTap = Date() }
                })
        }
    }
}

/// v33: the text on a fader's tick, and the dB readout of every channel and MASTER ("-3.5 dB", never a percent)
func dbMark(_ v: Float) -> String { v <= -59.5 ? "-inf" : (v > 0 ? "+\(Int(v))" : "\(Int(v))") }
func dbText(_ v: Float) -> String { v <= -59.5 ? "-inf dB" : String(format: "%+.1f dB", v) }

/// the cap of a fader: ONE line, in the middle, in the strip's colour (Marko, 14.12.2026: "two colors in one knob ... This color
/// should be in the middle only"); the shared kit's SkinFaderCap
struct FaderCapShape: View {
    let tint: Color
    var body: some View { SkinFaderCap(tint: tint) }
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
    var width: CGFloat = 112                    // v46: the strips share the window's width
    @ObservedObject var m = Mixer.shared
    @State private var picking = false
    var body: some View {
        let tint = m.tint(s.id)
        let tile = m.rgb7(s.id)
        VStack(spacing: 6) {
            Group { if let i = s.icon { Image(nsImage: i).resizable() } else { Image(systemName: "waveform").resizable().scaledToFit().padding(6) } }
                .frame(width: 30, height: 30).opacity(s.sounding ? 1 : 0.4)
            LiveText(live: s.live) { dbText($0) }.font(K.val(15)).foregroundStyle(s.clip ? Color.white : K.accent)
                .frame(width: 70, height: 20).background(s.clip ? K.clipRed.opacity(0.85) : K.well, in: RoundedRectangle(cornerRadius: 3))
                .help(s.clip ? "CLIP: this channel is above full scale; the limiter holds it" : "")
            StripOutMenu(s: s)
            StripRateMenu(s: s)                 // v51: "96 kHz → 48 kHz"
            RackView(s: s, tint: tint)
            HStack(spacing: 5) {
                MeterPair(lv: s.levels).noted(s.id, "meter").padding(.vertical, 17)
                Fader(db: Binding(get: { s.db }, set: { m.stopGlide(s); m.set(s, db: $0) }), tint: tint, live: s.live, noteAs: s.id).frame(width: 66).noted(s.id, "fader").mappable(s.id)
            }.frame(maxHeight: .infinity)
            VStack(spacing: 1) {
                Text(m.ducked(s) ? "DUCKED" : " ").font(K.cond(11)).tracking(0.5).foregroundStyle(K.accent)
                RecordButton(s: s).noted(s.id, "record")            // v110
            }
            // v10 (Marko, 12.12.2026): the name tile is the channel's on/off button, as the track button in Ableton Live:
            // a click greys it out and the channel is silent; a click again brings it back.
            // v21: a right click on the name tile chooses the channel's colour (the E16's colours), kept for this app
            Button { m.set(s, mute: !s.mute) } label: {
                Text(s.name.uppercased()).font(K.cond(14)).tracking(0.5).lineLimit(2).multilineTextAlignment(.center)
                    .frame(width: 74, height: 34)
                    .background(s.mute ? Color(white: 0.20) : tint.opacity(0.90), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(s.mute ? Color(white: 0.45) : E16Palette.ink(tile))
            }.buttonStyle(.plain).pressHover()
                .background(Mark(part: .name, id: s.id, colour: { picking = true }))
                .popover(isPresented: $picking, arrowEdge: .bottom) { ColourPicker(id: s.id, name: s.name) }
                .help(s.problem.isEmpty ? (s.mute ? "\(s.name): off. Click to switch the channel on. Right-click: its menu." : "\(s.name): click to switch the channel off. Right-click: its menu.") : s.problem)
                .mappable(s.id + MidiMap.mute)          // v96
        }
        .padding(.vertical, 10).noted(s.id, "strip").coordinateSpace(name: "strip").frame(width: width).background(K.stripFill, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).fill(K.glow).allowsHitTesting(false)).overlay(RoundedRectangle(cornerRadius: 10).stroke(K.line, lineWidth: 1))
        .overlay(alignment: .top) { if !s.problem.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(K.hot).padding(2).help(s.problem) } }
        .selectable(s.id, tint: tint)                 // v47: click = selected, arrows and wheel move it
        .opacity(m.hidden.contains(s.id) ? 0.35 : 1)  // v64: a hidden strip, shown for the moment
        .background(Mark(part: .strip, id: s.id, name: s.name, hidden: m.hidden.contains(s.id)))
    }
}

/// The one mixer view: the mixer, and beside it the plugin side when it is open.
struct Root: View {
    @ObservedObject var skins = SkinStore.shared
    @ObservedObject var m = Mixer.shared
    @ObservedObject var split = SplitStore.shared
    @ObservedObject var midi = MidiMap.shared              // v98: in map mode the list stands left of the strips
    var body: some View {
        GeometryReader { g in
            let open = m.drawerOpen
            let mix = open ? max(Split.mixer(wish: split.wish, window: g.size.width), midi.mode ? Split.minMixer + MidiList.width : 0) : g.size.width
            HStack(spacing: 0) {
                main.frame(width: mix)
                if open {
                    SplitHandle(mixer: mix, window: g.size.width).frame(width: Split.handle)
                    Drawer().frame(width: max(0, g.size.width - mix - Split.handle))
                }
            }.frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        }.id(skins.id).background(SkinBackdrop()).foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark)
        .onChange(of: m.drawerOpen) { _ in DispatchQueue.main.async { m.makeRoom() } }
        .onChange(of: midi.mode) { on in DispatchQueue.main.async { midi.room(on) } }
    }
    // the header in four groups (v18), each laid out at its full width
    var title: some View {
        HStack(spacing: 12) {
            AAMBadge()                                  // v43: the E16 badge, first in the row (kits/e16-badge)
            // v32: RESET, the first button at the upper left
            Button { m.resetAll() } label: {
                Text("RESET").font(K.cond(15)).tracking(0.5).foregroundStyle(K.accent)
                    .padding(.horizontal, 8).frame(height: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().pressHover().help("Reset: every app fader to 0 dB (no gain, no cut) and un-muted")
                .accessibilityLabel("Reset all faders").accessibilityIdentifier("reset")
            .mappable(MidiMap.reset)                     // v100
            // v17 (Marko, 12.12.2026: "you don't write the full name ... Just first letters, three letters"): AAM
            HStack(spacing: 6) {
                Text("---").font(K.cond(14)).foregroundStyle(K.accent.opacity(0.8)).tracking(0.5)
                Text(Shell.title).font(K.cond(26)).tracking(0.5)
                Text("---").font(K.cond(14)).foregroundStyle(K.accent.opacity(0.8)).tracking(0.5)
            }
            .padding(.horizontal, 4).padding(.vertical, 3)
            .overlay(DragOut(tip: "\(APP_NAME). Drag to move the window."))
            HStack(spacing: 4) { VersionButton(); LatencySwitch() }     // v71
            if m.duckDb < 0 { Text("DUCK \(Int(m.duckDb)) dB").font(K.val(15)).tracking(0.5).foregroundStyle(K.accent2) }
        }.fixedSize()
    }
    var levels: some View {
        HStack(spacing: 12) {
            HStack(spacing: 12) {
                KnobArc(frac: Double(m.duckDepth + 60) / 57)
                Text("DUCK DEPTH").font(K.cond(12)).tracking(0.5).foregroundStyle(K.dim).noted(MidiMap.duckDepth, "label")
                Stepper(value: Binding(get: { m.duckDepth }, set: { m.setDuckDepth($0) }), in: -60 ... -3, step: 3) {
                    Text("\(Int(m.duckDepth)) dB").font(K.val(15)).foregroundStyle(K.accent)
                        .accessibilityIdentifier("duck-depth").accessibilityValue("\(Int(m.duckDepth)) dB").noted(MidiMap.duckDepth, "value")
                }
            }.mappable(MidiMap.duckDepth)                 // v100
            .coordinateSpace(name: "strip")               // v107: label, value and MIDI number in one space, GET /ui duck_boxes
            DefaultInRateMenu()                // v73: the rate of the Mac's input, the mirror of the output's
            DefaultInMenu()
            DefaultOutMenu()
            DefaultRateMenu()                  // v51: the rate of the Mac's output
        }.fixedSize()
    }
    /// v61 (Marko, 25.12.2026: "I do not want to see that in my UI, front UI, only hidden in the settings"): under the gear
    @ViewBuilder var actions: some View {
        Button("Close other audio processing…") { ProcessingWindow.shared.show() }.controlSize(.small).help("Lists the other apps and helpers that process sound; tick the ones to close")
        Button(midi.mode ? "Test duck: map it" + (midi.map[MidiMap.duck].map { " (\($0.text))" } ?? "") : "Test duck") { if midi.mode { midi.select(MidiMap.duck) } else { m.testDuck() } }
            .controlSize(.small).tint(midi.mode && midi.selected == MidiMap.duck ? midiOn : nil).accessibilityIdentifier("test-duck")
    }
    var icons: some View {
        HStack(spacing: 8) {
            HeadIcon(symbol: "sidebar.right", tint: m.drawerOpen ? K.accent : .white,
                     help: "Plugin panel: Mantra PatchWork and the plugin you work on", id: "drawer") { m.drawerOpen.toggle() }
            MidiButton()                                // v95
            TopButton()
            SkinButton()
            GearButton { Button("Check for an update") { Updater.checkAtStart(delay: 0, manual: true) }; Divider(); actions; Divider(); RateHelper() }.pressHover()
            QuitX().pressHover()
        }.fixedSize()
    }
    var main: some View {
        VStack(spacing: 0) {
            // v18: the header never cuts a word. One row when the width allows, else two, else three (in the 640 pt panel of
            // the menu bar v17 showed "AA M", "Duc k dep th" and two buttons as "…").
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { title; Spacer(minLength: 8); levels; icons }
                VStack(spacing: 6) {
                    HStack(spacing: 12) { title; Spacer(minLength: 8); icons }
                    HStack(spacing: 12) { levels; Spacer(minLength: 0) }
                }
                VStack(alignment: .leading, spacing: 6) {             // v71: with Low / Mid / High the narrowest window needs a row for the icons
                    HStack(spacing: 12) { title; Spacer(minLength: 0) }
                    HStack(spacing: 12) { Spacer(minLength: 0); icons }
                    levels.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)      // wider than the window: it runs out on the right only
                }
            }.padding(.horizontal, 12).padding(.vertical, 7)
            if !m.rivalConflict.isEmpty { Text(m.rivalConflict).font(.system(size: 12)).foregroundStyle(K.hot).padding(8).frame(maxWidth: .infinity, alignment: .leading) }
            if !m.permission.isEmpty { Text(m.permission).font(.system(size: 12)).foregroundStyle(K.hot).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(K.well) }
            // v21: MASTER first on the left, then a wider gap and a hairline, then the apps (they scroll, MASTER stays)
            // v39: the header above stays pinned; only this area scrolls (down when the window is low, sideways for the apps)
            // v46 (Marko, 15.12.2026: "make all the faders resizable. If I'm resizing in any direction my UI, the faders should
            // fit the available space"): the strips take the window's height (faders grow and shrink with it, down to 260 pt, below
            // that the area scrolls) and share its width (each strip from 112 to 220 pt; narrower than that, the apps scroll sideways)
            HStack(spacing: 0) {
            if midi.mode { MidiList().frame(width: MidiList.width) }       // v98
            GeometryReader { g in
                let (w, over) = Split.strips(m.front.count, mixer: g.size.width)
                let high = Split.high(view: g.size.height, rows: m.rackRows, over: over)
                ScrollView(.vertical) {
                    HStack(spacing: 0) {
                        // v50: when the strips run over, the thick scroller has a lane of its own under them, and MASTER ends on their line
                        MasterStrip().padding(.leading, 10).padding(.top, 10).padding(.bottom, 10 + (over ? Split.bar + 4 : 0))
                        Rectangle().fill(K.line).frame(width: 1).padding(.vertical, 18).padding(.horizontal, 9)
                        if m.front.isEmpty {
                            Text(m.strips.isEmpty ? "No app is making sound. A strip appears when one does." : "Every strip is hidden. Right-click: Show hidden strips.").font(.system(size: 13)).foregroundStyle(K.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            MixScroll(count: m.front.count, each: w, over: over, height: high - (over ? 4 : 0))
                                .frame(width: max(0, g.size.width - Split.masterZone), height: high - (over ? 4 : 0)).frame(height: high, alignment: .top)
                        }
                    }.frame(height: high)
                    .background(Color.black.opacity(0.001).onTapGesture { Selection.shared.clear() })   // v47: a click on empty space clears
                }
            }.frame(maxHeight: .infinity)
            }
            if midi.mode { MidiLine() }
        }
        .foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark).frame(minWidth: 520, minHeight: 300, alignment: .top)
        .background(Mark(part: .mixer))                       // v64: right-click anywhere here = the menu (Hide.swift)
    }
}

/// v57 (Marko, 24.12.2026: "Put the version number at the top and when I click it, I go to update ... No, no question asked."): the
/// version is a button that looks for a newer one now; the updater's short line stands beside it. The updater also looks by itself
/// and installs, but waits until nothing has sounded for ten seconds, because the swap cuts the sound for a moment.
final class UpdateLine: ObservableObject {
    static let shared = UpdateLine()
    @Published var text = ""
    func start() {
        Updater.onStatus = { [weak self] t in self?.text = t }
        Updater.mayRestart = { Mixer.shared.silent }
    }
}
struct VersionButton: View {
    @ObservedObject var u = UpdateLine.shared
    var body: some View {
        Button { Updater.checkAtStart(delay: 0, manual: true) } label: {
            Text(u.text.isEmpty ? "v\(VERSION)" : "v\(VERSION)  \(u.text)").font(K.cond(13)).foregroundStyle(u.text.isEmpty ? K.dim : K.accent)
                .padding(.horizontal, 6).frame(height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).focusEffectDisabled().pressHover().help("Version \(VERSION). Click to look for a newer one; it installs itself.")
            .accessibilityLabel("Version \(VERSION), look for an update").accessibilityIdentifier("version")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ n: Notification) {
        if Bench.on { Bench.launch(); return }
        Selection.shared.install(); StripMenu.install()   // v47: arrows and wheel move the selected fader; v64: the right-click menu
        // v36: MASTER's colour was a salmon [127, 70, 70] from an earlier pick; it goes back to the role model's deliberate off-white, once
        if !UserDefaults.standard.bool(forKey: "v36.masterColour") {
            if (UserDefaults.standard.array(forKey: "colour.master") as? [Int]) == [127, 70, 70] { UserDefaults.standard.removeObject(forKey: "colour.master") }
            UserDefaults.standard.set(true, forKey: "v36.masterColour")
        }
        E16Theme.accent = { K.accent }; E16Theme.dim = { K.dim }; E16Theme.hot = { K.hot }; E16Theme.meter = { K.meterBar }
        E16Theme.panelBG = { AnyShapeStyle(K.bg) }; E16Theme.ink = { K.ink }
        E16Link.migrate(); E16Hub.shared.start(app: APP_NAME); Master.shared.start(); Mixer.shared.start(); Api.shared.start(); UpdateLine.shared.start(); Updater.checkAtStart(); MidiMap.shared.start(); E16Link.shared.start()
        // the mixer in the menu bar (Marko, 12.12.2026: "the icon for the menu bar ... very similar as SoundSource"), and since
        // v17 detachable into its own window (Detach.swift)
        Shell.shared.start()
    }
    /// a click on the Dock icon shows the mixer's window, as the window of v16 did
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Shell.shared.showWindow() }
        return true
    }
    func applicationWillTerminate(_ n: Notification) { Recorder.shared.stopAll(); if Bench.on { Mixer.shared.flushSaves(); Mixer.shared.saveAllRacks(); return }; Shell.shared.willQuit(); Mixer.shared.flushSaves(); E16Link.shared.disconnect(); E16Hub.shared.releaseAtQuit(); Mixer.shared.saveAllRacks(); Mixer.shared.teardownAll() }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
}

@main struct AppAudioMixer: App {
    init() { Bench.ownPreferences() }       // v71: before the first preference is read
    @NSApplicationDelegateAdaptor(AppDelegate.self) var d
    // v17: no SwiftUI window; the one window is Shell's
    // v20: the Settings scene's own "Settings…" (⌘,) opened an empty window; it now opens the mixer's window, whose gear holds
    // the app's settings (Check for an update, Uninstall). No empty window anywhere.
    var body: some Scene {
        Settings { EmptyView() }
            .commands { CommandGroup(replacing: .appSettings) { Button("Settings…") { Shell.shared.showWindow() }.keyboardShortcut(",") } }
    }
}

/// v43 (14.12.2026): THE E16 BADGE of MANTRA_MANIFEST kits/e16-badge, upper left before RESET, the same in every app that
/// uses the E16 (Marko: "E16, this small badge will be everywhere, upper left corner ... in AAM before reset"). Left click =
/// the E16 works here (exclusive); right click = its lights and screen (the panel of v21-v27, now the kit's), with AAM's fader.
struct AAMBadge: View {
    @ObservedObject var e = E16Link.shared
    var body: some View {
        E16Badge(connected: e.connected, fader: { b in
            AnyView(Fader(db: Binding(get: { Float(b.wrappedValue) }, set: { b.wrappedValue = Double($0) }), tint: K.accent,
                          scale: .linear(Float(E16Light.minBrightness), 1, home: 1)))
        })
    }
}

/// v21 MASTER: the Mac's own volume (Master.swift), the first strip, in the same look as the app strips. Nothing is captured.
struct MasterStrip: View {
    @ObservedObject var ms = Master.shared
    @ObservedObject var rack = MasterBus.shared.rack          // v52: MASTER's rack, the same Strip-based rack as every app's
    @ObservedObject var m = Mixer.shared
    @State private var picking = false
    var body: some View {
        let tint = m.tint(Master.id)
        let tile = m.rgb7(Master.id)
        VStack(spacing: 6) {
            Image(systemName: ms.mute ? "speaker.slash.fill" : "speaker.wave.3.fill").font(.system(size: 18)).frame(width: 30, height: 30)
                .foregroundStyle(ms.mute ? K.dim : tint)
            LiveText(live: ms.live) { [mute = ms.mute, settable = ms.settable] v in settable ? (mute ? "muted" : dbText(v)) : "fixed" }.font(K.val(15)).foregroundStyle(m.strips.contains { $0.clip } ? Color.white : K.accent)
                .frame(width: 70, height: 20).background(m.strips.contains { $0.clip } ? K.clipRed.opacity(0.85) : K.well, in: RoundedRectangle(cornerRadius: 3))
            Text(ms.device.isEmpty ? "no output" : ms.device).font(.system(size: 9, weight: .medium)).lineLimit(1).foregroundStyle(K.dim)
                .frame(width: 74, height: 14).help("The Mac's default output: MASTER is its volume")
            Text("SYSTEM").font(K.cond(11)).tracking(0.5).foregroundStyle(K.dim).frame(width: 70, height: 16)
                .background(K.well.opacity(0.5), in: RoundedRectangle(cornerRadius: 3))
            RackView(s: rack, tint: tint)                            // v52: the same plugin slots as a channel
            HStack(spacing: 5) {
                MeterPair(lv: ms.levels).noted(Master.id, "meter").padding(.vertical, 17)
                    .help("The loudest app after its fader: what this mixer hands the output, before the system volume")
                Fader(db: Binding(get: { ms.live.v }, set: { ms.set(db: $0) }), tint: tint, live: ms.live, noteAs: Master.id).frame(width: 66)
                    .allowsHitTesting(ms.settable).opacity(ms.settable ? 1 : 0.35).noted(Master.id, "fader").mappable(Master.id)
            }.frame(maxHeight: .infinity)
            // v26: the same fixed place also says when another app changes the volume while MASTER moves (no layout shift)
            Text(!ms.settable ? "No volume on this device" : (ms.warning.isEmpty ? " " : ms.warning)).font(.system(size: 9, weight: .medium)).foregroundStyle(K.hot)
                .lineLimit(2).multilineTextAlignment(.center).frame(width: 78, height: 24).minimumScaleFactor(0.7)
                .help(ms.warning.isEmpty ? "" : "Another app moved the Mac's volume while MASTER was moving; MASTER kept its own value. The volume keys, Control Centre, or MIDI to Key Stroke listening to the E16's knob 1.")
            Button { ms.set(mute: !ms.mute) } label: {
                Text("MASTER").font(K.cond(14)).tracking(0.5)
                    .frame(width: 74, height: 34)
                    .background(ms.mute ? Color(white: 0.20) : tint.opacity(0.90), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(ms.mute ? Color(white: 0.45) : E16Palette.ink(tile))
            }.buttonStyle(.plain).pressHover().disabled(!ms.canMute)
                .background(Mark(part: .name, id: Master.id, colour: { picking = true }))
                .popover(isPresented: $picking, arrowEdge: .bottom) { ColourPicker(id: Master.id, name: "MASTER") }
                .help(ms.mute ? "MASTER: the Mac is muted. Click to un-mute. Right-click: its menu." : "MASTER: the Mac's volume (the same as the volume keys). Click to mute the Mac. Right-click: its menu.")
                .mappable(Master.id + MidiMap.mute)     // v96
        }
        .padding(.vertical, 10).noted(Master.id, "strip").coordinateSpace(name: "strip").frame(width: 112)
        .background(K.stripFill, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).fill(K.glow).allowsHitTesting(false)).overlay(RoundedRectangle(cornerRadius: 10).stroke(K.line, lineWidth: 1))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(tint.opacity(0.35), lineWidth: 1))
        .overlay(alignment: .top) { if !rack.problem.isEmpty { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(K.hot).padding(2).help(rack.problem) } }
        .selectable(Master.id, tint: tint)            // v47
        .background(Mark(part: .strip, id: Master.id, name: "MASTER"))
    }
}

/// the duck-depth knob: the skin's knob (kit)
struct KnobArc: View {
    let frac: Double
    var body: some View { SkinKnob(frac: frac, size: 30) }
}
