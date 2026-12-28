// ApiWindow.swift (v75, AAM-A3): the routes for the windows, the selection, the scrollers, the rack that is shown and the E16's owner.
// Marko, 25.12.2026: the API drives every function, no mouse needed. Each goes through the control's own function; every value is
// looked at before anything is done, so a refused call changes nothing.
import AppKit

extension Api {
    typealias Answer = (Int, String, Data)
    /// a number (never true / false, never a text); nil = something else
    static func number(_ v: Any?) -> Double? {
        guard let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        return n.doubleValue
    }
    /// v77: given, and not a number inside the range
    static func outside(_ b: [String: Any], _ k: String, _ r: ClosedRange<Double>) -> Bool { b[k] != nil && number(b[k]).map(r.contains) != true }
    static func wrongBool(_ b: [String: Any], _ keys: String...) -> String? { keys.first { b[$0] != nil && !(b[$0] is Bool) } }
    /// two numbers that only go together: none, both, or wrong
    static func pair(_ b: [String: Any], _ p: String, _ q: String) -> (ok: Bool, at: (Double, Double)?) {
        if b[p] == nil && b[q] == nil { return (true, nil) }
        guard let x = number(b[p]), let y = number(b[q]) else { return (false, nil) }
        return (true, (x, y))
    }

    /// POST /window {shown, top, x, y, w, h, minimized, settings}
    func windowRoute(_ b: [String: Any]) -> Answer {
        let sh = Shell.shared
        if let k = Api.wrongBool(b, "shown", "top", "minimized", "settings") { return fail("\(k): true or false") }
        let place = Api.pair(b, "x", "y"), size = Api.pair(b, "w", "h")
        guard place.ok else { return fail("x, y: both, in points: the lower left corner, as frame in GET /status") }
        guard size.ok else { return fail("w, h: both, in points: the whole window, as frame in GET /status") }
        let shows = b["shown"] as? Bool ?? sh.shown
        if place.at != nil || size.at != nil || b["minimized"] != nil || b["settings"] != nil {
            guard shows else { return fail("the window is put away: {shown: true} first", 409) }
        }
        var want: NSRect?
        if place.at != nil || size.at != nil {
            guard let w = sh.window else { return fail("the window is put away: {shown: true} first", 409) }
            if w.styleMask.contains(.fullScreen) { return fail("the window is in full screen", 409) }
            var f = w.frame
            if let (cw, ch) = size.at {
                let least = w.frameRect(forContentRect: NSRect(origin: .zero, size: Shell.minContent)).size, most = Shell.largest
                guard cw >= least.width, ch >= least.height, cw <= most.width, ch <= most.height else { return fail("w, h: from \(Int(least.width)) x \(Int(least.height)) to \(Int(most.width)) x \(Int(most.height))") }
                f = NSRect(x: f.minX, y: f.maxY - ch, width: cw, height: ch)           // its upper left corner stays
            }
            if let (x, y) = place.at { f.origin = NSPoint(x: x, y: y) }
            guard Shell.reachable(f) else { return fail("no screen would show the window's title line there") }
            want = f
        }
        let mini = b["minimized"] as? Bool
        if b["settings"] as? Bool == true, mini ?? (sh.window?.isMiniaturized ?? false) { return fail("the window is minimized", 409) }
        if let d = b["shown"] as? Bool { if d { sh.showWindow() } else { sh.hide() } }
        if let t = b["top"] as? Bool { sh.setOnTop(t) }
        if let f = want, let w = sh.window { w.setFrame(f, display: true); Shell.keepFrame(w) }
        if let mini, let w = sh.window { Shell.minimize(w, mini) }
        if let s = b["settings"] as? Bool { NotificationCenter.default.post(name: .openGear, object: s) }
        return json(["ok": true, "shown": sh.shown, "top": sh.onTop, "frame": sh.window.map { NSStringFromRect($0.frame) } ?? ""])
    }

