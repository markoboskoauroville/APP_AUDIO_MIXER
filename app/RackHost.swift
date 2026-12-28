// RackHost.swift (v50): the plugins of one app, one under another. Marko, 15.12.2026: "There should be Gullfoss and the section
// representing Gullfoss and at the top is the plus. This stripe is always going together with user interface I can collapse
// user interface through the strap There should be kind of greater than sign which is looking down when the UI is open".
// Each plugin is ONE card: its stripe, and attached under it its own interface. Plain AppKit: the interfaces are real AppKit views
// (Cocoa, OpenGL, Metal), and SwiftUI's scroll view did not scroll them (v8). v53: a card gives its view to PluginWindow. Closing a card hides its interface and keeps it
// alive; changing to another app takes the card out of the window and keeps it too. The sound is never touched here.
import SwiftUI
import AppKit
import Combine
import AudioToolbox

struct StripeIcon: View {
    let symbol: String
    var tint: Color = K.dim
    var size: CGFloat = 11
    var wide: CGFloat = 24
    let help: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold)).foregroundStyle(tint).frame(width: wide, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain).pressHover().help(help).accessibilityLabel(help)
    }
}

final class StripeInfo: ObservableObject {
    @Published var n = 1
    @Published var count = 1
    @Published var compact = false
}

struct Stripe: View {
    let s: Strip
    @ObservedObject var u: FXUnit
    @ObservedObject var i: StripeInfo
    @ObservedObject var skins = SkinStore.shared
    @ObservedObject var mm = MidiMap.shared
    var m: Mixer { Mixer.shared }
    private var card: String { "card." + s.id + MidiMap.fx + String(i.n - 1) }      // DC1: where its order number, name and MIDI number are drawn
    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 6) {
                StripeIcon(symbol: u.open ? "chevron.down" : "chevron.right", tint: K.ink, size: 12, help: u.open ? "Close \(u.short)" : "Open \(u.short)") { m.toggleOpen(s, u) }
                    .accessibilityIdentifier("plugin-open")
                StripeIcon(symbol: "power", tint: FXSlot.colour(OnOff.lamp(u)), size: 12, help: u.silent ? "Switch on" : "Bypass") { m.toggleBypass(s, u) }
                    .mappable(s.id + MidiMap.fx + String(i.n - 1), tag: "midi-card.")          // v97
                if mm.mode, let k = mm.map[s.id + MidiMap.fx + String(i.n - 1)] {      // v108: the MIDI number runs on past the power button: the order number and the name start after it
                    Color.clear.frame(width: max(0, FXSlot.numberWidth(k.text) - 28), height: 1)
                }
                Button { m.toggleOpen(s, u) } label: { HStack(spacing: 6) {
                    Text("\(i.n)").font(.system(size: 11).monospacedDigit()).foregroundStyle(K.dim).noted(card, "order")
                    Text(u.short).font(.system(size: 13, weight: .semibold)).foregroundStyle(u.silent ? K.dim : K.ink).lineLimit(1).truncationMode(.tail).noted(card, "name")
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()) }.buttonStyle(.plain).help(u.open ? "Close \(u.short)" : "Open \(u.short)")
                if !i.compact { SnapControls(u: u).frame(width: 190) }
                HStack(spacing: 0) {
                    StripeIcon(symbol: "arrow.up", help: "Later in the chain") { m.moveEffect(s, u, by: 1) }.disabled(i.n == i.count).opacity(i.n == i.count ? 0.35 : 1)
                    StripeIcon(symbol: "arrow.down", help: "Earlier in the chain") { m.moveEffect(s, u, by: -1) }.disabled(i.n == 1).opacity(i.n == 1 ? 0.35 : 1)
                    StripeIcon(symbol: "xmark", help: "Remove \(u.short)") { m.removeEffect(s, u) }
                }
            }.frame(height: 30)
            if i.compact { SnapControls(u: u).padding(.horizontal, 2) }
        }
        .padding(.horizontal, 6).frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(name: "strip")
        .foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark).id(skins.id)
    }
}

