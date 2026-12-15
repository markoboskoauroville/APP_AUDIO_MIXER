// ThickBar.swift (v50): the thick, always visible scroller and the divider.
// Marko, 15.12.2026: "the scrolling if mixer is not fitting is too thin I want to have thick scroller for horizontal scrolling"
// and "give me the sizable between, line between mixer and UI for plugins."
import SwiftUI
import AppKit

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 15 pt, copper (the skin's accent), in its own lane so it covers nothing. Grab it, or click in the track: the knob's middle
/// goes there and stays in the hand. The wheel over it scrolls along it.
final class ThickScroller: NSScroller {
    private var grab: CGFloat?
    private var hot = false
    override class func scrollerWidth(for c: NSControl.ControlSize, scrollerStyle s: NSScroller.Style) -> CGFloat { Split.bar }
    override class var isCompatibleWithOverlayScrollers: Bool { false }        // never the thin fading one of the system
    private var upright: Bool { bounds.height >= bounds.width }
    private var track: NSRect { bounds.insetBy(dx: upright ? 1 : 2, dy: upright ? 2 : 1) }
    private var pane: NSScrollView? { superview as? NSScrollView }
    /// along the bar: whole length of the content, of the view, and where the view starts
    private var span: (all: CGFloat, view: CGFloat, at: CGFloat) {
        guard let s = pane, let d = s.documentView else { return (1, 1, 0) }
        let c = s.contentView.bounds
        return upright ? (d.frame.height, c.height, c.minY) : (d.frame.width, c.width, c.minX)
    }
    private var knob: (at: CGFloat, long: CGFloat) {
        let s = span, t = upright ? track.height : track.width
        return Bar.knob(track: t, part: s.view / max(1, s.all), value: s.all - s.view <= 0.5 ? 0 : s.at / (s.all - s.view))
    }
    override func draw(_ r: NSRect) {
        let t = track, k = knob
        NSColor(K.well).setFill(); NSBezierPath(roundedRect: t, xRadius: 5, yRadius: 5).fill()
        NSColor.white.withAlphaComponent(0.10).setStroke()
        let o = NSBezierPath(roundedRect: t.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5); o.lineWidth = 1; o.stroke()
        var b = upright ? NSRect(x: t.minX, y: t.minY + k.at, width: t.width, height: k.long) : NSRect(x: t.minX + k.at, y: t.minY, width: k.long, height: t.height)
        b = b.insetBy(dx: 2, dy: 2)
        NSColor(K.accent).withAlphaComponent(grab != nil ? 1 : (hot ? 0.92 : 0.74)).setFill()
        NSBezierPath(roundedRect: b, xRadius: 4, yRadius: 4).fill()
        NSColor.black.withAlphaComponent(0.35).setFill()                        // three grip lines in the middle
        for i in -1...1 {
            let c = CGFloat(i) * 4
            (upright ? NSRect(x: b.minX + 2, y: (b.midY + c).rounded(), width: b.width - 4, height: 1)
                     : NSRect(x: (b.midX + c).rounded(), y: b.minY + 2, width: 1, height: b.height - 4)).fill()
        }
    }
    private func along(_ e: NSEvent) -> CGFloat { let p = convert(e.locationInWindow, from: nil); return upright ? (isFlipped ? p.y : bounds.height - p.y) - track.minY : p.x - track.minX }
    private func go(_ v: CGFloat) {
        guard let s = pane else { return }
        let m = span, x = (v * max(0, m.all - m.view)).rounded()
        s.contentView.scroll(to: upright ? NSPoint(x: s.contentView.bounds.minX, y: x) : NSPoint(x: x, y: s.contentView.bounds.minY))
        s.reflectScrolledClipView(s.contentView); needsDisplay = true
    }
    // plain mouse events, no tracking loop of its own: meters, knobs and faders keep moving while the bar is held
    override func mouseDown(with e: NSEvent) {
        let p = along(e), k = knob
        grab = p >= k.at && p <= k.at + k.long ? p - k.at : k.long / 2
        mouseDragged(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let g = grab else { return }
        go(Bar.value(at: along(e), grab: g, track: upright ? track.height : track.width, long: knob.long))
    }
    override func mouseUp(with e: NSEvent) { grab = nil; needsDisplay = true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func scrollWheel(with e: NSEvent) {
        let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
        let m = span; guard m.all > m.view else { return }
        go(max(0, min(1, (m.at - d * (e.hasPreciseScrollingDeltas ? 1 : 30)) / (m.all - m.view))))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hot = false; needsDisplay = true }
}

/// a scroll view with the thick bar along ONE axis. Whoever lays it out says when the bar is needed (`barOn`).
final class ThickScroll: NSScrollView {
    enum Kind { case mixer, rack, plugin }
    let kind: Kind
    init(_ k: Kind) {
        kind = k; super.init(frame: .zero)
        drawsBackground = false; borderType = .noBorder; automaticallyAdjustsContentInsets = false
        contentView.drawsBackground = false
        verticalScrollElasticity = .none; horizontalScrollElasticity = .none
        if k == .rack { verticalScroller = ThickScroller() } else { horizontalScroller = ThickScroller() }
        autohidesScrollers = false; scrollerStyle = .legacy
    }
    required init?(coder: NSCoder) { fatalError() }
    override var scrollerStyle: NSScroller.Style { get { .legacy } set { super.scrollerStyle = .legacy } }
    var barOn: Bool {
        get { kind == .rack ? hasVerticalScroller : hasHorizontalScroller }
        set { if kind == .rack { if hasVerticalScroller != newValue { hasVerticalScroller = newValue } } else if hasHorizontalScroller != newValue { hasHorizontalScroller = newValue } }
    }
    /// after a change of size: never past the end, and the bar drawn again
    func settle() {
        tile()
        let c = contentView.constrainBoundsRect(contentView.bounds)
        if c.origin != contentView.bounds.origin { contentView.scroll(to: c.origin) }
        reflectScrolledClipView(contentView)
        (kind == .rack ? verticalScroller : horizontalScroller)?.needsDisplay = true
    }
    override func reflectScrolledClipView(_ c: NSClipView) {
        super.reflectScrolledClipView(c)
        (kind == .rack ? verticalScroller : horizontalScroller)?.needsDisplay = true
    }
    override func scrollWheel(with e: NSEvent) {
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        switch kind {
        case .rack: super.scrollWheel(with: e)
        case .plugin:
            // only what the plugin itself did not take arrives here: up and down belongs to the rack, sideways to this block
            if !barOn || abs(dy) >= abs(dx) { nextResponder?.scrollWheel(with: e) } else { super.scrollWheel(with: e) }
        case .mixer:
            if barOn, !e.hasPreciseScrollingDeltas, dx == 0, dy != 0 { horizontalScroller?.scrollWheel(with: e) }   // a plain mouse wheel goes sideways
            else if !barOn { nextResponder?.scrollWheel(with: e) } else { super.scrollWheel(with: e) }
        }
    }
}

/// the app strips, side by side, in the thick scroll view
struct StripsRow: View {
    @ObservedObject var m = Mixer.shared
    let each: CGFloat, height: CGFloat
    var body: some View {
        HStack(spacing: Split.stripGap) {
            ForEach(m.strips) { s in StripView(s: s, width: each) }
        }
        .padding(.vertical, 10).padding(.trailing, Split.stripTail)
        .frame(height: height)
        .background(Color.black.opacity(0.001).onTapGesture { Selection.shared.clear() })
        .foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark)
    }
}
struct MixScroll: NSViewRepresentable {
    let count: Int, each: CGFloat, over: Bool, height: CGFloat
    static weak var live: ThickScroll?
    func makeNSView(context: Context) -> ThickScroll {
        let s = ThickScroll(.mixer), h = NSHostingView(rootView: StripsRow(each: each, height: height))
        h.sizingOptions = []; h.safeAreaRegions = []
        s.documentView = h; MixScroll.live = s
        return s
    }
    func updateNSView(_ s: ThickScroll, context: Context) {
        guard let h = s.documentView as? NSHostingView<StripsRow> else { return }
        let inner = height - (over ? Split.bar : 0)
        h.rootView = StripsRow(each: each, height: inner)
        s.barOn = over
        h.setFrameSize(NSSize(width: Split.stripsWidth(count, each: each), height: inner))
        DispatchQueue.main.async { [weak s] in s?.settle() }
    }
}

/// where the divider stands: the mixer's width as Marko set it (0 = not set yet), kept between starts
final class SplitStore: ObservableObject {
    static let shared = SplitStore()
    @Published var wish: CGFloat = CGFloat(UserDefaults.standard.double(forKey: "mixerWidth"))
    func set(_ w: CGFloat, keep: Bool) { if wish != w { wish = w }; if keep { UserDefaults.standard.set(Double(w), forKey: "mixerWidth") } }
    /// double click: exactly all strips
    func fitStrips() { set(Split.allStrips(Mixer.shared.strips.count), keep: true) }
}

/// the line between the two sides: thin to look at, 11 pt to grab, copper under the pointer
struct SplitHandle: NSViewRepresentable {
    let mixer: CGFloat, window: CGFloat
    func makeNSView(context: Context) -> SplitHandleView { SplitHandleView() }
    func updateNSView(_ v: SplitHandleView, context: Context) { v.mixer = mixer; v.total = window; v.needsDisplay = true }
}
final class SplitHandleView: NSView {
    var mixer: CGFloat = 0, total: CGFloat = 0
    private var start: (x: CGFloat, w: CGFloat)?
    private var moved = false, hot = false
    override init(frame f: NSRect) {
        super.init(frame: f)
        toolTip = "Drag: more room for the mixer or for the plugins. Double click: all strips."
        setAccessibilityElement(true); setAccessibilityRole(.splitter); setAccessibilityLabel("Divider between mixer and plugins")
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func draw(_ r: NSRect) {
        let on = hot || start != nil, w: CGFloat = on ? 3 : 1
        (on ? NSColor(K.accent) : NSColor.white.withAlphaComponent(0.16)).setFill()
        NSRect(x: ((bounds.width - w) / 2).rounded(), y: 0, width: w, height: bounds.height).fill()
        // the grip: a small pill in the middle, so the line is seen to be movable
        let g = NSRect(x: (bounds.width - 5) / 2, y: (bounds.midY - 18).rounded(), width: 5, height: 36)
        (on ? NSColor(K.accent) : NSColor.white.withAlphaComponent(0.30)).setFill()
        NSBezierPath(roundedRect: g, xRadius: 2.5, yRadius: 2.5).fill()
    }
    override func mouseDown(with e: NSEvent) {
        if e.clickCount == 2 { start = nil; SplitStore.shared.fitStrips(); return }
        start = (e.locationInWindow.x, mixer); moved = false; needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = start else { return }
        if !moved && abs(e.locationInWindow.x - s.x) < 2 { return }
        moved = true
        SplitStore.shared.set(Split.mixer(wish: max(1, s.w + e.locationInWindow.x - s.x), window: total), keep: false)
    }
    override func mouseUp(with e: NSEvent) {
        if moved { SplitStore.shared.set(SplitStore.shared.wish, keep: true) }
        start = nil; moved = false; needsDisplay = true
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for a in trackingAreas where a.owner === self { removeTrackingArea(a) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) { hot = true; needsDisplay = true }
    override func mouseExited(with e: NSEvent) { hot = false; needsDisplay = true }
}