    /// POST /select {app: name, id, master, or none}: the strip that the arrows and the wheel move
    func selectRoute(_ b: [String: Any]) -> Answer {
        let sel = Selection.shared
        if b["app"] is NSNull || (b["app"] as? String)?.lowercased() == "none" { sel.clear(); return json(["ok": true, "selected": NSNull()]) }
        guard let q = b["app"] as? String, !q.isEmpty else { return fail("app: name, id, master, or none") }
        if q.lowercased() == Master.id { sel.toggle(Master.id) }
        else {
            guard let s = Mixer.shared.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            guard Mixer.shared.front.contains(where: { $0 === s }) else { return fail("\(s.name) is hidden", 409) }
            sel.toggle(s.id)
        }
        return json(["ok": true, "selected": sel.id ?? ""])
    }

    /// POST /chooser {app} | {typed, folder} | {shown: false}: the plug-in chooser of a strip's empty slot (v81)
    func chooserRoute(_ b: [String: Any]) -> Answer {
        if Api.wrongBool(b, "shown") != nil || b["shown"] as? Bool == true { return fail("shown: false closes it; app opens it") }
        if let a = b["app"] {
            guard b.count == 1 else { return fail("app: alone in its call; typed and folder go to the open chooser") }
            guard let q = a as? String, !q.isEmpty else { return fail("app: name, id or master") }
            let master = q.lowercased() == Master.id
            guard let s = master ? Mixer.shared.masterRack : Mixer.shared.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            guard master || Mixer.shared.front.contains(where: { $0 === s }) else { return fail("\(s.name) is hidden", 409) }
            guard let w = Shell.shared.window, w.isVisible, !w.isMiniaturized else { return fail("the window is not on the screen: POST /window first", 409) }
            if let l = ChooserModel.live { if l.strip === s { return json(["ok": true, "chooser": l.json]) }; l.close() }
            DispatchQueue.main.async { ChooserModel.asked.send(s) }
            return json(["ok": true, "app": s.name])
        }
        guard let l = ChooserModel.live else { return fail("no chooser is open: {app} first", 409) }
        if b["shown"] != nil { l.close(); return json(["ok": true]) }
        guard b["typed"] != nil || b["folder"] != nil else { return fail("app, typed, folder or shown") }
        if b["typed"] != nil, !(b["typed"] is String) { return fail("typed: a text") }
        let typed = b["typed"] as? String ?? l.typed
        if let f = b["folder"] {
            guard let mk = f as? String else { return fail("folder: a maker") }
            guard PluginSearch.words(typed).isEmpty else { return fail("folder: only while nothing is typed", 409) }
            guard mk.isEmpty || PluginFolders.makers(Mixer.fxItems).contains(mk) else { return fail("no such maker: \(mk)", 404) }
            if b["typed"] != nil { l.put(typed) }
            if mk.isEmpty { if let o = l.open { l.toggle(o) } } else if l.open != mk { l.toggle(mk) }
        } else { l.put(typed) }
        return json(["ok": true, "chooser": l.json])
    }

    /// the new parts of POST /ui: panel, strips_at, rack_at. nil = done, or none of them asked
    func uiMore(_ b: [String: Any]) -> Answer? {
        var show: Strip?, moves: [(ThickScroll, Double)] = []
        if let p = b["panel"] {
            guard let q = p as? String, !q.isEmpty else { return fail("panel: name, id or master") }
            guard let s = q.lowercased() == Master.id ? Mixer.shared.masterRack : Mixer.shared.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            show = s
        }
        for (key, pane) in [("strips_at", MixScroll.live), ("rack_at", Mixer.shared.drawerOpen ? RackHost.shared.scroll : nil)] where b[key] != nil {
            guard b["panel"] == nil, b["drawer"] == nil, b["mixer_width"] == nil, b["fit_strips"] == nil else { return fail("\(key): in a call of its own, after the layout has changed", 409) }
            guard let s = pane else { return fail("\(key): not in the window now", 409) }
            guard let v = Api.number(b[key]), v >= 0, v <= Double(s.furthest) + 0.5 else { return fail("\(key): points, 0 to \(Int(s.furthest))") }
            moves.append((s, v))
        }
        if let show { Mixer.shared.showRack(show); RackHost.shared.refresh() }
        for (s, v) in moves { s.go(to: CGFloat(v)) }
        return nil
    }

