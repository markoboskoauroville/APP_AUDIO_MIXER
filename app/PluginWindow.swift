// PluginWindow.swift (v53): a plugin's interface in its own floating window, opened from its slot in the strip. Marko,
// 24.12.2026: "I am not able to open UI from the audio strip itself and I am not able to close. Everything goes to this side
// panel ... I want actually that I can do everything in the small size also. Same as in Da Vinci Resolve Fairlight."
// An interface is ONE view and has one place: while a window holds it, its card in the plugin side shows a line; closing the
// window gives it back. The sound is never touched here.
import SwiftUI
import AppKit

/// a plugin's own view as it sits in a room of ours (a card, or a window): put there, its size followed, taken out again
final class PluginGuest {
    private(set) var view: NSView?
    private weak var room: NSView?
    private var watching: [Any] = []
    private var measuring = false
    private var resized: (CGSize) -> Void = { _ in }

    func take(_ c: NSViewController, into room: NSView, resized: @escaping (CGSize) -> Void) {
        drop()
        let v = c.view
        view = v; self.room = room; self.resized = resized
        v.autoresizingMask = []
        v.setFrameOrigin(.zero); room.addSubview(v)
        let nc = NotificationCenter.default
        for x in [v] + v.subviews {                        // a plugin that changes its own size (FabFilter's sizes, a fold-out panel)
            x.postsFrameChangedNotifications = true
            watching.append(nc.addObserver(forName: NSView.frameDidChangeNotification, object: x, queue: .main) { [weak self] n in self?.grown(n.object as? NSView) })
        }
        watching.append(c.observe(\.preferredContentSize, options: [.new]) { [weak self] c, _ in
            let p = c.preferredContentSize
            guard p.width >= 50, p.height >= 50 else { return }
            DispatchQueue.main.async { if let v = self?.view, v.frame.size != p { v.setFrameSize(p) } }
        })
    }
    /// after the plugin's own code has finished: take its new size
    private func grown(_ x: NSView?) {
        guard !measuring else { return }
        measuring = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.measuring = false }
            guard let v = self.view else { return }
            if let x, x !== v, v.subviews.count == 1, x.frame.width >= 50, x.frame.height >= 50, x.frame.size != v.frame.size {
                v.autoresizesSubviews = false; v.setFrameSize(x.frame.size); v.autoresizesSubviews = true
            }
            let sz = v.frame.size
            if sz.width >= 50, sz.height >= 50 { self.resized(sz) }
        }
    }
    func drop() {
        for w in watching { if let k = w as? NSKeyValueObservation { k.invalidate() } else { NotificationCenter.default.removeObserver(w) } }
        watching = []
        if let v = view, v.superview === room { v.removeFromSuperview() }      // not from a room that has taken it since
        view = nil
    }
    /// v69: out of its window for good. A Waves interface throws its own inner view away when it leaves a window and stays empty in
    /// the next one (measured 26.12.2026), so no interface is used twice: the next opening asks the plugin's factory for a fresh one.
    /// Only a unit without a factory of its own (AUv3) keeps the one it gave: asked again, it gives none.
    func retire(_ u: FXUnit) {
        guard let v = view else { return }
        drop()
        if u.fresh, u.vc?.view === v { u.old = v; u.vc = nil }
    }
}

/// v82: the snapshots under every plugin window, as wide as the plugin. Marko, 27.12.2026: "attached at the bottom, in the length of the
/// plugin UI ... Same as in SideDrawer". The camera and the list are the drawer's own (SnapControls): one state, one list.
struct SnapBar: View {
    static let height: CGFloat = 36
    @ObservedObject var u: FXUnit
    @ObservedObject var skins = SkinStore.shared
    var body: some View {
        SnapControls(u: u).frame(maxWidth: 420).padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(K.strip)
            .overlay(alignment: .top) { Rectangle().fill(K.line).frame(height: 1) }
            .foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark).id(skins.id)
    }
}

