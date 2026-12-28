// MidiList.swift (v98, AAM-MM4): the list of mappings, as Live's "MIDI Mappings" browser: on the left while map mode is on, with the columns
// Channel, Note/Control, Path, Name. Marko, 28.12.2026: "the same way as MIDI mapping is opening up in ... Ableton Live ... It has the same controls".
// A click chooses a row, Command adds or takes away one, Shift chooses up to it; Delete (key or button) removes the chosen ones; a click on a
// title sorts, a second one turns it round. Rows and a control are never chosen together, so Delete means one thing.
// v99 (AAM-MM5): Min and Max of a fader's mapping, typed: Enter or another click takes the number, Escape leaves it; a right click on the row
// has Invert Range and Delete Mapping. A button's row has neither number.
// v101 (AAM-MM7): a row without Min and Max gives their place to its Name, so "Duck depth" and a parameter's name are read whole.
// v102 (AAM-MM7b): a parameter's row has its Min and Max too, in its own unit; the list is wider, so its Name still stands beside them.
// Under the mixer stands the line that says what to do now. The header stays where it is: the MIDI button does not run away from the pointer.
import SwiftUI
import AppKit

enum MidiColumn: String, CaseIterable {
    case channel, control, path, name, min, max
    var title: String { self == .control ? "Note/Control" : rawValue.capitalized }
    var width: CGFloat? { self == .channel ? 60 : self == .control ? 92 : self == .path ? nil : self == .name ? 110 : 66 }
}