    /// POST /fx {app, index, do: place, x, y, minimized}: a plug-in's own window
    func placeRoute(_ u: FXUnit, _ b: [String: Any]) -> Answer? {
        guard let w = PluginWindows.shared.window(u) else { return fail("\(u.short) has no window open: do: window first", 409) }
        if Api.wrongBool(b, "minimized") != nil { return fail("minimized: true or false") }
        let place = Api.pair(b, "x", "y"), mini = b["minimized"] as? Bool
        guard place.ok, place.at != nil || mini != nil else { return fail("place: x and y (the lower left corner, as frame in GET /ui windows), minimized") }
        if let (x, y) = place.at {
            let f = NSRect(origin: NSPoint(x: x, y: y), size: w.frame.size)
            guard Shell.reachable(f) else { return fail("no screen would show the window's title line there") }
            w.setFrameOrigin(f.origin)
        }
        if let mini { Shell.minimize(w, mini) }
        return nil
    }

    /// POST /processing/window {shown, picked}: the list, and what is ticked in it
    func processingWindow(_ b: [String: Any]) -> Answer {
        if Api.wrongBool(b, "shown") != nil { return fail("shown: true or false") }
        let l = ProcessingList.shared
        var pick: Set<String>?
        if let p = b["picked"] {
            guard let ids = p as? [String] else { return fail("picked: [ids]; GET /processing lists them") }
            l.reload()
            if let odd = ids.first(where: { i in !l.list.contains { $0.id == i } }) { return fail("not in the list: \(odd)", 404) }
            pick = Set(ids)
        }
        // picked alone ticks in the open list and does not bring it to the front again
        if b["shown"] as? Bool == false { ProcessingWindow.shared.close() }
        else if b["shown"] != nil || pick == nil || !ProcessingWindow.shared.shown { ProcessingWindow.shared.show() }
        if let pick { l.picked = pick }
        return json(["ok": true, "window": ProcessingWindow.shared.shown])
    }
    /// POST /processing/close {ids}: only these; one that is not in the list and nothing is closed
    func processingClose(_ b: [String: Any]) -> Answer {
        guard let ids = b["ids"] as? [String], !ids.isEmpty else { return fail("ids: [ids]; GET /processing lists them") }
        let l = ProcessingList.shared; l.reload()
        if let odd = ids.first(where: { i in !l.list.contains { $0.id == i } }) { return fail("not in the list: \(odd)", 404) }
        return json(["ok": true, "did": l.close(Set(ids))])
    }
}

extension Shell {
    /// the title line must lie on a screen, or nobody could take the window back by hand
    static func reachable(_ f: NSRect) -> Bool {
        let t = NSRect(x: f.minX, y: f.maxY - 30, width: f.width, height: 30)
        return NSScreen.screens.contains { let i = $0.visibleFrame.intersection(t); return i.width >= 80 && i.height >= 10 }
    }
    /// as large as all screens together
    static var largest: NSSize { NSScreen.screens.reduce(NSRect.zero) { $0.union($1.frame) }.size }
    /// the yellow button and back; it does not make the app the active one
    static func minimize(_ w: NSWindow, _ on: Bool) {
        if on { if !w.isMiniaturized { w.miniaturize(nil) }; return }
        guard w.isMiniaturized else { return }
        w.deminiaturize(nil)
        if Bench.apart { w.orderBack(nil) }
    }
}

extension ThickScroll {
    /// how far it can go, along its bar
    var furthest: CGFloat {
        guard let d = documentView else { return 0 }
        return max(0, kind == .rack ? d.frame.height - contentView.bounds.height : d.frame.width - contentView.bounds.width)
    }
    func go(to v: CGFloat) {
        let c = contentView.bounds.origin
        contentView.scroll(to: kind == .rack ? NSPoint(x: c.x, y: v) : NSPoint(x: v, y: c.y))
        reflectScrolledClipView(contentView)
    }
}
