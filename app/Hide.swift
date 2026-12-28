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
    enum Part { case mixer, strip, name, row }        // v99: a row of the MIDI list, with a menu of its own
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
        menu.autoenablesItems = false
        if let id = marks.first(where: { $0.part == .row })?.id {          // v99: on a chosen row the entries take all chosen ones
            let mm = MidiMap.shared, ids = mm.rows.contains(id) ? mm.rows : [id], faders = ids.filter { mm.scale($0) != nil }
            if !faders.isEmpty { menu.addItem(KeyMenuItem("Invert Range", on: false) { mm.endTyping(); faders.forEach(mm.invert) }) }
            menu.addItem(KeyMenuItem("Delete Mapping", on: false) { mm.endTyping(); mm.unmap(ids) })
            return menu
        }
        if let k = marks.first(where: { $0.part == .strip }) {
            let own = k.id == Master.id ? master() : m.strips.first { $0.id == k.id }.map(strip) ?? []
            // the picker belongs to the name; it opens from anywhere on the strip
            let colour = views(MarkView.self, in: w).compactMap(\.mark).first { $0.part == .name && $0.id == k.id }?.colour
            for i in own {
                if i.title == output, let colour { menu.addItem(KeyMenuItem("Colour…", on: false, colour)) }
                menu.addItem(i)
            }
            menu.addItem(.separator())
        }
        // what a right click did here before v64: a plug-in's own entries
        var own: [NSMenuItem] = []
        if let chip = views(ChipMouseView.self, in: w).first(where: { has($0, p) }), let k = chip.makeMenu() {
            let items = k.items; k.removeAllItems(); own += items
        }
        if !own.isEmpty { own.forEach(menu.addItem); menu.addItem(.separator()) }
        menu.addItem(KeyMenuItem(m.showHidden ? "Hide hidden strips" : "Show hidden strips", on: false) { m.setShowHidden(!m.showHidden) })
        menu.addItem(KeyMenuItem("Settings…", on: false) { NotificationCenter.default.post(name: .openGear, object: nil) })
        return menu
    }

    // v65 (Marko, 25.12.2026: "I want everything you said"): each entry calls what the strip's own control or the API calls
    private static let output = "Output"
    private static func strip(_ s: Strip) -> [NSMenuItem] {
        let m = Mixer.shared, on = m.hidden.contains(s.id), def = "Default (\(m.outName(m.defaultOut)))"
        var outs: [NSMenuItem] = [KeyMenuItem(def, on: s.outUID.isEmpty) { m.setOut(s, uid: "") }, .separator()]
        outs += m.outs.map { d in KeyMenuItem(d.name, on: d.uid == s.outUID) { m.setOut(s, uid: d.uid) } }
        if !s.outUID.isEmpty, !m.outs.contains(where: { $0.uid == s.outUID }) {       // its own device is unplugged
            let gone = NSMenuItem(title: "not connected", action: nil, keyEquivalent: ""); gone.state = .on; gone.isEnabled = false; outs.append(gone)
        }
        return [KeyMenuItem("\(on ? "Unhide" : "Hide") \"\(s.name)\"", on: false) { m.setHidden(s.id, !on) },
                KeyMenuItem(s.mute ? "Unmute" : "Mute", on: false) { m.set(s, mute: !s.mute) },
                KeyMenuItem("Reset fader to 0 dB", on: false) { m.stopGlide(s); m.set(s, db: 0) },
                rack(s), place(s), sub(outs)]
    }
    /// MASTER cannot be hidden; mute and level only when the Mac's output has them; its output is the Mac's
    private static func master() -> [NSMenuItem] {
        let m = Mixer.shared, ms = Master.shared
        var l: [NSMenuItem] = []
        if ms.canMute { l.append(KeyMenuItem(ms.mute ? "Unmute" : "Mute", on: false) { ms.set(mute: !ms.mute) }) }
        if ms.settable { l.append(KeyMenuItem("Reset fader to 0 dB", on: false) { ms.set(db: 0) }) }
        return l + [rack(m.masterRack), place(m.masterRack), sub(m.outs.map { d in KeyMenuItem(d.name, on: d.uid == m.defaultOut) { m.setDefaultOut(d) } })]
    }
    private static func rack(_ s: Strip) -> NSMenuItem {
        let i = KeyMenuItem(s.rackOff ? "Enable rack" : "Bypass rack", on: false) { Mixer.shared.setRackOff(s, !s.rackOff) }
        i.isEnabled = !s.fx.isEmpty
        return i
    }
    /// v68: the button PRE/POST; the entry names what it does
    private static func place(_ s: Strip) -> NSMenuItem {
        let i = KeyMenuItem(s.rackPost ? "Rack before the fader (PRE)" : "Rack after the fader (POST)", on: false) { Mixer.shared.setRackPost(s, !s.rackPost) }
        return i
    }
    private static func sub(_ l: [NSMenuItem]) -> NSMenuItem {
        let i = NSMenuItem(title: output, action: nil, keyEquivalent: ""), n = NSMenu()
        n.autoenablesItems = false; l.forEach(n.addItem); i.submenu = n
        return i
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