struct MidiList: View {
    static let width: CGFloat = 500
    @ObservedObject var mm = MidiMap.shared
    @ObservedObject var m = Mixer.shared                      // an app that comes or goes: its name
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("MIDI Mappings").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Button { mm.removeRows() } label: {
                    Text("Delete").font(.system(size: 11, weight: .semibold)).foregroundStyle(mm.rows.isEmpty ? K.dim : K.accent).padding(.horizontal, 6).frame(height: 22).contentShape(Rectangle())
                }.buttonStyle(.plain).pressHover().help(mm.rows.isEmpty ? "Choose one or more rows first" : "Remove the chosen mappings").accessibilityLabel("Delete the chosen mappings").accessibilityIdentifier("midi-delete")
            }.padding(.horizontal, 8).frame(height: 30)
            TakeoverChoice()                                        // v103
            KindChoice()                                            // v104
            HStack(spacing: 0) {
                ForEach(MidiColumn.allCases, id: \.self) { c in
                    Button { mm.sort(by: c) } label: {
                        HStack(spacing: 3) {
                            Text(c.title).lineLimit(1).fixedSize()
                            if mm.sortBy == c { Image(systemName: mm.sortUp ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)) }
                        }.font(.system(size: 11, weight: .semibold)).foregroundStyle(mm.sortBy == c ? K.ink : K.dim).midiCell(c).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Sort by \(c.title)").accessibilityLabel("Sort by \(c.title)").accessibilityIdentifier("midi-sort." + c.rawValue)
                }
            }.frame(height: 22).background(K.well)
            ScrollView(.vertical) {
                VStack(spacing: 1) {
                    ForEach(mm.order, id: \.self) { id in
                        if let k = mm.map[id] {
                            if let s = MidiMap.owner(id) { MidiRow(id: id, k: k, s: s) } else { MidiRowFace(id: id, k: k) }
                        }
                    }
                }
            }
        }.background(K.bg).overlay(alignment: .trailing) { Rectangle().fill(K.line).frame(width: 1).allowsHitTesting(false) }
    }
}
/// watches its strip: a plug-in that was moved or removed changes what stands in the row
private struct MidiRow: View {
    let id: String, k: MidiKey
    @ObservedObject var s: Strip
    var body: some View { MidiRowFace(id: id, k: k) }
}
private struct MidiRowFace: View {
    let id: String, k: MidiKey
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        let on = mm.rows.contains(id), path = MidiMap.path(id), what = MidiMap.title(id), r = mm.range(id), scale = mm.scale(id)
        HStack(spacing: 0) {
            Button { mm.clicked(id, NSApp.currentEvent?.modifierFlags ?? []) } label: {
                HStack(spacing: 0) {
                    Text(k.e16 ? "E16" : String(k.channel)).midiCell(.channel); Text(k.control).midiCell(.control); Text(path).midiCell(.path); Text(what).midiCell(.name, wide: r != nil ? 0 : 2 * (MidiColumn.min.width ?? 0))
                }.frame(height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).help("\(path), \(what). Delete removes it").accessibilityLabel("\(k.e16 ? "E16" : "Channel \(k.channel)"), \(k.control), \(path), \(what)").accessibilityIdentifier("midi-row." + id).accessibilityValue(on ? "chosen" : "")
            if let r, let scale {
                RangeField(value: r[0], scale: scale, ink: on ? .black : NSColor(K.ink), label: "Min of \(path), \(what)", id: "midi-min." + id) { mm.setRange(id, min: $0) }.midiCell(.min)
                RangeField(value: r[1], scale: scale, ink: on ? .black : NSColor(K.ink), label: "Max of \(path), \(what)", id: "midi-max." + id) { mm.setRange(id, max: $0) }.midiCell(.max)
            } else if let r {                                       // its plug-in is not there now: the numbers stay to be read
                Text(String(format: "%g", r[0])).midiCell(.min); Text(String(format: "%g", r[1])).midiCell(.max)
            }
        }.font(.system(size: 11, weight: .medium)).monospacedDigit().foregroundStyle(on ? Color.black : K.ink)
            .background(on ? midiOn : Color.white.opacity(0.04)).background(Mark(part: .row, id: id))
    }
}
/// a Min or Max in the list: a click chooses the whole number, typing replaces it
private struct RangeField: NSViewRepresentable {
    let value: Float, scale: RangeScale, ink: NSColor, label: String, id: String, put: (Float) -> Void
    final class Field: NSTextField {
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); currentEditor()?.selectAll(nil) }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RangeField
        init(_ p: RangeField) { parent = p }
        func controlTextDidEndEditing(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            if f.stringValue != parent.scale.text(parent.value), let v = parent.scale.read(f.stringValue) { parent.put(v); f.stringValue = parent.scale.text(v) }
            else { f.stringValue = parent.scale.text(parent.value) }
        }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.insertNewline(_:)): c.window?.makeFirstResponder(nil)
            case #selector(NSResponder.cancelOperation(_:)): textView.string = parent.scale.text(parent.value); (c as? NSTextField)?.stringValue = parent.scale.text(parent.value); c.window?.makeFirstResponder(nil)
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        f.cell?.usesSingleLineMode = true; f.cell?.isScrollable = true
        f.delegate = context.coordinator
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return f
    }
    func updateNSView(_ f: Field, context: Context) {
        context.coordinator.parent = self
        f.textColor = ink; f.toolTip = scale.fader ? "Type a level in dB (-inf = silence), then Enter" : "Type a number, \(scale.text(scale.lo)) ... \(scale.text(scale.hi)), then Enter"; f.setAccessibilityLabel(label); f.setAccessibilityIdentifier(id)
        if f.currentEditor() == nil { f.stringValue = scale.text(value) }
    }
}
private extension View {
    func midiCell(_ c: MidiColumn, wide: CGFloat = 0) -> some View {
        lineLimit(1).truncationMode(.tail).padding(.leading, 8).frame(width: c.width.map { $0 + wide }, alignment: .leading).frame(maxWidth: c.width == nil ? .infinity : nil, alignment: .leading)
    }
}
/// Live's line at the bottom of the window
struct MidiLine: View {
    @ObservedObject var mm = MidiMap.shared
    var body: some View {
        Text(mm.status).font(.system(size: 12)).foregroundStyle(K.ink).lineLimit(1).truncationMode(.tail)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: 24).background(K.well).help(mm.status).accessibilityIdentifier("midi-status")
    }
}

