// Colours.swift (v21): every channel's colour, chosen by right-clicking its label, remembered per app.
// Marko, 13.12.2026: "with the right mouse button. On the labels of each channel, I can change the color. It's a color picker
// from all colors which e16 supports. I can choose my colors, and then between sessions, you are remembering these colors for
// this application."
// In Remote Mode the E16 takes any colour as R, G, B of 0-127 each (OXI's sheet, LED RING 06 04; RESEARCH.md §5 of
// OXI_CONTROLLER). The OXI App's 100-entry palette is for scenes only and does not apply here. So the picker offers a grid
// laid out in the E16's own numbers (7 bits a channel): the strip in the app shows exactly the colour the ring gets.
// Kept as UserDefaults colour.<bundle id> = [r, g, b] (0-127); colour.master for MASTER. "Default" takes it away.
import SwiftUI
import AppKit

enum E16Palette {
    /// 7-bit colour from hue / saturation / brightness
    static func hsb(_ h: Double, _ s: Double, _ b: Double) -> [Int] {
        let c = NSColor(hue: h, saturation: s, brightness: b, alpha: 1).usingColorSpace(.sRGB) ?? .white
        return [Int((c.redComponent * 127).rounded()), Int((c.greenComponent * 127).rounded()), Int((c.blueComponent * 127).rounded())]
    }
    static let hues: [Double] = (0..<12).map { Double($0) / 12 }
    /// four rows of twelve: full colours, light, deep, and the whites with the app's own six
    static let rows: [[[Int]]] = [
        hues.map { hsb($0, 1, 1) },
        hues.map { hsb($0, 0.45, 1) },
        hues.map { hsb($0, 1, 0.55) },
        [[127, 127, 127], [127, 112, 84], [96, 112, 127], [80, 80, 84], [44, 44, 48], [127, 84, 20]]
            + K.rgb.map { [Int(($0.0 * 127).rounded()), Int(($0.1 * 127).rounded()), Int(($0.2 * 127).rounded())] }
    ]
    static func color(_ c: [Int]) -> Color { Color(red: Double(c[0]) / 127, green: Double(c[1]) / 127, blue: Double(c[2]) / 127) }
    /// black writing on a light colour, white on a dark one. v22: 0.72, so the app's own six (green, orange ...) keep their
    /// white writing as until v20; v21's 0.62 turned the default green and orange black.
    static func ink(_ c: [Int]) -> Color {
        let l = (0.2126 * Double(c[0]) + 0.7152 * Double(c[1]) + 0.0722 * Double(c[2])) / 127
        return l > 0.72 ? .black : .white
    }
}

extension Mixer {
    static var masterDefault: [Int] { let c = K.sk.masterRGB; return [Int((c.0 * 127).rounded()), Int((c.1 * 127).rounded()), Int((c.2 * 127).rounded())] }   // v36: a deliberate colour per skin (PLATES: off-white)
    /// the app's own colour when nobody chose one: by its place, as until v20
    func defaultRGB7(_ id: String) -> [Int] {
        if id == Master.id { return Mixer.masterDefault }
        let i = strips.firstIndex { $0.id == id } ?? 0
        let c = K.rgb[i % K.rgb.count]
        return [Int((c.0 * 127).rounded()), Int((c.1 * 127).rounded()), Int((c.2 * 127).rounded())]
    }
    /// the colour in the E16's numbers (0-127 each): the one chosen, else the default
    func rgb7(_ id: String) -> [Int] {
        let chosen: [Int]? = id == Master.id ? Master.shared.colour : strips.first(where: { $0.id == id })?.colour
        if let c = chosen, c.count == 3 { return c }
        return defaultRGB7(id)
    }
    func tint(_ id: String) -> Color { E16Palette.color(rgb7(id)) }
    func custom(_ id: String) -> Bool {
        let chosen: [Int]? = id == Master.id ? Master.shared.colour : strips.first(where: { $0.id == id })?.colour
        return chosen != nil
    }
    /// nil = back to the default. Remembered for good, by bundle id.
    func setColour(_ id: String, _ c: [Int]?) {
        let v = c.map { $0.prefix(3).map { max(0, min(127, $0)) } }
        if let v { UserDefaults.standard.set(v, forKey: "colour." + id) } else { UserDefaults.standard.removeObject(forKey: "colour." + id) }
        if id == Master.id { Master.shared.colour = v } else if let s = strips.first(where: { $0.id == id }) { s.colour = v }
        objectWillChange.send()
    }
}