final class RackCard: NSView {
    let u: FXUnit
    let info = StripeInfo()
    private let stripe: NSHostingView<Stripe>
    let pane = ThickScroll(.plugin)
    private let room = FlippedView()                      // holds the plugin's own view
    private let wait = NSTextField(labelWithString: "Opening…")
    private let box = PluginGuest()
    var guest: NSView? { box.view }
    var spot = RackMath.Spot(y: 0, height: 36, stripe: 36, pane: 0, hbar: false)
    override var isFlipped: Bool { true }

    init(_ s: Strip, _ u: FXUnit) {
        self.u = u
        stripe = NSHostingView(rootView: Stripe(s: s, u: u, i: info))
        super.init(frame: .zero)
        stripe.sizingOptions = []; stripe.safeAreaRegions = []
        room.autoresizesSubviews = false
        pane.documentView = room; pane.isHidden = true
        wait.font = .systemFont(ofSize: 12); wait.textColor = .secondaryLabelColor
        addSubview(stripe); addSubview(pane); room.addSubview(wait)
        autoresizesSubviews = false
        grey = u.$bypass.merge(with: u.$rackOff).dropFirst(2).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.needsDisplay = true }
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { drop() }
    private var grey: AnyCancellable?

    /// the interface comes in once and stays as long as the card is in a window
    func attach() {
        guard guest == nil, !u.floating, let c = u.vc else { return }
        wait.isHidden = true
        box.take(c, into: room) { [weak self] sz in
            guard let self, sz != self.u.viewSize else { return }
            self.u.viewSize = sz; RackHost.shared.lay()
        }
    }
    /// v53: its interface is in a window of its own: the card says so, and takes it back afterwards
    func away(_ on: Bool) {
        if on { drop() }
        guard guest == nil else { return }
        wait.stringValue = on ? "Open in its own window" : "Opening…"; wait.isHidden = false
    }
    func drop() { box.retire(u) }
    /// v69: the card has left its window (the side rack closed, another app's rack, a new drawer): its interface is not used again.
    /// Afterwards, not inside AppKit's own walk through the views; back in a window by then, it gets a fresh one.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { left = true }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.left { self.left = false; self.drop() }
            if self.window != nil, self.guest == nil { RackHost.shared.refresh() }
        }
    }
    private var left = false
    var item: RackMath.Item { .init(open: u.open, size: guest == nil ? CGSize(width: 100, height: 44) : u.viewSize) }

    func put(_ p: RackMath.Spot, width: CGFloat) {
        spot = p
        let f = NSRect(x: 0, y: p.y, width: width, height: p.height)
        if frame != f { frame = f }
        stripe.frame = NSRect(x: 0, y: 0, width: width, height: p.stripe)
        let c = RackMath.compact(width); if info.compact != c { info.compact = c }
        pane.isHidden = !u.open
        if u.open {
            let e = RackMath.edge, size = item.size, w = width - 2 * e
            pane.barOn = p.hbar
            pane.frame = NSRect(x: e, y: p.stripe, width: w, height: p.pane)
            room.frame = NSRect(x: 0, y: 0, width: max(w, size.width), height: size.height)
            if let g = guest { let o = NSPoint(x: p.hbar ? 0 : ((w - size.width) / 2).rounded(.down), y: 0); if g.frame.origin != o { g.setFrameOrigin(o) } }
            wait.sizeToFit(); wait.setFrameOrigin(NSPoint(x: 14, y: 14))
            pane.settle()
        }
        needsDisplay = true
    }
    override func draw(_ r: NSRect) {
        let b = bounds.insetBy(dx: 0.5, dy: 0.5), path = NSBezierPath(roundedRect: b, xRadius: 8, yRadius: 8)
        NSColor(K.strip).setFill(); path.fill()
        if u.open {                                        // the open one's stripe in the accent, its interface hanging from it
            NSGraphicsContext.saveGraphicsState(); path.addClip()
            NSColor(u.silent ? Color(white: 0.5) : K.accent).withAlphaComponent(0.26).setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: spot.stripe).fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        (u.open && !u.silent ? NSColor(K.accent).withAlphaComponent(0.55) : NSColor.white.withAlphaComponent(0.12)).setStroke()
        path.lineWidth = 1; path.stroke()
    }
}