extension MidiMap {
    static func owner(_ id: String) -> Strip? { let s = strip(id), m = Mixer.shared; return s == Master.id ? m.masterRack : m.strips.first { $0.id == s } }
    /// as Live writes it: "1 Drum Kit | Mixer"; an app that is not there now is named by its id
    static func path(_ id: String) -> String {
        let (s, part) = parts(id), n = name(id), who = n.isEmpty ? "\(s) (not here)" : n
        if part.isEmpty || part == mute { return who + " | Mixer" }      // reset, duck, duckdepth too: "AAM | Mixer"
        if part == rack || part == place { return who + " | Rack" }
        if isParam(id), let x = shared.param(id) { return who + " | " + x.u.short }
        let i = plugin(part)?.n ?? 0, units = owner(id)?.fx ?? []
        return who + " | " + (units.indices.contains(i) ? units[i].short : "Plug-in \(i + 1)")
    }
    static func title(_ id: String) -> String {
        if id == reset { return "RESET" }
        if id == duck { return "Test duck" }
        if id == duckDepth { return "Duck depth" }
        let p = parts(id).part
        if let x = plugin(p), x.snapshot { return x.name ?? "Camera" }
        if let no = plugin(p)?.param { return shared.param(id)?.p.name ?? "Parameter \(no)" }
        return p.isEmpty ? "Volume" : p == mute ? "Mute" : p == rack ? "In/Out" : p == place ? "PRE/POST" : "Bypass"
    }
    /// the rows as they stand in the list
    var order: [String] {
        func key(_ id: String, _ k: MidiKey) -> [String] {
            let ch = String(format: "%02d", k.channel), no = (k.note ? "1" : "0") + String(format: "%03d", k.number), p = MidiMap.path(id).lowercased(), n = MidiMap.title(id)
            switch sortBy {
            case .channel: return [ch, no, p, n, id]
            case .control: return [no, ch, p, n, id]
            case .path: return [p, n, ch, no, id]
            case .name: return [n, p, ch, no, id]
            case .min, .max:                                         // a button has no number: it stands first
                let v = range(id).map { String(format: "%015.4f", Swift.max(0, Swift.min(9e8, Double($0[sortBy == .min ? 0 : 1]) + 1e6))) } ?? ""      // by the number, whatever its unit
                return [v, p, n, id]
            }
        }
        let l = map.map { ($0.key, key($0.key, $0.value)) }.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
        return sortUp ? l : l.reversed()
    }
    var status: String {
        guard mode else { return "" }
        if !rows.isEmpty { return rows.count == 1 ? "1 mapping chosen. Press Delete to remove it." : "\(rows.count) mappings chosen. Press Delete to remove them." }
        guard let id = selected else { return "Click a control or move one in a plug-in's window, then press a MIDI key or move a MIDI controller to make an assignment." }
        let who = "\(MidiMap.path(id)), \(MidiMap.title(id)): "
        return who + (MidiMap.isButton(id) ? "press a MIDI key or button to make an assignment." : "move a knob or fader of a MIDI controller to make an assignment.") + (map[id] == nil ? "" : " Delete removes the one it has.")
    }
}

extension MidiMap {
    /// the window grows only when the list would not fit, and goes back when it was not touched meanwhile
    func room(_ on: Bool) {
        guard let w = Shell.shared.window else { return }
        let was = w.frame
        Mixer.shared.makeRoom()
        if on { grown = w.frame == was ? nil : (was, w.frame); return }
        if let g = grown, w.frame == g.after, w.contentRect(forFrameRect: g.before).width >= Shell.minContent.width - 0.5 { w.setFrame(g.before, display: true); Shell.keepFrame(w) }
        grown = nil
    }
}
