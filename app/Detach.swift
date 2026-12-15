// Detach.swift (v17). Marko, 12.12.2026: "I want to be able to detach it from the menu bar. Also, give it a color. It should be
// an orange color, the icon ... These are the tasks to be able to detach it and use it independently as a mixer."
// The mixer is ONE view (Root) with two homes: the panel under the menu-bar icon (NSPopover) and its own window. Detach (the
// button in the panel, or dragging the panel away) moves it into the window; "Attach to menu bar" (or the window's red close
// circle) puts it back. The window is a standard macOS window: movable, resizable, its frame (size, place, screen) kept by
// AppKit's frame autosave; TOP keeps it above every window. Detached at quit = detached at the next start, at the same place.
// While detached a click on the menu-bar icon brings the window to the front.
import SwiftUI
import AppKit
import Combine

final class Shell: NSObject, ObservableObject, NSPopoverDelegate, NSWindowDelegate {
    static let shared = Shell()
    static let title = "AAM"
    static let frameName = "AAM.window"
    static let windowID = "aam.window"
    static let orange = NSColor(srgbRed: 0.910, green: 0.627, blue: 0.478, alpha: 1)   // v38: COPPER #e8a07a (Marko 14.12.2026: "It should be copper")

    @Published private(set) var detached: Bool
    @Published private(set) var onTop: Bool
    var item: NSStatusItem?
    let pop = NSPopover()
    private(set) var window: NSWindow?
    private var subs = Set<AnyCancellable>()

    override init() {
        let d = UserDefaults.standard
        _detached = Published(initialValue: d.object(forKey: "detached") as? Bool ?? true)   // until v16 the app opened its window at every start
        _onTop = Published(initialValue: d.bool(forKey: "onTop"))
        super.init()
    }

