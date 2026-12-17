// Drawer.swift: the right side. Mantra PatchWork = the rack of one app: which app, + to add, then the plugins one under another
// (RackHost.swift). Nothing opens around the screen. v50: the window's size and the divider are Marko's; the window only grows
// when a side could not be shown at all, and never shrinks by itself.
import SwiftUI
import AppKit

struct AddEffect: View {
    let s: Strip
    var body: some View {
        Menu {
            if let p = Mixer.patchWork { Button("Blue Cat PatchWork (rack)") { Mixer.shared.addEffect(s, p) }; Divider() }
            ForEach(Mixer.fxMakers, id: \.self) { mk in
                Menu(mk) { ForEach(Mixer.fxList.filter { $0.manufacturerName == mk }, id: \.self) { c in Button(c.name) { Mixer.shared.addEffect(s, c) } } }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundStyle(K.accent)
                .frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(maxWidth: .infinity)
        .background(K.well, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(K.line, lineWidth: 1))
        .pressHover().help("Add a plugin at the end of the chain").accessibilityLabel("Add a plugin").accessibilityIdentifier("plugin-add")
    }
}

struct RackSide: View {
    @ObservedObject var s: Strip
    var m: Mixer { Mixer.shared }
    var body: some View {
        VStack(spacing: 6) { AddEffect(s: s); RackView2(strip: s, ids: s.fx.map(\.id)) }
        .overlay(alignment: .bottom) {
            if let r = s.removed.last {
                HStack(spacing: 12) {
                    Text("\(r.unit.short) removed").lineLimit(1)
                    Button("Undo") { m.undoRemove(s) }.accessibilityIdentifier("plugin-undo")
                }
                .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 36)
                .background(K.strip, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(K.accent.opacity(0.6), lineWidth: 1)).padding(.bottom, 10)
            }
        }
    }
}

struct Drawer: View {
    static let margin: CGFloat = 6
    @ObservedObject var m = Mixer.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Mantra PatchWork").font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                Picker("", selection: Binding(get: { m.panelStrip?.id ?? "" }, set: { id in if let s = m.rackStrips.first(where: { $0.id == id }) { m.showRack(s) } })) {
                    if m.panelStrip == nil { Text("Choose an app").tag("") }
                    Text("MASTER").tag(Master.id)                       // v52: MASTER's rack, the same as an app's
                    ForEach(m.strips) { s in Text(s.name).tag(s.id) }
                }.labelsHidden().frame(maxWidth: 170)
                Spacer(minLength: 0)
                HeadIcon(symbol: "sidebar.right", tint: K.accent, help: "Close the panel", id: "drawer-close") { m.drawerOpen = false }
            }.frame(height: 30)
            if let s = m.panelStrip { RackSide(s: s) } else { Text("Choose an app above, or click an effect in a strip.").font(.system(size: 12)).foregroundStyle(K.dim); Spacer(minLength: 0) }
        }
        .padding(.horizontal, Drawer.margin).padding(.vertical, 6)
        .background(K.bg)
    }
}

extension Mixer {
    /// the two sides at their minimum must fit: the window grows to that, its top left corner stays, and that is all it ever does
    func makeRoom() {
        guard let w = Shell.shared.window else { return }
        w.contentMinSize = Shell.minContent
        let have = w.contentRect(forFrameRect: w.frame).width, need = Shell.minContent.width
        guard have < need - 0.5 else { return }
        let vis = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
        var f = w.frame
        f.size.width += need - have
        if f.maxX > vis.maxX { f.origin.x = max(vis.minX, vis.maxX - f.width) }
        w.setFrame(f, display: true); Shell.keepFrame(w)
    }
}