/// the one rack view; whichever SwiftUI drawer is on the screen carries it
final class RackHost: NSView {
    static let shared = RackHost(frame: .zero)
    let scroll = ThickScroll(.rack)
    private let doc = FlippedView()
    private(set) var cards: [UUID: RackCard] = [:]
    private weak var strip: Strip?
    private var wanted: UUID?                              // the card to bring into view once it has its size
    private var total: CGFloat = 0
    override var isFlipped: Bool { true }
    override init(frame f: NSRect) {
        super.init(frame: f)
        doc.autoresizesSubviews = false; scroll.documentView = doc; addSubview(scroll)
        NotificationCenter.default.addObserver(forName: .skinChanged, object: nil, queue: .main) { [weak self] _ in DispatchQueue.main.async { self?.cards.values.forEach { $0.needsDisplay = true }; self?.scroll.verticalScroller?.needsDisplay = true } }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func setFrameSize(_ s: NSSize) { let o = frame.size; super.setFrameSize(s); if o != s { lay() } }

    func sync(_ s: Strip?) {
        let m = Mixer.shared
        let alive = Set(m.rackStrips.flatMap { $0.fx.map(\.id) + $0.removed.map(\.unit.id) })
        for (id, c) in cards where !alive.contains(id) { c.drop(); c.removeFromSuperview(); cards[id] = nil }
        if strip !== s { strip = s; scroll.contentView.scroll(to: .zero) }
        let now = s?.fx ?? [], ids = Set(now.map(\.id))
        for (id, c) in cards where !ids.contains(id) && c.superview != nil { c.removeFromSuperview() }
        for (k, u) in now.enumerated() {
            let c = cards[u.id] ?? RackCard(s!, u)
            cards[u.id] = c
            if c.info.n != k + 1 { c.info.n = k + 1 }
            if c.info.count != now.count { c.info.count = now.count }
            if c.superview !== doc { doc.addSubview(c) }
            c.away(u.floating)
            if u.open && !u.floating && c.window != nil { if u.vc == nil { m.loadView(u) } else { c.attach() } }
        }
        lay()
    }
    func lay() {
        scroll.frame = bounds
        guard bounds.width > 60, let s = strip else { total = 0; scroll.barOn = false; doc.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height); return }
        let mine = s.fx.reversed().compactMap { cards[$0.id] }      // v84: as in the strip (RackView): the signal from the bottom up, s.fx[0] the lowest
        let p = RackMath.place(mine.map(\.item), width: bounds.width, view: bounds.height)
        total = p.total
        scroll.barOn = p.vbar
        doc.frame = NSRect(x: 0, y: 0, width: p.vbar ? bounds.width - Split.bar : bounds.width, height: max(p.total, bounds.height))
        for (c, q) in zip(mine, p.spots) { c.put(q, width: p.width) }
        scroll.settle()
        if let w = wanted, let c = cards[w], c.superview === doc {
            let y = RackMath.reveal(c.spot, at: scroll.contentView.bounds.minY, view: scroll.contentView.bounds.height, total: p.total)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y.rounded())); scroll.settle()
            if !(c.u.open && c.guest == nil) { wanted = nil }      // still opening: once more when it has its size
        }
    }
    func show(_ u: FXUnit) { wanted = u.id }
    /// the plugin's interface has arrived (or the open state changed)
    func refresh() { sync(strip) }
    /// is this view part of the rack (a plugin, a stripe, the bar)?
    func owns(_ v: NSView?) -> Bool { v?.isDescendant(of: self) ?? false }
}

struct RackView2: NSViewRepresentable {
    let strip: Strip
    let ids: [UUID]                                         // only so SwiftUI updates this view when the chain changes
    /// the shared rack sits in a carrier of its own, so a drawer that goes away never takes the rack out of the new one
    func makeNSView(context: Context) -> NSView { let v = FlippedView(); v.autoresizesSubviews = true; return v }
    func updateNSView(_ v: NSView, context: Context) {
        let h = RackHost.shared
        if h.superview !== v { h.removeFromSuperview(); h.frame = v.bounds; h.autoresizingMask = [.width, .height]; v.addSubview(h) }
        h.sync(strip)
    }
}

