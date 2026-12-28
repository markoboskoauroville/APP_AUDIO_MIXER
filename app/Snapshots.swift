// Snapshots.swift: pictures of a plugin's settings. v9 (Marko, 12.12.2026: "when each plugin is open, we are able to take the
// snapshot of plugin and then store it as a preset and then recall it later."), v50 (Marko, 15.12.2026: "there is no snapshot
// to be taken ... it should be kind of camera in front, this snapshot drop-down menu. Every camera picture is taken with
// snapshot 1, snapshot 2, snapshot 3 and I can rename each of them.").
// A snapshot is the plugin's whole state (AUAudioUnit.fullState), one file per name under
// ~/Library/Application Support/Application Audio Mixer/Presets/<plugin>/. It belongs to the plugin, so every app that uses the
// same plugin sees the same list.
import SwiftUI
import AppKit
import AudioToolbox

struct SnapUndo { let text: String; let back: () -> Void }

extension Mixer {
    static var presetRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(Bench.on ? "Application Audio Mixer BENCH/Presets" : "Application Audio Mixer/Presets")
    }
    func presetDir(_ u: FXUnit) -> URL {
        Mixer.presetRoot.appendingPathComponent(Snap.clean(u.short) + " \(u.desc.componentType)-\(u.desc.componentSubType)-\(u.desc.componentManufacturer)")
    }
    func presetFile(_ u: FXUnit, _ name: String) -> URL { presetDir(u).appendingPathComponent(Snap.clean(name) + ".plist") }
    func loadPresetNames(_ u: FXUnit) {
        let f = (try? FileManager.default.contentsOfDirectory(atPath: presetDir(u).path)) ?? []
        let n = Snap.sorted(f.filter { $0.hasSuffix(".plist") }.map { String($0.dropLast(6)) })
        if n != u.presetNames { u.presetNames = n }
    }
    /// the same plugin in other racks
    private func kin(_ u: FXUnit) -> [FXUnit] {
        rackStrips.flatMap { $0.fx }.filter { $0 === u || ($0.desc.componentType == u.desc.componentType && $0.desc.componentSubType == u.desc.componentSubType && $0.desc.componentManufacturer == u.desc.componentManufacturer) }
    }
    private func listChanged(_ u: FXUnit) { for x in kin(u) { loadPresetNames(x) }; loadPresetNames(u) }
    /// "<strip id>.fx.<n>.snapshot" of this plug-in
    func snapshotControl(_ u: FXUnit) -> String {
        for s in rackStrips { if let n = s.fx.firstIndex(where: { $0 === u }) { return s.id + MidiMap.fx + String(n) + MidiMap.snapshot } }
        return ""
    }
    private func keepRack(_ u: FXUnit) { if let s = rackStrips.first(where: { $0.fx.contains { $0 === u } }) { saveRack(s) } }

    private func write(_ u: FXUnit, _ name: String) -> Bool {
        guard let st = u.au.fullState, let d = try? PropertyListSerialization.data(fromPropertyList: st, format: .binary, options: 0) else { return false }
        try? FileManager.default.createDirectory(at: presetDir(u), withIntermediateDirectories: true)
        return (try? d.write(to: presetFile(u, name), options: .atomic)) != nil
    }
    private func current(_ u: FXUnit, _ name: String) { u.preset = name; watch(u, after: 0); keepRack(u) }

    /// the camera: the next free "Snapshot N", at once. Returns its name, nil when the plugin gave no settings.
    @discardableResult func takeSnapshot(_ u: FXUnit) -> String? {
        loadPresetNames(u)
        let n = Snap.nextName(u.presetNames)
        guard write(u, n) else { u.say("Not taken: this plugin gave no settings", bad: true); return nil }
        u.undo = nil; listChanged(u); current(u, n); u.say("\(n) taken"); return n
    }
    @discardableResult func recallPreset(_ u: FXUnit, _ name: String) -> Bool {
        guard let d = try? Data(contentsOf: presetFile(u, name)),
              let st = (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? [String: Any] else { u.say("Could not recall \(name)", bad: true); return false }
        u.au.fullState = st
        // a host tells a plugin's open window that every knob may have moved
        var p = AudioUnitParameter(mAudioUnit: u.unit, mParameterID: kAUParameterListener_AnyParameter, mScope: 0, mElement: 0)
        AUParameterListenerNotify(nil, nil, &p)
        u.preset = name; watch(u, after: 0.5); keepRack(u)
        return true
    }
    /// the present settings into an existing snapshot; the old ones can be brought back
    @discardableResult func updatePreset(_ u: FXUnit, _ name: String) -> Bool {
        let f = presetFile(u, name), old = try? Data(contentsOf: f)
        guard write(u, name) else { u.say("Not updated: this plugin gave no settings", bad: true); return false }
        current(u, name); u.say("\(name) updated")
        if let old { u.undo = SnapUndo(text: "\(name) updated") { [weak self, weak u] in try? old.write(to: f, options: .atomic); if let self, let u { self.watch(u, after: 0) } } }
        return true
    }
    func deletePreset(_ u: FXUnit, _ name: String) {
        let f = presetFile(u, name), dir = presetDir(u)
        guard let old = try? Data(contentsOf: f), (try? FileManager.default.removeItem(at: f)) != nil else { u.say("Could not delete \(name)", bad: true); return }
        let had = kin(u).filter { $0.preset == name }
        for x in had { x.preset = ""; x.changed = false; keepRack(x) }
        listChanged(u)
        u.undo = SnapUndo(text: "\(name) deleted") { [weak self, weak u] in
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: f.path) { try? old.write(to: f, options: .atomic) }
            guard let self, let u else { return }
            self.listChanged(u)
            for x in had where x.preset.isEmpty { x.preset = name; self.watch(x, after: 0); self.keepRack(x) }
        }
    }
    /// the Undo of the list: the last update or delete taken back; false = nothing to undo
    @discardableResult func undoSnapshot(_ u: FXUnit) -> Bool {
        guard let d = u.undo else { return false }
        d.back(); u.undo = nil; return true
    }
    /// nil = done (or nothing to do), else why not
    func renamePreset(_ u: FXUnit, _ old: String, _ new: String) -> String? {
        loadPresetNames(u)
        switch Snap.rename(old, to: new, have: u.presetNames) {
        case .same: return nil
        case .empty: return "A snapshot needs a name"
        case .taken(let t): return "\(t) exists already"
        case .ok(let n):
            // two steps: a disk that ignores case refuses "vocal" -> "Vocal" in one
            let a = presetFile(u, old), b = presetFile(u, n), t = presetDir(u).appendingPathComponent(".renaming")
            do { try? FileManager.default.removeItem(at: t); try FileManager.default.moveItem(at: a, to: t)
                do { try FileManager.default.moveItem(at: t, to: b) } catch { try? FileManager.default.moveItem(at: t, to: a); throw error }
            } catch { return "Could not rename" }
            for x in kin(u) where x.preset == old { x.preset = n; keepRack(x) }
            for x in kin(u) { let c = snapshotControl(x); MidiMap.shared.renamed(c + "." + old, c + "." + n) }
            u.undo = nil; listChanged(u); return nil
        }
    }

    // "changed since the snapshot": shown only for a plugin that, asked right after a picture or a recall, answers with exactly the
    // settings in the file. One that does not (it writes times or window sizes into its state) never gets the mark.
    private func fileState(_ u: FXUnit) -> NSDictionary? {
        guard !u.preset.isEmpty, let d = try? Data(contentsOf: presetFile(u, u.preset)), d.count < 200_000 else { return nil }
        return (try? PropertyListSerialization.propertyList(from: d, options: [], format: nil)) as? NSDictionary
    }
    func watch(_ u: FXUnit, after t: Double, trusted: Bool = false) {
        u.base = nil; u.changed = false
        let name = u.preset
        guard !name.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { [weak self, weak u] in
            guard let self, let u, u.preset == name, let f = self.fileState(u), let now = u.au.fullState else { return }
            if trusted || f.isEqual(to: now) { u.base = f; self.look(u) }
        }
    }
    func look(_ u: FXUnit) {
        guard let b = u.base, let now = u.au.fullState else { return }
        let c = !b.isEqual(to: now); if c != u.changed { u.changed = c }
    }
    /// twice a second is not needed: every 2 s, only for the rack on the screen
    func lookAtShown() {
        for u in (drawerOpen ? panelStrip?.fx ?? [] : []) + PluginWindows.shared.units where u.base != nil { look(u) }
    }
}