/// every plugin window there is, one per plugin
final class PluginWindows: NSObject, NSWindowDelegate {
    static let shared = PluginWindows()
    static let identifier = "aam.plugin"
    private static let head: CGFloat = 28                  // the line with the close button and the title
    private final class Win {
        let s: Strip, u: FXUnit, window: NSWindow
        let guest = PluginGuest(), room = FlippedView(), scroll = NSScrollView()
        let title: NSTextField
        let bar: NSHostingView<SnapBar>                    // v82
        var step: CGFloat = 0                              // how far down and along it was put
        init(_ s: Strip, _ u: FXUnit, _ window: NSWindow) { self.s = s; self.u = u; self.window = window; title = NSTextField(labelWithString: window.title); bar = NSHostingView(rootView: SnapBar(u: u)) }
    }
    private var wins: [UUID: Win] = [:]
    func window(_ u: FXUnit) -> NSWindow? { wins[u.id]?.window }       // v75
    var units: [FXUnit] { wins.values.map(\.u) }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(forName: .skinChanged, object: nil, queue: .main) { [weak self] _ in self?.wins.values.forEach { $0.window.backgroundColor = SkinStore.shared.skin.windowNSColor } }
    }

    func toggle(_ s: Strip, _ u: FXUnit) { if u.floating { close(u) } else { open(s, u) } }
    func open(_ s: Strip, _ u: FXUnit) {
        if let w = wins[u.id] { front(w.window); return }
        u.floating = true; u.byRoute = Front.route          // v94: the interface may arrive later
        RackHost.shared.cards[u.id]?.away(true)
        RackHost.shared.refresh()
        if u.vc == nil { Mixer.shared.loadView(u) } else { build(s, u) }
    }
    /// the interface has been asked for and is here
    func arrived(_ u: FXUnit) {
        guard u.floating, wins[u.id] == nil, let s = Mixer.shared.rackStrips.first(where: { $0.fx.contains { $0 === u } }) else { return }
        build(s, u)
    }
    func close(_ u: FXUnit) { if let w = wins[u.id] { w.window.close() } else { u.floating = false; RackHost.shared.refresh() } }

    private func build(_ s: Strip, _ u: FXUnit) {
        guard let c = u.vc else { return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 300), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.identifier = NSUserInterfaceItemIdentifier(Self.identifier)
        w.title = "\(s.name): \(u.short)"
        w.titleVisibility = .hidden                        // one title only: ours, in the title line
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = SkinStore.shared.skin.windowNSColor
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenAuxiliary); w.collectionBehavior.insert(.moveToActiveSpace)
        w.delegate = self
        let x = Win(s, u, w)
        x.title.font = .systemFont(ofSize: 13, weight: .semibold); x.title.alignment = .center; x.title.lineBreakMode = .byTruncatingTail
        x.room.autoresizesSubviews = false
        x.scroll.drawsBackground = false; x.scroll.hasVerticalScroller = true; x.scroll.hasHorizontalScroller = true; x.scroll.autohidesScrollers = true
        x.scroll.documentView = x.room
        x.bar.sizingOptions = []; x.bar.safeAreaRegions = []
        Mixer.shared.loadPresetNames(u)
        w.contentView?.addSubview(x.scroll); w.contentView?.addSubview(x.title); w.contentView?.addSubview(x.bar)
        wins[u.id] = x
        x.guest.take(c, into: x.room) { [weak self, weak x] sz in
            guard let self, let x, sz != x.u.viewSize else { return }
            let was = self.covers(x.window)
            x.u.viewSize = sz; self.fit(x)
            if !was, self.covers(x.window) { self.place(x) }                     // grown over the mixer or a neighbour: put again
        }
        fit(x)
        x.step = CGFloat(wins.count - 1) * 26
        place(x)
        w.level = level
        if Bench.apart { w.ignoresMouseEvents = true; w.orderBack(nil); return }      // the bench never comes forward
        front(w, route: u.byRoute)
    }
    /// the window as large as the interface, and no larger than the screen (then it scrolls); its upper left corner stays
    private func fit(_ x: Win) {
        let size = x.u.viewSize, w = x.window
        let screen = (w.screen ?? Shell.shared.window?.screen ?? NSScreen.main)?.visibleFrame.size ?? NSSize(width: 1440, height: 850)
        let width = min(max(size.width, 260), screen.width), height = min(size.height + Self.head + SnapBar.height, screen.height)
        let top = NSPoint(x: w.frame.minX, y: w.frame.maxY)
        w.setContentSize(NSSize(width: width, height: height))
        w.setFrameTopLeftPoint(top)
        x.bar.frame = NSRect(x: 0, y: 0, width: width, height: SnapBar.height)      // outside the scroll: always seen, also under a plugin taller than the screen
        x.scroll.frame = NSRect(x: 0, y: SnapBar.height, width: width, height: height - Self.head - SnapBar.height)
        x.title.frame = NSRect(x: 72, y: height - Self.head + 6, width: max(0, width - 144), height: 17)
        x.room.frame = NSRect(x: 0, y: 0, width: max(width, size.width), height: size.height)
        x.guest.view?.setFrameOrigin(NSPoint(x: max(0, ((width - size.width) / 2).rounded(.down)), y: 0))
    }
    /// v55: the place is Beside's (Logic.swift): right of the mixer, left, below, above, never over another plugin window
    /// while a free place is left; none holds it: the slot column of its strip stays uncovered
    private func place(_ x: Win) {
        let w = x.window
        guard let screen = (Shell.shared.window?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let r = Beside.place(size: w.frame.size, screen: screen, mixer: Shell.shared.window?.frame ?? screen, column: column(x.u), others: others(w), step: x.step)
        w.setFrameOrigin(r.origin)
    }
    private func others(_ w: NSWindow) -> [CGRect] { wins.values.map(\.window).filter { $0 !== w && !$0.isMiniaturized }.map(\.frame) }
    /// where the slots of the effect's strip stand on the screen, over the mixer's whole height (nil: not in the window)
    private func column(_ u: FXUnit) -> CGRect? {
        guard let main = Shell.shared.window, let root = main.contentView else { return nil }
        func find(_ v: NSView) -> ChipMouseView? {
            if let c = v as? ChipMouseView, c.u === u { return c }
            for s in v.subviews { if let c = find(s) { return c } }
            return nil
        }
        guard let chip = find(root) else { return nil }
        let r = main.convertToScreen(chip.convert(chip.bounds, to: nil))
        let button: CGFloat = 18                           // the window button and the x, left and right of the name (FXSlot)
        let c = CGRect(x: r.minX - button, y: main.frame.minY, width: r.width + 2 * button, height: main.frame.height)
        return c.intersects(main.frame) ? c : nil
    }
    private func covers(_ w: NSWindow) -> Bool {
        (Shell.shared.window.map { Beside.overlap($0.frame, w.frame) } ?? false) || others(w).contains { Beside.overlap($0, w.frame) }
    }
    private func front(_ w: NSWindow, route: Bool = Front.route) {
        guard !Bench.apart else { return }
        Front.show(w, route: route)
    }
    /// with TOP on, the plugin windows are one step above the mixer, so a click on the mixer never buries them
    private var level: NSWindow.Level { Shell.shared.onTop ? NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1) : .normal }
    func relevel() { wins.values.forEach { $0.window.level = level } }

    func windowWillClose(_ n: Notification) {
        guard let w = n.object as? NSWindow, let found = wins.first(where: { $0.value.window === w }) else { return }
        let (id, x) = found
        x.guest.retire(x.u)
        wins[id] = nil
        x.u.floating = false
        RackHost.shared.refresh()                          // the card asks for a view of its own
        DispatchQueue.main.async { _ = w }                 // it lives until it has finished closing
    }

    /// for GET /ui
    var json: [[String: Any]] {
        wins.values.map { x -> (String, Int, [String: Any]) in
            let i = x.s.fx.firstIndex { $0 === x.u } ?? -1
            return (x.s.name, i, ["title": x.window.title, "app": x.s.name, "index": i, "frame": NSStringFromRect(x.window.frame),
                                  "view": x.guest.view.map { NSStringFromRect($0.frame) } ?? "", "view_in_window": x.guest.view.map { NSStringFromRect($0.convert($0.bounds, to: nil)) } ?? "",
                                  "snapshot_bar": x.bar.window === x.window ? NSStringFromRect(x.bar.convert(x.bar.bounds, to: nil)) : "", "snapshot": x.u.preset, "snapshots": x.u.presetNames, "loaded": x.guest.view?.window === x.window,
                                  "visible": x.window.isVisible, "minimized": x.window.isMiniaturized, "level": x.window.level.rawValue])
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
    }
}