/// Right-click (or Control-click) on the view it lies over; a plain click goes through to the control under it.
/// Two ways in (v22): an event monitor, and AppKit's own hit test, which answers "here" only for a right click. In v21 the
/// monitor alone opened the E16 popup but not the colour picker of a strip inside the strips' ScrollView (13.12.2026).
struct RightClick: NSViewRepresentable {
    let action: () -> Void
    func makeNSView(context: Context) -> RightClickView { let v = RightClickView(); v.action = action; return v }
    func updateNSView(_ v: RightClickView, context: Context) { v.action = action }
}
final class RightClickView: NSView {
    var action: (() -> Void)?
    private var monitor: Any?
    /// for GET /status: right clicks the monitors saw in their window, and how many opened something (by which way)
    static var seen = 0, byMonitor = 0, byHit = 0
    private static func isRight(_ e: NSEvent) -> Bool {
        e.type == .rightMouseDown || e.type == .rightMouseUp || ((e.type == .leftMouseDown || e.type == .leftMouseUp) && e.modifierFlags.contains(.control))
    }
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let e = NSApp.currentEvent, RightClickView.isRight(e), !isHiddenOrHasHiddenAncestor else { return nil }
        return frame.contains(p) ? self : nil
    }
    override func rightMouseDown(with e: NSEvent) { RightClickView.byHit += 1; action?() }
    override func mouseDown(with e: NSEvent) {
        if e.modifierFlags.contains(.control) { RightClickView.byHit += 1; action?() } else { super.mouseDown(with: e) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] e in
            guard let self, let w = self.window, e.window === w, !self.isHiddenOrHasHiddenAncestor else { return e }
            if e.type == .leftMouseDown && !e.modifierFlags.contains(.control) { return e }
            RightClickView.seen += 1
            let p = self.convert(e.locationInWindow, from: nil)
            guard self.bounds.contains(p) else { return e }
            RightClickView.byMonitor += 1
            let a = self.action
            DispatchQueue.main.async { a?() }
            return nil
        }
    }
    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}

/// The colour picker of one channel: the E16's colours in a grid, the one in use ringed, Default to go back.
struct ColourPicker: View {
    let id: String
    let name: String
    @ObservedObject var m = Mixer.shared
    @ObservedObject var master = Master.shared
    var body: some View {
        let now = m.rgb7(id), custom = m.custom(id), def = m.defaultRGB7(id)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(E16Palette.color(now)).frame(width: 14, height: 14)
                Text(name.uppercased()).font(K.cond(15)).tracking(0.5).lineLimit(1)
                Spacer(minLength: 8)
                Text("E16 colours").font(.system(size: 10)).foregroundStyle(K.dim)
            }
            VStack(spacing: 5) {
                ForEach(0..<E16Palette.rows.count, id: \.self) { r in
                    HStack(spacing: 5) {
                        ForEach(0..<E16Palette.rows[r].count, id: \.self) { k in
                            Swatch(c: E16Palette.rows[r][k], on: E16Palette.rows[r][k] == now) { m.setColour(id, E16Palette.rows[r][k]) }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button { m.setColour(id, nil) } label: {
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(E16Palette.color(def)).frame(width: 12, height: 12)
                        Text("Default").font(.system(size: 11, weight: .medium))
                    }.padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().disabled(!custom).opacity(custom ? 1 : 0.45)
                .help("Back to the app's own colour")
                Spacer(minLength: 8)
                Text(custom ? "Kept for this app" : "The app's own colour").font(.system(size: 10)).foregroundStyle(K.dim)
            }
        }
        .padding(14).frame(width: 12 * 22 + 11 * 5 + 28).background(K.bg).foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark)
    }
}

struct Swatch: View {
    let c: [Int]
    let on: Bool
    let action: () -> Void
    @State private var hot = false
    var body: some View {
        RoundedRectangle(cornerRadius: 4).fill(E16Palette.color(c))
            .frame(width: 22, height: 22)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(on ? 1 : (hot ? 0.7 : 0.08)), lineWidth: on ? 2 : 1))
            .overlay(Circle().fill(E16Palette.ink(c)).frame(width: 5, height: 5).opacity(on ? 1 : 0))
            .scaleEffect(hot ? 1.12 : 1).animation(.easeOut(duration: 0.1), value: hot)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { inside in hot = inside; if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            .help("R \(c[0])  G \(c[1])  B \(c[2])")
    }
}
