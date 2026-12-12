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
    static let orange = NSColor(srgbRed: 0.98, green: 0.49, blue: 0.07, alpha: 1)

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
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        it.button?.image = Shell.menuIcon()
        it.button?.toolTip = Shell.title
        it.button?.target = self; it.button?.action = #selector(click)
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
        if detached { showWindow() }
    }

    /// the menu-bar icon in orange (not a template image: a template is drawn black or white by the system). White speaker on an
    /// orange disc reads on a light and on a dark menu bar alike.
    static func menuIcon() -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white, orange]))
        let img = NSImage(systemSymbolName: "speaker.wave.2.circle.fill", accessibilityDescription: title)?.withSymbolConfiguration(cfg)
        img?.isTemplate = false
        return img
    }

    @objc func click() {
        if detached { showWindow(); return }
        guard let b = item?.button else { return }
        if pop.isShown { pop.performClose(nil) } else { pop.show(relativeTo: b.bounds, of: b, preferredEdge: .minY); NSApp.activate(ignoringOtherApps: true) }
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
        if let w = window { w.saveFrame(usingName: Shell.frameName); w.orderOut(nil) }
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
        if w.isMiniaturized { w.deminiaturize(nil) }
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        enforceOneTitle(); DispatchQueue.main.async { self.enforceOneTitle() }
    }

    private func makeWindow() -> NSWindow {
        if let w = window { return w }
        let hc = NSHostingController(rootView: Root(inWindow: true))
        hc.sizingOptions = []                                          // the content never dictates the window's size
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 540),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.contentViewController = hc
        w.setContentSize(NSSize(width: 760, height: 540))
        w.identifier = NSUserInterfaceItemIdentifier(Shell.windowID)
        w.title = Shell.title
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(srgbRed: 0.10, green: 0.105, blue: 0.115, alpha: 1)
        w.contentMinSize = NSSize(width: 520, height: 420)
        w.isReleasedWhenClosed = false
        w.collectionBehavior.insert(.fullScreenAuxiliary)
        w.delegate = self
        if !w.setFrameUsingName(Shell.frameName) { w.center() }       // size, place and screen as they were
        w.setFrameAutosaveName(Shell.frameName)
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

    // MARK: NSWindowDelegate
    func windowShouldClose(_ s: NSWindow) -> Bool { attach(showPanel: false); return false }   // red circle = back to the menu bar
    func windowDidBecomeKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResignKey(_ n: Notification) { enforceOneTitle() }
    func windowDidResize(_ n: Notification) { enforceOneTitle() }
    func windowDidEnterFullScreen(_ n: Notification) { enforceOneTitle() }
    func windowDidExitFullScreen(_ n: Notification) { enforceOneTitle() }

    func willQuit() { if detached, let w = window { w.saveFrame(usingName: Shell.frameName) } }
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
            Text("TOP").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(shell.onTop ? Color.green : K.dim)
                .frame(width: 38, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover()
        .help(shell.onTop ? "The window stays above every other window. Click: a normal window." : "Keep the window above every other window")
        .accessibilityLabel("Top").accessibilityIdentifier("top").accessibilityValue(shell.onTop ? "on" : "off")
    }
}
