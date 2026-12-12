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
                // v8: no scroll view around the plugin (its scroll bars did not work on a hosted plugin view): the plugin is shown
                // whole, at its own size, and the window grows to hold it (Mixer.fitWindow).
                PresetBar(u: u).id(u.id)
                PluginHost(vc: vc).frame(width: u.viewSize.width, height: u.viewSize.height).id(u.id)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: Mixer.drawerWidth(m.panelUnit))
        .background(K.bg)
    }
}

extension Mixer {
    static func drawerWidth(_ u: FXUnit?) -> CGFloat { max(420, (u?.viewSize.width ?? 400) + 24) }
    /// The window is as wide as the strips plus the drawer, and as tall as the open plugin needs; never larger than the screen.
    /// The top left corner stays where it is.
    func fitWindow() {
        guard let w = NSApp.windows.first(where: { $0.title == APP_NAME && $0.isVisible }) else { return }
        let screen = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
        var f = w.frame
        let mainW = max(560, CGFloat(strips.count) * 92 + 40)
        var nw = mainW, nh = f.height
        if drawerOpen {
            nw = mainW + 1 + Mixer.drawerWidth(panelUnit)
            let rows = CGFloat(panelStrip?.fx.count ?? 0)
            let need = 150 + rows * 37 + (panelUnit != nil ? (panelUnit!.viewSize.height + 24) : 0) + 30      // title bar, header, slots, plugin
            nh = max(520, need)
        } else { nh = max(520, min(f.height, 560)) }
        nw = min(nw, screen.width); nh = min(nh, screen.height)
        let top = f.maxY
        f.size = NSSize(width: nw, height: nh)
        f.origin.y = top - nh
        if f.maxX > screen.maxX { f.origin.x = screen.maxX - nw }
        if f.minY < screen.minY { f.origin.y = screen.minY }
        if f.minX < screen.minX { f.origin.x = screen.minX }
        w.setFrame(f, display: true, animate: true)
    }
}

// v9: snapshots. Marko, 12.12.2026: "when each plugin is open, we are able to take the snapshot of plugin and then store it
// as a preset and then recall it later." A snapshot is the plugin's whole state (AUAudioUnit.fullState), kept as one file per
// name under ~/Library/Application Support/Application Audio Mixer/Presets/<plugin>/. Save, recall, overwrite, rename, delete.
extension Mixer {
    static var presetRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Application Audio Mixer/Presets")
    }
    static func clean(_ n: String) -> String {
        String(n.trimmingCharacters(in: .whitespacesAndNewlines).map { "/:\\".contains($0) ? "-" : $0 }.prefix(60))
    }
    func presetDir(_ u: FXUnit) -> URL {
        Mixer.presetRoot.appendingPathComponent(Mixer.clean(u.short) + " \(u.desc.componentType)-\(u.desc.componentSubType)-\(u.desc.componentManufacturer)")
    }
    func presetFile(_ u: FXUnit, _ name: String) -> URL { presetDir(u).appendingPathComponent(Mixer.clean(name) + ".plist") }
    func loadPresetNames(_ u: FXUnit) {
        let f = (try? FileManager.default.contentsOfDirectory(atPath: presetDir(u).path)) ?? []
        u.presetNames = f.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
    @discardableResult func savePreset(_ u: FXUnit, _ name: String) -> Bool {
        let n = Mixer.clean(name)
        guard !n.isEmpty, let st = u.au.fullState,
              let d = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0) else { return false }
        try? FileManager.default.createDirectory(at: presetDir(u), withIntermediateDirectories: true)
        guard (try? d.write(to: presetFile(u, n), options: .atomic)) != nil else { return false }
        u.preset = n; loadPresetNames(u); return true
    }
    @discardableResult func recallPreset(_ u: FXUnit, _ name: String) -> Bool {
        guard let d = try? Data(contentsOf: presetFile(u, name)),
              let st = (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any] else { return false }
        u.au.fullState = st
        u.preset = name
        saveAllRacks()
        return true
    }
    func deletePreset(_ u: FXUnit, _ name: String) {
        try? FileManager.default.removeItem(at: presetFile(u, name))
        if u.preset == name { u.preset = "" }
        loadPresetNames(u)
    }
    func renamePreset(_ u: FXUnit, _ old: String, _ new: String) {
        let n = Mixer.clean(new)
        guard !n.isEmpty, n != old, !FileManager.default.fileExists(atPath: presetFile(u, n).path) else { return }
        try? FileManager.default.moveItem(at: presetFile(u, old), to: presetFile(u, n))
        if u.preset == old { u.preset = n }
        loadPresetNames(u)
    }
}

struct PresetBar: View {
    @ObservedObject var u: FXUnit
    @State private var name = ""
    @State private var note = ""
    var m: Mixer { Mixer.shared }
    var body: some View {
        HStack(spacing: 6) {
            Menu {
                if u.presetNames.isEmpty { Text("No snapshot saved yet") }
                ForEach(u.presetNames, id: \.self) { n in Button((n == u.preset ? "✓ " : "") + n) { note = m.recallPreset(u, n) ? "" : "could not recall"; name = n } }
            } label: { Text(u.preset.isEmpty ? "Snapshots" : u.preset).lineLimit(1) }
            .frame(width: 150).help("Recall a saved snapshot of this plugin")
            TextField("Snapshot name", text: $name).textFieldStyle(.roundedBorder).frame(minWidth: 110)
                .onSubmit { save() }
            Button("Save") { save() }.disabled(Mixer.clean(name).isEmpty).help("Save the plugin as it is now under this name (same name: overwritten)")
            Button("Rename") { m.renamePreset(u, u.preset, name) }.disabled(u.preset.isEmpty || Mixer.clean(name).isEmpty || Mixer.clean(name) == u.preset).help("Give the recalled snapshot the name in the field")
            Button("Delete") { m.deletePreset(u, u.preset); name = "" }.disabled(u.preset.isEmpty).help("Delete the recalled snapshot")
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(.orange) }
        }
        .font(.system(size: 12)).frame(height: 26)
        .onAppear { m.loadPresetNames(u); name = u.preset }
    }
    func save() { note = m.savePreset(u, name) ? "" : "could not save" }
}