extension FXUnit {
    /// a short word in the stripe, gone by itself
    func say(_ t: String, bad: Bool = false) {
        note = t; noteBad = bad
        let k = UUID(); noteKey = k
        DispatchQueue.main.asyncAfter(deadline: .now() + (bad ? 4 : 1.8)) { [weak self] in if let self, self.noteKey == k { self.note = "" } }
    }
}

/// the camera and the list, side by side in a plugin's stripe
struct SnapControls: View {
    @ObservedObject var u: FXUnit
    @State private var open = false
    let at: String                                      // v100: the camera's MIDI control; worked out again when the card is, so a moved plug-in takes the right one
    init(u: FXUnit) { self.u = u; at = Mixer.shared.snapshotControl(u) }
    var body: some View {
        HStack(spacing: 4) {
            StripeIcon(symbol: u.note.isEmpty || u.noteBad ? "camera.fill" : "checkmark", tint: K.accent, size: 13, wide: 28, help: "Take a snapshot of the present settings") { Mixer.shared.takeSnapshot(u) }
                .accessibilityIdentifier("snapshot-take")
                .mappable(at, tag: "midi-snap.")
            Button { Mixer.shared.loadPresetNames(u); open.toggle() } label: {
                HStack(spacing: 6) {
                    Text(u.note.isEmpty ? (u.preset.isEmpty ? "Snapshots" : u.preset) : u.note).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(u.note.isEmpty ? (u.preset.isEmpty ? K.dim : K.ink) : (u.noteBad ? K.clipRed : K.accent))
                    if u.changed && u.note.isEmpty { Circle().fill(K.accent).frame(width: 6, height: 6) }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(K.dim)
                }
                .padding(.horizontal, 8).frame(height: 24).frame(minWidth: 128, maxWidth: .infinity)
                .background(K.well, in: RoundedRectangle(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).stroke(K.line, lineWidth: 1)).contentShape(Rectangle())
            }.buttonStyle(.plain).pressHover()
                .help(u.changed ? "\(u.preset), changed since. Open the list of snapshots." : "The snapshots of \(u.short): recall, rename, update, delete")
                .accessibilityIdentifier("snapshot-list")
                .popover(isPresented: $open, arrowEdge: .bottom) { SnapList(u: u, at: at) { open = false } }
        }
    }
}

