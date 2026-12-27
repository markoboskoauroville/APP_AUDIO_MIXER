// Detach.swift: the mixer's window and its menu-bar icon. v17 to v49 had two homes for the mixer, a panel hanging from the icon
// and a window; v50 has one. Marko, 15.12.2026: "when I click on the icon on the menu bar for AAM, it should be released, normal
// app, not attached to the icon, please."
// The window is a standard macOS window: movable, resizable, minimize and close, its place and size kept. While it is open the app
// is in the Dock and in Cmd+Tab; closed, only the icon is left and the sound goes on. A click on the icon shows the window, in the
// Space he is in; a click while it is in front puts it away. Right click: the devices, Show mixer, update, Quit.
import SwiftUI
import AppKit

final class Shell: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Shell()
    static let title = "AAM"
    static let frameName = "AAM.window"
    static let windowID = "aam.window"
    static let orange = NSColor(srgbRed: 0.910, green: 0.627, blue: 0.478, alpha: 1)   // v38: COPPER #e8a07a (Marko 14.12.2026: "It should be copper")

    @Published private(set) var onTop: Bool
    var item: NSStatusItem?
    private(set) var window: NSWindow?

    override init() {
        let d = UserDefaults.standard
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
        if UserDefaults.standard.bool(forKey: "drawerOpen") { Mixer.shared.drawerOpen = true }     // v50: the plugin side as it was
        // open when it was open; the first start of v50 shows it (v49 kept "detached")
        if UserDefaults.standard.object(forKey: "windowOpen") as? Bool ?? true { showWindow() } else { NSApp.setActivationPolicy(.accessory) }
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
        DispatchQueue.main.async { self.iconClicked() }      // after the status item's own mouse tracking (v19)
    }
    /// in front, here and in use: put away. Anything else (closed, minimized, behind another app, in another Space): bring it here
    func iconClicked() {
        let w = window
        let a = IconClick.act(shown: w?.isVisible ?? false, minimized: w?.isMiniaturized ?? false, here: w?.isOnActiveSpace ?? false, active: NSApp.isActive)
        if a == .hide { hide() } else { showWindow() }
    }
    var shown: Bool { (window?.isVisible ?? false) || (window?.isMiniaturized ?? false) }
    private func keepOpen(_ on: Bool) { UserDefaults.standard.set(on, forKey: "windowOpen") }

    /// the menu is built fresh from CoreAudio each time it opens; a device unplugged meanwhile makes setDefault fail, nothing else
    func showOutputMenu() {
        guard let it = item else { return }
        it.menu = deviceMenu(); it.button?.performClick(nil); it.menu = nil      // menu only for this click, so the left click stays as it was
    }
    func deviceMenu() -> NSMenu {
        let m = Mixer.shared; m.refreshOuts()
        let menu = NSMenu();
        // v83: the outputs first, then the inputs (Marko, 27.12.2026: "output devices should be first and input devices should be second")
        let head = NSMenuItem(title: "Output device", action: nil, keyEquivalent: ""); head.isEnabled = false
        head.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: nil); menu.addItem(head)
        for d in m.outs {
            let mi = NSMenuItem(title: d.name, action: #selector(pickOutput(_:)), keyEquivalent: "")
            mi.target = self; mi.representedObject = d.uid; mi.state = d.uid == m.defaultOut ? .on : .off
            menu.addItem(mi)
        }
        if m.outs.isEmpty { let n = NSMenuItem(title: "No output device", action: nil, keyEquivalent: ""); n.isEnabled = false; menu.addItem(n) }
        menu.addItem(.separator())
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
        for (t, a) in [("Show mixer", #selector(showFromMenu)), ("Check for an update", #selector(updateFromMenu)), ("Quit AAM", #selector(quitFromMenu))] {
            let mi = NSMenuItem(title: t, action: a, keyEquivalent: ""); mi.target = self; menu.addItem(mi)
        }
        return menu
    }
    @objc func showFromMenu() { showWindow() }
    @objc func updateFromMenu() { Updater.checkAtStart(delay: 0, manual: true) }
    @objc func quitFromMenu() { NSApp.terminate(nil) }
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

    /// the window away, the icon stays, the sound goes on; out of the Dock and Cmd+Tab until it is shown again
    func hide() {
        guard let w = window else { return }
        Shell.keepFrame(w); keepOpen(false)
        w.orderOut(nil)
        InputLevel.shared.shown(false); OutputLevel.shared.shown(false)                                 // nobody looks at the meter: the microphone is let go
        if !Bench.on { NSApp.setActivationPolicy(.accessory) }
    }

    func setOnTop(_ on: Bool) {
        onTop = on; UserDefaults.standard.set(on, forKey: "onTop")
        window?.level = on ? .floating : .normal
        enforceOneTitle()
        PluginWindows.shared.relevel()
    }

    func showWindow() {
        let w = makeWindow()
        keepOpen(true); InputLevel.shared.shown(true); OutputLevel.shared.shown(true)
        if Bench.on { w.orderBack(nil); return }
        w.level = onTop ? .floating : .normal
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)                                    // .moveToActiveSpace: it comes to him, he is not taken to it
        NSApp.activate(ignoringOtherApps: true)
        enforceOneTitle(); DispatchQueue.main.async { self.enforceOneTitle() }
    }

    private func makeWindow() -> NSWindow {
        if let w = window { return w }
        let hc = NSHostingController(rootView: Root())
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
        w.collectionBehavior.insert(.fullScreenAuxiliary); w.collectionBehavior.insert(.moveToActiveSpace)
        w.delegate = self
        if !w.setFrameUsingName(Shell.frameName) { w.center() }       // size, place and screen as they were
        // v31: AppKit's autosave matches the saved screen by its visible frame; when that differs at start (seen 13.12.2026 with
        // the BenQ beside the MacBook) it put the window on the other screen. AAM keeps the frame itself, in global
        // coordinates, and puts it back exactly whenever a screen still shows it.
        if let f = Shell.savedFrame() { w.setFrame(f, display: false) }
        w.setFrameAutosaveName(Shell.frameName)
        Shell.sanitize(w)
        Bench.home(w)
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

    // MARK: NSWindowDelegate
    func windowShouldClose(_ s: NSWindow) -> Bool { hide(); return false }   // closed = put away; the mixing goes on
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

    func willQuit() { if let w = window { w.saveFrame(usingName: Shell.frameName); Shell.keepFrame(w) } }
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
        let strips = max(Mixer.shared.front.count, 4)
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

/// the grip under the title "AAM": it moves the window
struct DragOut: NSViewRepresentable {
    let tip: String
    func makeNSView(context: Context) -> DragOutView { let v = DragOutView(); v.toolTip = tip; return v }
    func updateNSView(_ v: DragOutView, context: Context) { v.toolTip = tip }
}
final class DragOutView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with e: NSEvent) { window?.performDrag(with: e) }
}