extension Mixer {
    /// v69: a new interface from the factory the unit names (kAudioUnitProperty_CocoaUI). requestViewController gives one only the first
    /// time: asked again after the first was let go it answers nil, for Waves, FabFilter, Gullfoss and soothe3 alike (measured 26.12.2026).
    static func factoryView(_ unit: AudioUnit) -> NSViewController? {
        var size: UInt32 = 0
        guard AudioUnitGetPropertyInfo(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, &size, nil) == noErr, size >= UInt32(MemoryLayout<AudioUnitCocoaViewInfo>.size) else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioUnitCocoaViewInfo>.alignment); defer { raw.deallocate() }
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_CocoaUI, kAudioUnitScope_Global, 0, raw, &size) == noErr else { return nil }
        let info = raw.load(as: AudioUnitCocoaViewInfo.self)             // both come to us with a retain of their own; one class is all we use
        let url = info.mCocoaAUViewBundleLocation.takeRetainedValue() as URL, name = info.mCocoaAUViewClass.takeRetainedValue() as String
        guard let b = Bundle(url: url), b.load(), let k = b.classNamed(name) as? NSObject.Type else { return nil }
        let f = k.init(), make = NSSelectorFromString("uiViewForAudioUnit:withSize:")          // AUCocoaUIBase, which not every plug-in declares
        guard f.responds(to: make), let imp = f.method(for: make) else { return nil }
        typealias Make = @convention(c) (NSObject, Selector, AudioUnit, NSSize) -> Unmanaged<NSView>?
        guard let v = unsafeBitCast(imp, to: Make.self)(f, make, unit, .zero)?.takeUnretainedValue() else { return nil }
        let c = NSViewController(); c.view = v; return c
    }
    /// the plugin's own view, a fresh one for each opening (PluginGuest.retire)
    func loadView(_ u: FXUnit) {
        guard u.vc == nil, !u.loading else { return }
        u.loading = true
        makeView(u, tries: 0)
    }
    /// v70: never two interfaces of one plug-in at a time. The old one lives until its turn of the run loop has ended; a new one made before that
    /// shares what the old one then tears down, and soothe3 took the whole app with it (signal 11, v69).
    private func makeView(_ u: FXUnit, tries: Int) {
        if u.old != nil, tries < 200 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { self.makeView(u, tries: tries + 1) }; return }
        guard !u.gone else { u.loading = false; return }
        if u.old != nil { NSLog("AAM: the old interface of %@ is still held after 2 s", u.name) }
        let own = Self.factoryView(u.unit); u.fresh = own != nil
        func ask(_ got: @escaping (NSViewController?) -> Void) { if let own { got(own) } else { u.au.requestViewController(completionHandler: got) } }
        ask { vc in
            DispatchQueue.main.async {
                guard !u.gone else { return }
                let c: NSViewController = vc ?? NSHostingController(rootView: Text("\(u.name) has no window of its own.").foregroundStyle(K.dim).padding(30))
                _ = c.view
                var sz = c.view.frame.size
                if sz.width < 50 || sz.height < 50 { sz = c.preferredContentSize }
                if sz.width < 50 || sz.height < 50 { sz = vc == nil ? c.view.fittingSize : CGSize(width: 480, height: 300) }
                if c.view.frame.size != sz { c.view.setFrameSize(sz) }
                u.viewSize = sz; u.vc = c; u.loading = false
                // the very first time there is no divider yet: give the plugin the width it needs, if the window has it
                if !u.floating, SplitStore.shared.wish <= 0, let w = Shell.shared.window?.contentView?.bounds.width {
                    SplitStore.shared.set(Split.mixer(wish: max(1, w - Split.handle - sz.width - 2 * RackMath.edge - 2 * Drawer.margin), window: w), keep: true)
                }
                PluginWindows.shared.arrived(u)
                RackHost.shared.refresh()
            }
        }
    }
    func toggleOpen(_ s: Strip, _ u: FXUnit) {
        u.open.toggle(); saveRack(s)
        if u.open { RackHost.shared.show(u) }
        RackHost.shared.refresh()
    }
    /// a chip in a strip, the API: that app's rack, that plugin open and in view. The others stay as they are.
    func openEffect(_ s: Strip, _ u: FXUnit) {
        u.open = true; RackHost.shared.show(u); saveRack(s)
        showRack(s); RackHost.shared.refresh()
    }
    func showRack(_ s: Strip) {
        panelStrip = s; UserDefaults.standard.set(s.id, forKey: "panelStrip"); drawerOpen = true
        if !Shell.shared.shown { Shell.shared.showWindow() }
    }
}