    func start() {
        if Bench.on { Bench.window(makeWindow()); return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        it.button?.image = Shell.menuIcon()
        it.button?.toolTip = Shell.title
        it.button?.target = self; it.button?.action = #selector(click)
        it.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item = it
        pop.behavior = .transient
        pop.delegate = self
        pop.contentViewController = NSHostingController(rootView: Root(inWindow: false).frame(width: 720, height: 520))
        // the plugin drawer lives in the window: asked for while attached (a strip's effect, the panel button, the API),
        // the mixer detaches so the plugin has room
        Mixer.shared.$drawerOpen.receive(on: DispatchQueue.main).sink { [weak self] open in
            guard let self, open, !self.detached else { return }
            self.detach()
        }.store(in: &subs)
        if detached {
            if UserDefaults.standard.bool(forKey: "drawerOpen") { Mixer.shared.drawerOpen = true }     // v50: the plugin side as it was
            showWindow()
        }
    }

    /// the menu-bar icon in orange (not a template image: a template is drawn black or white by the system). v26 (Marko,
    /// 13.12.2026: "orange speaker in the circle ... everything is outlined, there is no fill. Zero Fill"): the app icon's mark,
    /// an outline circle and an outline speaker with two waves, strokes only (the geometry of icon/make_icon.py).
    static func menuIcon() -> NSImage? {
        // v27 (Marko, 13.12.2026: "Remove this circle around it. A speaker is enough."): the speaker and its two waves only
        let side: CGFloat = 18
        let img = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            // the v26 geometry (1024 canvas): speaker x 360...520, waves to x 696, y 386...638; fitted into 18 pt
            let lw: CGFloat = 1.3, x0: CGFloat = 352, w0: CGFloat = 352, y0: CGFloat = 512
            // v36: a charcoal rounded tile, the speaker and waves pink-red on it, 2 pt of room round the mark
            NSColor(srgbRed: 0.12, green: 0.125, blue: 0.135, alpha: 1).setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: side, height: side), xRadius: 4, yRadius: 4).fill()
            let k = (side - 4 - lw) / w0
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: 2 + lw / 2 + (x - x0) * k, y: side / 2 + (y - y0) * k) }
            orange.setStroke()
            let sp = NSBezierPath()
            let pts: [(CGFloat, CGFloat)] = [(360, 462), (426, 462), (520, 386), (520, 638), (426, 562), (360, 562)]
            sp.move(to: p(pts[0].0, pts[0].1)); for q in pts.dropFirst() { sp.line(to: p(q.0, q.1)) }; sp.close()
            sp.lineWidth = lw; sp.lineJoinStyle = .round; sp.stroke()
            for (r, half) in [(CGFloat(78), CGFloat(40)), (CGFloat(150), CGFloat(40))] {
                let w = NSBezierPath()
                w.appendArc(withCenter: p(532, 512), radius: r * k, startAngle: -half, endAngle: half)
                w.lineWidth = lw; w.lineCapStyle = .round; w.stroke()
            }
            return true
        }
        img.isTemplate = false
        img.accessibilityDescription = title
        return img
    }

    @objc func click() {
        // v32 (Marko, 14.12.2026: "right-mouse-button on the icon on a menu bar, open all the available output devices"): a right
        // click (or Control-click) lists every output device; the tick is the Mac's default output, the same one the header menu sets
        if let e = NSApp.currentEvent, e.type == .rightMouseUp || (e.type == .leftMouseUp && e.modifierFlags.contains(.control)) { showOutputMenu(); return }
        // v19: after the status item's own mouse tracking, else a minimized window stayed in the Dock (seen on v18)
        if detached { DispatchQueue.main.async { self.showWindow() }; return }
        guard let b = item?.button else { return }
        if pop.isShown { pop.performClose(nil) } else { pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true) }
    }

    /// the menu is built fresh from CoreAudio each time it opens; a device unplugged meanwhile makes setDefault fail, nothing else
    func showOutputMenu() {
        guard let it = item else { return }
        let m = Mixer.shared; m.refreshOuts()
        let menu = NSMenu();
        // v45: the input first, then the output (Marko, 15.12.2026)
        let ins = Inputs.shared; ins.refresh()
        let ih = NSMenuItem(title: "Input device", action: nil, keyEquivalent: ""); ih.isEnabled = false
        ih.image = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: nil); menu.addItem(ih)
        for d in ins.list {
            let mi = NSMenuItem(title: d.name, action: #selector(pickInput(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = d.uid; mi.state = d.uid == ins.def ? .on : .off
            menu.addItem(mi)
        }
        if ins.list.isEmpty { let n = NSMenuItem(title: "No input device", action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
        menu.addItem(.separator())
        let head = NSMenuItem(title: "Output device", action: nil, keyEquivalent: ""); head.isEnabled = false
        head.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil); menu.addItem(head)
        for d in m.outs {
            let mi = NSMenuItem(title: d.name, action: #selector(pickOutput(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = d.uid; mi.state = d.uid == m.defaultOut ? .on : .off
            menu.addItem(mi)
        }
        if m.outs.isEmpty { let n = NSMenuItem(title: "No output device", action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
        it.menu = menu; it.button?.performClick(nil); it.menu = nil      // menu only for this click, so the left click stays as it was
    }
    @objc func pickInput(_ s: NSMenuItem) {
        let i = Inputs.shared; i.refresh()
        guard let uid = s.representedObject as? String, let d = i.list.first(where: { $0.uid == uid }) else { return }
        i.setDefault(d)
    }
    @objc func pickOutput(_ s: NSMenuItem) {
        let m = Mixer.shared; m.refreshOuts()
        guard let uid = s.representedObject as? String, let d = m.outs.first(where: { $0.uid == uid }) else { return }   // unplugged since the menu opened
        m.setDefaultOut(d)
    }

    private func setDetached(_ on: Bool) { detached = on; UserDefaults.standard.set(on, forKey: "detached") }

    func detach() {
        if pop.isShown { pop.performClose(nil) }
        setDetached(true)
        showWindow()
    }

    /// back into the menu bar; `showPanel` drops the panel at once so the mixer does not seem gone
    func attach(showPanel: Bool = true) {
        setDetached(false)
        if let w = window { w.saveFrame(usingName: Shell.frameName); Shell.keepFrame(w); w.orderOut(nil) }
        guard showPanel, let b = item?.button else { return }
        DispatchQueue.main.async {
            self.pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true)
        }
    }

    func setOnTop(_ on: Bool) {
        onTop = on; UserDefaults.standard.set(on, forKey: "onTop")
        window?.level = on ? .floating : .normal
        enforceOneTitle()
    }

    func showWindow() {
        let w = makeWindow()
        w.level = onTop ? .floating : .normal
        NSApp.activate(ignoringOtherApps: true)
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        enforceOneTitle(); DispatchQueue.main.async { self.enforceOneTitle() }
    }

    private func makeWindow() -> NSWindow {
        if let w = window { return w }
        let hc = NSHostingController(rootView: Root(inWindow: true))
        hc.sizingOptions = []                                          // the content never dictates the window's size
        let w = (Bench.on ? BenchWindow.self : NSWindow.self).init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.contentViewController = hc
        w.setContentSize(NSSize(width: 760, height: 540))
        w.identifier = NSUserInterfaceItemIdentifier(Shell.windowID)
        w.title = Shell.title
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = SkinStore.shared.skin.windowNSColor
        NotificationCenter.default.addObserver(forName: .skinChanged, object: nil, queue: .main) { [weak w] _ in w?.backgroundColor = SkinStore.shared.skin.windowNSColor }
        w.contentMinSize = Shell.minContent
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenAuxiliary)
        w.delegate = self
        if !w.setFrameUsingName(Shell.frameName) { w.center() }       // size, place and screen as they were
        // v31: AppKit's autosave matches the saved screen by its visible frame; when that differs at start (seen 13.12.2026 with
        // the BenQ beside the MacBook) it put the window on the other screen. AAM keeps the frame itself, in global
        // coordinates, and puts it back exactly whenever a screen still shows it.
        if let f = Shell.savedFrame() { w.setFrame(f, display: false) }
        w.setFrameAutosaveName(Shell.frameName)
        Shell.sanitize(w)
        window = w
        return w
    }

    /// One title only (MANTRA_MANIFEST modules/one-title-only.md): the header draws "AAM"; the system title stays hidden.
    func enforceOneTitle() {
        guard let w = window else { return }
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        if let bar = w.standardWindowButton(.closeButton)?.superview {
            for v in bar.subviews where (v as? NSTextField)?.stringValue == w.title { v.isHidden = true }
        }
    }

    // MARK: NSPopoverDelegate: dragging the panel away from the menu bar detaches it into the window
    func popoverShouldDetach(_ p: NSPopover) -> Bool { true }
    func detachableWindow(for p: NSPopover) -> NSWindow? {
        setDetached(true)
        let w = makeWindow()
        w.level = onTop ? .floating : .normal
        DispatchQueue.main.async { self.enforceOneTitle() }
        return w
    }
    func popoverDidDetach(_ p: NSPopover) { setDetached(true); DispatchQueue.main.async { self.enforceOneTitle() } }
    /// the panel closed in the middle of a drag-out: the window that follows the pointer comes forward
    func popoverDidClose(_ n: Notification) { if dragging { dragging = false; showWindow() } }

    // MARK: v19 drag-out. AppKit's own popover detach never started on the SwiftUI panel (v18: dragging its background only
    // closed it), so the title "AAM" is a grip: dragged more than 6 pt, the window appears under the pointer and follows it;
    // let go = detached. In the window the same grip moves the window.
    private var dragging = false
    private let grab = NSPoint(x: 40, y: 50)                      // where the pointer holds the window, from its top left
    func beginDragOut(at p: NSPoint) {
        dragging = true
        setDetached(true)
        let w = makeWindow()
        w.level = onTop ? .floating : .normal
        w.setFrameTopLeftPoint(NSPoint(x: p.x - grab.x, y: p.y + grab.y))
        w.orderFront(nil); enforceOneTitle()
    }
    func dragOut(to p: NSPoint) { window?.setFrameTopLeftPoint(NSPoint(x: p.x - grab.x, y: p.y + grab.y)) }
    func endDragOut() {
        dragging = false
        if pop.isShown { pop.performClose(nil) }
        showWindow()
        window?.saveFrame(usingName: Shell.frameName)
    }

    // MARK: NSWindowDelegate
    func windowShouldClose(_ s: NSWindow) -> Bool { attach(showPanel: false); return false }   // red circle = back to the menu bar
    func windowDidBecomeKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResignKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResize(_ n: Notification) { enforceOneTitle(); enforceMinSize(n) }
    func enforceMinSize(_ n: Notification) {
        // v39: the window is never smaller than the minimum, whoever resizes it (a restored frame, Accessibility, a snap tool)
        guard let w = n.object as? NSWindow, w === window else { return }
        let c = w.contentRect(forFrameRect: w.frame).size
        guard c.width < Shell.minContent.width - 0.5 || c.height < Shell.minContent.height - 0.5 else { return }
        var f = w.frameRect(forContentRect: NSRect(origin: .zero, size: NSSize(width: max(c.width, Shell.minContent.width), height: max(c.height, Shell.minContent.height))))
        f.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - f.height)
        DispatchQueue.main.async { w.setFrame(f, display: true) }
    }
    func windowWillResize(_ w: NSWindow, to size: NSSize) -> NSSize {
        let m = w.frameRect(forContentRect: NSRect(origin: .zero, size: Shell.minContent)).size
        return NSSize(width: max(size.width, m.width), height: max(size.height, m.height))
    }
    func windowDidEnterFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowDidExitFullScreen(_ n: Notification) { enforceOneTitle() }

    func willQuit() { if detached, let w = window { w.saveFrame(usingName: Shell.frameName); Shell.keepFrame(w) } }
    // v31: the window's frame kept by AAM (preference windowFrame), restored only if it lies on a screen that is there now
    static func keepFrame(_ w: NSWindow) { UserDefaults.standard.set(NSStringFromRect(w.frame), forKey: "windowFrame") }
    /// v39: never smaller than this (the header, a pinned second row and two whole strips); the bug of v38 was a 361x299 window
    /// v50: with the plugin side open, both sides at their minimum
    static var minContent: NSSize { NSSize(width: Split.minWindow(sideOpen: Mixer.shared.drawerOpen), height: 440) }
    /// a window whose frame is too small, or that no screen shows, opens at a good default size on a screen (all strips if they fit)
    static func sanitize(_ w: NSWindow) {
        w.contentMinSize = minContent
        let screens = NSScreen.screens
        let shown = screens.first { s in let i = s.visibleFrame.intersection(w.frame); return i.width >= 200 && i.height >= 120 }
        let small = w.contentRect(forFrameRect: w.frame).width < minContent.width || w.contentRect(forFrameRect: w.frame).height < minContent.height
        let scr = shown ?? NSScreen.main ?? screens.first
        guard let scr = scr, small || shown == nil || !scr.visibleFrame.contains(NSPoint(x: w.frame.minX + 40, y: w.frame.maxY - 10)) else { return }
        let vf = scr.visibleFrame
        let strips = max(Mixer.shared.strips.count, 4)
        let cw = min(vf.width - 40, max(minContent.width, CGFloat(10 + 112 + 19 + strips * 118 + 10)))
        let ch = min(vf.height - 40, 640)
        var f = w.frameRect(forContentRect: NSRect(x: 0, y: 0, width: cw, height: max(ch, minContent.height)))
        f.origin = NSPoint(x: vf.midX - f.width / 2, y: vf.midY - f.height / 2)
        w.setFrame(f, display: false)
        keepFrame(w)
    }
    static func savedFrame() -> NSRect? {
        guard let t = UserDefaults.standard.string(forKey: "windowFrame") else { return nil }
        let f = NSRectFromString(t)
        guard f.width >= minContent.width, f.height >= minContent.height else { return nil }
        let title = NSRect(x: f.minX, y: f.maxY - 30, width: f.width, height: 30)         // the title bar must be reachable
        return NSScreen.screens.contains { $0.frame.intersects(title) } ? f : nil
    }
    func windowDidMove(_ n: Notification) { if let w = n.object as? NSWindow, w.isVisible { Shell.keepFrame(w) } }
    func windowDidEndLiveResize(_ n: Notification) { if let w = n.object as? NSWindow { Shell.keepFrame(w) } }
}

