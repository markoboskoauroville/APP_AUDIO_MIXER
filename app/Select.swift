// Select.swift (v47): a fader can be selected and moved with the keys or the mouse wheel.
// Marko, 15.12.2026: "make in AAM a fader selectable. So if I click on any of the faders, they show outline, they are
// selected. And then I can use my up and down arrow or scroll on the mouse to change volume."
// A click on a strip (or its fader) selects it: an outline in its own colour. Up / Down = 0.5 dB a step, Shift jumps to the next dB mark (v48);
// the mouse wheel moves it the same way (0.5 dB a notch, a trackpad in smaller steps). Escape or a click on an empty part of
// the window clears the selection. While a fader is selected the wheel belongs to it, not to the scrolling of the strips.
import SwiftUI
import AppKit

final class Selection: ObservableObject {
    static let shared = Selection()
    @Published var id: String? = nil              // a strip's id, or Master.id
    private var monitor: Any?
    private var wheelRest: CGFloat = 0

    func toggle(_ x: String) { if !MidiMap.shared.mode { id = x } }      // v95: in map mode a click chooses what is mapped
    func clear() { id = nil }

    func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] e in
            guard let self, let sel = self.id else { return e }
            // only in this app's own mixer window or panel, never while typing in a text field
            if let r = e.window?.firstResponder, r is NSTextView { return e }
            if let i = e.window?.identifier?.rawValue, i == "aam.processing" || i == PluginWindows.identifier { return e }
            // v50: keys and wheel over the plugin side belong to the plugins, the thick scroller and a sideways swipe to the mixer
            if e.type == .keyDown, RackHost.shared.owns(e.window?.firstResponder as? NSView) { return e }
            if e.type == .scrollWheel, !self.faderTakes(e) { return e }
            switch e.type {
            case .keyDown:
                switch e.keyCode {
                case 126: if e.modifierFlags.contains(.shift) { self.jump(sel, up: true) } else { self.nudge(sel, 0.5) }; return nil     // up
                case 125: if e.modifierFlags.contains(.shift) { self.jump(sel, up: false) } else { self.nudge(sel, -0.5) }; return nil   // down
                case 53: self.clear(); return nil                                                    // escape
                default: return e
                }
            case .scrollWheel:
                let dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 10 : e.scrollingDeltaY
                let v = (e.isDirectionInvertedFromDevice ? -dy : dy)
                self.wheelRest += v
                let steps = (self.wheelRest).rounded(.towardZero)
                if steps != 0 { self.wheelRest -= steps; self.nudge(sel, Float(steps) * 0.5) }
                return nil
            default: return e
            }
        }
    }

    /// does the wheel move the selected fader here? Not in a list of its own (snapshots, colours), not over the plugins, not over a bar
    func faderTakes(_ e: NSEvent) -> Bool {
        guard let w = e.window, w === Shell.shared.window else { return false }
        return Selection.faderTakes(at: e.locationInWindow, in: w, dx: e.scrollingDeltaX, dy: e.scrollingDeltaY)
    }
    static func faderTakes(at p: NSPoint, in w: NSWindow, dx: CGFloat, dy: CGFloat) -> Bool {
        if abs(dx) > abs(dy) { return false }
        let v = w.contentView?.hitTest(p)
        if v is ThickScroller || v is SplitHandleView { return false }
        if let r = RackHost.shared.superview, r.window === w, r.convert(p, from: nil).x >= 0 { return false }
        return true
    }

    /// v48 (Marko, 15.12.2026: "when I do shift up and down arrows it jumps exactly to these dB markings"): Shift + Up / Down
    /// lands exactly on the next printed mark of the scale (+12, +6, 0, -6, -12, -24, -40, -inf)
    private func jump(_ sel: String, up: Bool) {
        let marks = FaderScale.db.marks.sorted()
        let cur: Float
        if sel == Master.id { cur = Master.shared.live.v }
        else if let s = Mixer.shared.strips.first(where: { $0.id == sel }) { cur = s.db } else { id = nil; return }
        let target = up ? (marks.first { $0 > cur + 0.05 } ?? marks.last!) : (marks.last { $0 < cur - 0.05 } ?? marks.first!)
        set(sel, target)
    }
    private func set(_ sel: String, _ v: Float) {
        if sel == Master.id { Master.shared.set(db: v) }
        else if let s = Mixer.shared.strips.first(where: { $0.id == sel }) { let m = Mixer.shared; m.stopGlide(s); m.set(s, db: v) }
    }
    private func nudge(_ sel: String, _ d: Float) {
        if sel == Master.id {
            let ms = Master.shared; ms.set(db: max(-60, min(12, ms.live.v + d)))
        } else if let s = Mixer.shared.strips.first(where: { $0.id == sel }) {
            let m = Mixer.shared; m.stopGlide(s); m.set(s, db: max(-60, min(12, (s.db <= -59.9 && d > 0 ? -60 : s.db) + d)))
        } else { id = nil }       // that app has gone
    }
}

/// the outline of the selected strip, and the click that selects
struct Selectable: ViewModifier {
    let id: String
    let tint: Color
    @ObservedObject var sel = Selection.shared
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(sel.id == id ? tint : .clear, lineWidth: 2).shadow(color: sel.id == id ? tint.opacity(0.6) : .clear, radius: 4).allowsHitTesting(false))
            .simultaneousGesture(TapGesture().onEnded { sel.toggle(id) })
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in if sel.id != id { sel.toggle(id) } })
    }
}
extension View { func selectable(_ id: String, tint: Color) -> some View { modifier(Selectable(id: id, tint: tint)) } }
