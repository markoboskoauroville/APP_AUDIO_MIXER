// Drawer.swift: the right drawer. Mantra PatchWork = the rack of one app in a big view (slots in series: power, number,
// name, up, down, remove, + to add), and under it the window of the ONE plugin being worked on. Nothing opens around the screen.
import SwiftUI
import AppKit
import AVFoundation

struct PluginHost: NSViewControllerRepresentable {
    let vc: NSViewController
    func makeNSViewController(context: Context) -> NSViewController { vc }
    func updateNSViewController(_ c: NSViewController, context: Context) {}
}

struct SlotRow: View {
    @ObservedObject var s: Strip
    @ObservedObject var u: FXUnit
    @ObservedObject var m = Mixer.shared
    let n: Int
    var body: some View {
        HStack(spacing: 9) {
            Button { m.toggleBypass(s, u) } label: { Image(systemName: "power").foregroundStyle(u.bypass ? K.dim : Color.green) }.buttonStyle(.plain).help("On / bypass")
            Text("\(n)").font(.system(size: 11).monospacedDigit()).foregroundStyle(K.dim).frame(width: 16)
            Text(u.short).font(.system(size: 13, weight: .semibold)).foregroundStyle(u.bypass ? K.dim : .white).frame(maxWidth: .infinity, alignment: .leading)
            Button { m.moveEffect(s, u, by: -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.plain)
            Button { m.moveEffect(s, u, by: 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.plain)
            Button { m.removeEffect(s, u) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).help("Remove")
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(m.panelUnit === u ? Color.accentColor.opacity(0.35) : K.strip, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle()).onTapGesture { m.openEffect(s, u) }
    }
}

struct RackBig: View {
    @ObservedObject var s: Strip
    var body: some View {
        VStack(spacing: 3) {
            ForEach(Array(s.fx.enumerated()), id: \.element.id) { i, u in SlotRow(s: s, u: u, n: i + 1) }
            Menu {
                if let p = Mixer.patchWork { Button("Blue Cat PatchWork") { Mixer.shared.addEffect(s, p) }; Divider() }
                ForEach(Mixer.fxMakers, id: \.self) { mk in
                    Menu(mk) { ForEach(Mixer.fxList.filter { $0.manufacturerName == mk }, id: \.self) { c in Button(c.name) { Mixer.shared.addEffect(s, c) } } }
                }
            } label: { Text("+").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(height: 30).frame(maxWidth: .infinity)
            .background(K.well, in: RoundedRectangle(cornerRadius: 5))
        }
    }
}

struct Drawer: View {
    @ObservedObject var m = Mixer.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Mantra PatchWork").font(.system(size: 13, weight: .semibold))
                Picker("", selection: Binding(get: { m.panelStrip?.id ?? "" }, set: { id in if let s = m.strips.first(where: { $0.id == id }) { m.showRack(s) } })) {
                    ForEach(m.strips) { s in Text(s.name).tag(s.id) }
                }.labelsHidden().frame(width: 170)
                Spacer()
                Button { m.drawerOpen = false } label: { Image(systemName: "sidebar.right") }.buttonStyle(.plain).help("Close the panel")
            }
            if let s = m.panelStrip { RackBig(s: s) } else { Text("Choose an app above, or click an effect in a strip.").font(.system(size: 12)).foregroundStyle(K.dim) }
            if let u = m.panelUnit, let vc = u.vc {
                Divider()
                ScrollView([.horizontal, .vertical]) {
                    PluginHost(vc: vc).frame(width: u.viewSize.width, height: u.viewSize.height).id(u.id)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: max(420, min(1100, (m.panelUnit?.viewSize.width ?? 400) + 24)))
        .background(K.bg)
    }
}
