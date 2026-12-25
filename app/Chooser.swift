// Chooser.swift (v58): the one place where a plug-in is chosen, opened by the empty slot of a strip (MASTER too) and by the big + of the
// plugin side. Marko, 24.12.2026: "when I am also choosing the plugin, there should be a search box and then I just type the name.
// And then I get the list of plugins which match that pattern of characters."
// The cursor is in the box at once. Every character narrows the list (PluginSearch.match, app/Logic.swift), the arrows move the
// mark, Enter adds the marked one, Esc clears the box and then closes. An empty box shows every plug-in, by maker, as the menu did.
import AVFoundation
import SwiftUI
import AppKit

extension Mixer {
    static let fxItems = fxList.map { PluginSearch.Item(name: $0.name, maker: $0.manufacturerName) }
    /// the plug-ins of this Mac that fit the typed characters
    static func effects(matching typed: String) -> [AVAudioUnitComponent] { PluginSearch.match(fxItems, typed).map { fxList[$0] } }
}

final class ChooserModel: ObservableObject {
    static weak var live: ChooserModel?                 // the one on the screen, for GET /ui
    struct Row { let title: String, maker: String, c: AVAudioUnitComponent }
    let strip: Strip
    let add: (AVAudioUnitComponent) -> Void, close: () -> Void
    @Published private(set) var typed = ""
    @Published private(set) var rows: [Row] = []
    @Published private(set) var mark: Int?              // nil with an empty box, so an Enter by accident adds nothing
    private var done = false
    init(_ s: Strip, add: @escaping (AVAudioUnitComponent) -> Void, close: @escaping () -> Void) {
        strip = s; self.add = add; self.close = close; put("")
    }
    func put(_ t: String) {
        typed = t
        let empty = PluginSearch.words(t).isEmpty
        rows = Mixer.effects(matching: t).map { Row(title: $0.name, maker: $0.manufacturerName, c: $0) }
        if empty, let p = Mixer.patchWork { rows.insert(Row(title: "Blue Cat PatchWork (rack)", maker: "", c: p), at: 0) }
        mark = empty || rows.isEmpty ? nil : 0
    }
    func move(_ d: Int) {
        guard !rows.isEmpty else { return }
        mark = mark.map { max(0, min(rows.count - 1, $0 + d)) } ?? (d > 0 ? 0 : rows.count - 1)
    }
    func enter() { if let k = mark { choose(k) } }
    func choose(_ k: Int) {
        guard !done, rows.indices.contains(k) else { return }
        done = true; let c = rows[k].c
        close(); add(c)
    }
    func escape() { if typed.isEmpty { close() } else { put("") } }
    var json: [String: Any] {
        ["app": strip.name, "typed": typed, "rows": rows.map(\.title), "marked": mark.map { rows[$0].title } ?? "", "says": rows.isEmpty ? PluginSearch.nothing : ""]
    }
}

struct PluginChooser: View {
    static let width: CGFloat = 300, height: CGFloat = 400
    @StateObject private var m: ChooserModel
    init(strip: Strip, add: @escaping (AVAudioUnitComponent) -> Void, close: @escaping () -> Void) {
        _m = StateObject(wrappedValue: ChooserModel(strip, add: add, close: close))
    }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(K.dim)
                ChooserField(m: m).frame(height: 20)
            }
            .padding(.horizontal, 8).frame(height: 32)
            .background(K.well, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).stroke(K.accent.opacity(0.7), lineWidth: 1))
            if m.rows.isEmpty {
                Text(PluginSearch.nothing).font(.system(size: 13)).foregroundStyle(K.dim).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 12)
            } else {
                ScrollViewReader { r in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(m.rows.indices, id: \.self) { k in
                                if m.rows.indices.contains(k) {
                                    VStack(alignment: .leading, spacing: 0) {
                                        if !m.rows[k].maker.isEmpty, k == 0 || m.rows[k - 1].maker != m.rows[k].maker {
                                            Text(m.rows[k].maker).font(.system(size: 11, weight: .semibold)).foregroundStyle(K.dim).padding(.leading, 8).padding(.top, k == 0 ? 0 : 8).padding(.bottom, 2)
                                        }
                                        ChooserRow(title: m.rows[k].title, marked: m.mark == k) { m.choose(k) }
                                    }.id(k)
                                }
                            }
                        }
                    }
                    .onChange(of: m.mark) { _, k in if let k { r.scrollTo(k) } }
                    .onChange(of: m.typed) { _, _ in r.scrollTo(0, anchor: .top) }
                }
            }
        }
        .padding(10).frame(width: PluginChooser.width, height: PluginChooser.height)
        .background(K.bg).foregroundStyle(K.ink).preferredColorScheme(.dark)
        .onAppear { ChooserModel.live = m }
        .onDisappear { if ChooserModel.live === m { ChooserModel.live = nil } }
    }
}

private struct ChooserRow: View {
    let title: String, marked: Bool, action: () -> Void
    @State private var hot = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(K.ink)
                .padding(.horizontal, 8).frame(maxWidth: .infinity, alignment: .leading).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(marked ? K.accent.opacity(0.35) : Color.white.opacity(hot ? 0.12 : 0)))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(marked ? K.accent : .clear, lineWidth: 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hot = $0 }.help("Add \(title)").accessibilityLabel(title)
    }
}

/// AppKit's field, so the arrows, Enter and Esc are caught before the field moves its caret (from STAR_LAUNCHER, Sources/UI.swift)
private struct ChooserField: NSViewRepresentable {
    @ObservedObject var m: ChooserModel
    func makeCoordinator() -> Coordinator { Coordinator(m) }
    func makeNSView(context: Context) -> FirstField {
        let f = FirstField()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = .systemFont(ofSize: 14); f.textColor = NSColor(K.ink)
        f.placeholderAttributedString = NSAttributedString(string: "Type a plug-in's name", attributes: [.foregroundColor: NSColor(K.dim), .font: NSFont.systemFont(ofSize: 14)])
        f.cell?.usesSingleLineMode = true; f.cell?.isScrollable = true
        f.delegate = context.coordinator
        f.setAccessibilityIdentifier("plugin-search"); f.setAccessibilityLabel("Search plug-ins")
        return f
    }
    func updateNSView(_ f: FirstField, context: Context) { if f.stringValue != m.typed { f.stringValue = m.typed } }
    final class FirstField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in              // the popover is on the screen by then: the cursor goes into the box
                guard let self, let w = self.window else { return }
                if !Bench.on { w.makeKey() }
                w.makeFirstResponder(self)
            }
        }
    }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let m: ChooserModel
        init(_ m: ChooserModel) { self.m = m }
        func controlTextDidChange(_ n: Notification) { if let f = n.object as? NSTextField { m.put(f.stringValue) } }
        func control(_ c: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            if textView.hasMarkedText() { return false }           // a letter is still being composed: the keys belong to it
            switch sel {
            case #selector(NSResponder.moveUp(_:)): m.move(-1)
            case #selector(NSResponder.moveDown(_:)): m.move(1)
            case #selector(NSResponder.insertNewline(_:)): m.enter()
            case #selector(NSResponder.cancelOperation(_:)): m.escape()
            default: return false
            }
            return true
        }
    }
}