struct SnapList: View {
    @ObservedObject var u: FXUnit
    let at: String
    let close: () -> Void
    @State private var editing: String?
    @State private var text = ""
    @State private var wrong = ""
    @FocusState private var typing: Bool
    var m: Mixer { Mixer.shared }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if u.presetNames.isEmpty && u.undo == nil {
                Text("No snapshot yet.\nThe camera takes one.").font(.system(size: 12)).foregroundStyle(K.dim).padding(8)
            }
            let rows = VStack(spacing: 2) { ForEach(u.presetNames, id: \.self) { n in row(n) } }
            if u.presetNames.count > 10 { ScrollView { rows }.frame(height: 320) } else { rows }
            if let d = u.undo {
                HStack { Text(d.text).lineLimit(1).foregroundStyle(K.dim); Spacer(); Button("Undo") { m.undoSnapshot(u) }.accessibilityIdentifier("snapshot-undo") }
                    .font(.system(size: 12)).padding(.horizontal, 8).padding(.top, 4)
            }
        }
        .padding(8).frame(width: 300).background(K.bg).foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark)
    }
    @ViewBuilder func row(_ n: String) -> some View {
        if editing == n {
            VStack(alignment: .leading, spacing: 3) {
                TextField("Name", text: $text).textFieldStyle(.roundedBorder).font(.system(size: 12)).focused($typing)
                    .onSubmit { wrong = m.renamePreset(u, n, text) ?? ""; if wrong.isEmpty { editing = nil } else { typing = true } }
                    .onExitCommand { editing = nil }
                    .onChange(of: text) { _, _ in wrong = "" }
                Text(wrong.isEmpty ? "Enter saves, Esc cancels" : wrong).font(.system(size: 11)).foregroundStyle(wrong.isEmpty ? K.dim : K.clipRed)
            }.padding(.horizontal, 4).padding(.vertical, 3)
        } else {
            HStack(spacing: 0) {
                Button { if m.recallPreset(u, n) { close() } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(K.accent).opacity(n == u.preset ? 1 : 0).frame(width: 14)
                        Text(n).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }.padding(.leading, 4).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().help("Recall \(n)")
                    .mappable(at + "." + n, tag: "midi-snap.")
                StripeIcon(symbol: "pencil", help: "Rename \(n)") { text = n; wrong = ""; editing = n; DispatchQueue.main.async { typing = true } }
                StripeIcon(symbol: "arrow.triangle.2.circlepath", help: "Put the present settings into \(n)") { m.updatePreset(u, n) }
                StripeIcon(symbol: "trash", help: "Delete \(n)") { m.deletePreset(u, n) }
            }
        }
    }
}