/// Pressable controls highlight (MANTRA_MANIFEST modules/workflow-interface.md, 10.11.2026): a light fill and a hairline on
/// hover, a pointing hand. One modifier for every pressable control of the app.
struct PressHover: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var hot = false
    func body(content: Content) -> some View {
        let on = hot && enabled
        content
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(on ? 0.12 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white.opacity(on ? 0.55 : 0), lineWidth: 1))
            .animation(.easeOut(duration: 0.12), value: on)
            .onHover { inside in
                hot = inside
                if enabled { if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
            }
    }
}
extension View { func pressHover() -> some View { modifier(PressHover()) } }

/// a header icon button: the whole square is the button, it highlights on hover
struct HeadIcon: View {
    let symbol: String
    var tint: Color = .white
    let help: String
    let id: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(tint)
                .frame(width: 26, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover().help(help).accessibilityLabel(help).accessibilityIdentifier(id)
    }
}

/// TOP (MANTRA_MANIFEST modules/swift-apps.md, "the first row"): green while the window stays above every other window
struct TopButton: View {
    @ObservedObject var shell = Shell.shared
    var body: some View {
        Button { shell.setOnTop(!shell.onTop) } label: {
            Text("TOP").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(shell.onTop ? K.accent : K.dim)
                .frame(width: 38, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover()
        .help(shell.onTop ? "The window stays above every other window. Click: a normal window." : "Keep the window above every other window")
        .accessibilityLabel("Top").accessibilityIdentifier("top").accessibilityValue(shell.onTop ? "on" : "off")
    }
}

/// the grip under the title "AAM": drag it away from the menu bar to detach; in the window it moves the window
struct DragOut: NSViewRepresentable {
    let tip: String
    func makeNSView(context: Context) -> DragOutView { let v = DragOutView(); v.toolTip = tip; return v }
    func updateNSView(_ v: DragOutView, context: Context) { v.toolTip = tip }
}
final class DragOutView: NSView {
    private var start: NSPoint?
    private var moving = false
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with e: NSEvent) {
        if let w = window, w.identifier?.rawValue == Shell.windowID { w.performDrag(with: e); return }
        start = NSEvent.mouseLocation; moving = false
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = start else { return }
        let p = NSEvent.mouseLocation
        if !moving, hypot(p.x - s.x, p.y - s.y) > 6 { moving = true; NSCursor.closedHand.set(); Shell.shared.beginDragOut(at: p) }
        if moving { Shell.shared.dragOut(to: p) }
    }
    override func mouseUp(with e: NSEvent) {
        if moving { Shell.shared.endDragOut() }
        start = nil; moving = false
    }
}
