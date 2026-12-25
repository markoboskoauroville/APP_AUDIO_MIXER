// Hide.swift (v64): hide a strip with the right mouse button, as in OBS.
// Marko, 25.12.2026: "right mouse button on the strip. I can hide it or not hide it", "the same menu shows the general hide and
// unhide. Anywhere I click ... that is below the line. Above the line is one option, hide, unhide the current under the cursor",
// "anywhere I right-click, I can open the settings from there."
// Hidden is not muted: only the drawing leaves a hidden strip out (Mixer.front); its tap, level, meter and place stay.
// Kept in the settings file as "hidden" = [strip id]; whether hidden strips are shown is not kept (a start never shows them).
import SwiftUI
import AppKit

extension Mixer {
    /// the strips the window draws
    var front: [Strip] { showHidden ? strips : strips.filter { !hidden.contains($0.id) } }
    /// by id, so a program that is not running can be shown again too
    func setHidden(_ id: String, _ on: Bool) {
        if on { hidden.insert(id) } else { hidden.remove(id) }
        UserDefaults.standard.set(hidden.sorted(), forKey: "hidden")
        frontChanged()
    }
    func setShowHidden(_ on: Bool) { showHidden = on; frontChanged() }
    /// keys and wheel never move a fader nobody sees
    private func frontChanged() {
        countRows()
        if let id = Selection.shared.id, id != Master.id, !front.contains(where: { $0.id == id }) { Selection.shared.clear() }
    }
}

/// an invisible view under a part of the window: says what the pointer is on, and where it is drawn
struct Mark: NSViewRepresentable {
    enum Part { case mixer, strip, name }
    let part: Part
    var id = "", name = "", hidden = false
    var colour: (() -> Void)? = nil
    func makeNSView(context: Context) -> MarkView { MarkView() }
    func updateNSView(_ v: MarkView, context: Context) { v.mark = self }
}
final class MarkView: NSView {
    var mark: Mark?
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// the right-click menu of the mixer's side of the window
enum StripMenu {
    private static var monitor: Any?
    static var opened = 0

    static func views<T: NSView>(_ t: T.Type, in w: NSWindow) -> [T] {
        func walk(_ v: NSView) -> [T] { ((v as? T).map { [$0] } ?? []) + v.subviews.flatMap(walk) }
        return w.contentView.map(walk) ?? []
    }
    private static func has(_ v: NSView, _ p: NSPoint) -> Bool {
        let q = v.convert(p, from: nil)          // since macOS 14 visibleRect can be larger than the view: both are asked
        return !v.isHiddenOrHasHiddenAncestor && v.bounds.contains(q) && v.visibleRect.contains(q)
    }

    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { e in
            if e.type == .leftMouseDown && !e.modifierFlags.contains(.control) { return e }
            guard let w = e.window, w === Shell.shared.window, let menu = make(at: e.locationInWindow, in: w) else { return e }
            opened += 1
            if Bench.on, Bench.took(menu) { return nil }
            // a run-loop block, not the main queue: the main queue would stand still (and the API with it) while the menu is open
            let p = e.locationInWindow
            RunLoop.main.perform(inModes: [.common]) { [weak w] in menu.popUp(positioning: nil, at: w?.contentView?.convert(p, from: nil) ?? p, in: w?.contentView) }
            return nil
        }
    }

    /// nil: not the mixer's side (the plugins), or a control with a right click of its own (the E16 badge)
    static func make(at p: NSPoint, in w: NSWindow) -> NSMenu? {
        let marks = views(MarkView.self, in: w).filter { has($0, p) }.compactMap(\.mark)
        guard marks.contains(where: { $0.part == .mixer }), !views(RightClickView.self, in: w).contains(where: { has($0, p) }) else { return nil }
        let m = Mixer.shared, menu = NSMenu()
        if let s = marks.first(where: { $0.part == .strip && $0.id != Master.id }) {
            let on = m.hidden.contains(s.id)
            menu.addItem(KeyMenuItem("\(on ? "Unhide" : "Hide") \"\(s.name)\"", on: false) { m.setHidden(s.id, !on) })
            menu.addItem(.separator())
        }
        // what a right click did here before v64
        var own: [NSMenuItem] = []
        if let c = marks.first(where: { $0.part == .name })?.colour { own.append(KeyMenuItem("Colour…", on: false, c)) }
        if let chip = views(ChipMouseView.self, in: w).first(where: { has($0, p) }), let k = chip.makeMenu() {
            let items = k.items; k.removeAllItems(); own += items
        }
        if !own.isEmpty { own.forEach(menu.addItem); menu.addItem(.separator()) }
        menu.addItem(KeyMenuItem(m.showHidden ? "Hide hidden strips" : "Show hidden strips", on: false) { m.setShowHidden(!m.showHidden) })
        menu.addItem(KeyMenuItem("Settings…", on: false) { NotificationCenter.default.post(name: .openGear, object: nil) })
        return menu
    }

    /// the strips as they lie in the window, for GET /ui; x, y from the top left
    static func drawn() -> [[String: Any]] {
        guard let w = Shell.shared.window, let cv = w.contentView else { return [] }
        return views(MarkView.self, in: w).filter { !$0.isHiddenOrHasHiddenAncestor }.compactMap { v in
            guard let k = v.mark, k.part == .strip else { return nil }
            let r = cv.convert(v.convert(v.bounds, to: nil), from: nil)
            return ["id": k.id, "name": k.name, "hidden": k.hidden, "x": Double(r.minX), "y": Double(cv.isFlipped ? r.minY : cv.bounds.height - r.maxY), "w": Double(r.width), "h": Double(r.height)]
        }
    }
}
