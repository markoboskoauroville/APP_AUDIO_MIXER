// Chooser.swift (v58): the one place where a plug-in is chosen, opened by the empty slot of a strip (MASTER too) and by the big + of the
// plugin side. Marko, 24.12.2026: "when I am also choosing the plugin, there should be a search box and then I just type the name.
// And then I get the list of plugins which match that pattern of characters."
// v81, Marko, 27.12.2026: "I need to have folders per provider of the plugin manufacturer, and the search engine is activated only when I
// type a search term". With an empty box there is one closed folder per maker; a typed character gives the flat list of matches instead
// (PluginFolders.lines, app/Logic.swift). The cursor is in the box at once, the arrows move the mark, Enter opens the marked folder or
// adds the marked plug-in, Esc clears the box (the folders are back) and then closes.
import AVFoundation
import Combine
import SwiftUI
import AppKit

extension Mixer {
    static let fxItems = fxList.map { PluginSearch.Item(name: $0.name, maker: $0.manufacturerName) }
}

final class ChooserModel: ObservableObject {
    static weak var live: ChooserModel?                 // the one on the screen, for GET /ui
    static let asked = PassthroughSubject<Strip, Never>()   // v81: POST /chooser asks the empty slot of this strip to open it
    static let patchWork = "Blue Cat PatchWork (rack)"
    let strip: Strip
    let add: (AVAudioUnitComponent) -> Void, close: () -> Void
    @Published private(set) var typed = ""
    @Published private(set) var open: String?           // the maker whose folder is open, one at a time
    @Published private(set) var lines: [PluginFolders.Line] = []
    @Published private(set) var mark: Int?              // nil with an empty box, so an Enter by accident does nothing
    private var done = false
    init(_ s: Strip, add: @escaping (AVAudioUnitComponent) -> Void, close: @escaping () -> Void) {
        strip = s; self.add = add; self.close = close; put("")
    }
    var searching: Bool { !PluginSearch.words(typed).isEmpty }
    private func fill() { lines = PluginFolders.lines(Mixer.fxItems, typed: typed, open: open, first: Mixer.patchWork != nil) }
    func put(_ t: String) {
        typed = t; fill()
        mark = searching && !lines.isEmpty ? 0 : nil
    }
    /// open a maker's folder, or close it when it is the open one
    func toggle(_ maker: String) {
        open = open == maker ? nil : maker; fill()
        mark = lines.firstIndex(of: .folder(maker))     // the arrows go on from here
    }
    func move(_ d: Int) {
        guard !lines.isEmpty else { return }
        mark = mark.map { max(0, min(lines.count - 1, $0 + d)) } ?? (d > 0 ? 0 : lines.count - 1)
    }
    func enter() { if let k = mark { choose(k) } }
    func choose(_ k: Int) {
        guard !done, lines.indices.contains(k) else { return }
        let c: AVAudioUnitComponent
        switch lines[k] {
        case .folder(let maker): toggle(maker); return
        case .first: guard let p = Mixer.patchWork else { return }; c = p
        case .plugin(let i): c = Mixer.fxList[i]
        }
        done = true; close(); add(c)
    }
    func escape() { if typed.isEmpty { close() } else { put("") } }
    func title(_ l: PluginFolders.Line) -> String {
        switch l {
        case .first: return ChooserModel.patchWork
        case .folder(let maker): return maker.isEmpty ? "No maker" : maker
        case .plugin(let i): return Mixer.fxItems[i].name
        }
    }
    /// v81: folders (with the open one's plug-ins) or rows (the matches of what is typed), never both
    var json: [String: Any] {
        let folders: [[String: Any]] = lines.compactMap { l in
            guard case .folder(let maker) = l else { return nil }
            let own = PluginFolders.plugins(of: maker, in: Mixer.fxItems)
            return ["maker": maker, "count": own.count, "open": maker == open, "plugins": maker == open ? own.map { Mixer.fxItems[$0].name } : []]
        }
        return ["app": strip.name, "typed": typed, "shows": searching ? "matches" : "folders", "folders": folders, "rows": searching ? lines.map(title) : [],
                "first": lines.first == .first ? ChooserModel.patchWork : "", "marked": mark.map { title(lines[$0]) } ?? "", "says": lines.isEmpty ? PluginSearch.nothing : ""]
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
            if m.lines.isEmpty {
                Text(PluginSearch.nothing).font(.system(size: 13)).foregroundStyle(K.dim).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding(.top, 12)
            } else {
                ScrollViewReader { r in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(m.lines.enumerated()), id: \.element) { k, l in line(k, l) }
                        }
                    }
                    .onChange(of: m.mark) { _, k in if let k, m.lines.indices.contains(k) { r.scrollTo(m.lines[k]) } }
                    .onChange(of: m.typed) { _, _ in if let l = m.lines.first { r.scrollTo(l, anchor: .top) } }
                }
            }
        }
        .padding(10).frame(width: PluginChooser.width, height: PluginChooser.height)
        .background(K.bg).foregroundStyle(K.ink).preferredColorScheme(.dark)
        .onAppear { ChooserModel.live = m }
        .onDisappear { if ChooserModel.live === m { ChooserModel.live = nil } }
    }
    @ViewBuilder private func line(_ k: Int, _ l: PluginFolders.Line) -> some View {
        if case .folder(let maker) = l {
            FolderRow(title: m.title(l), count: PluginFolders.plugins(of: maker, in: Mixer.fxItems).count, open: m.open == maker, marked: m.mark == k) { m.choose(k) }
        } else {
            let maker: String = { if m.searching, case .plugin(let i) = l { return Mixer.fxItems[i].maker }; return "" }()
            ChooserRow(title: m.title(l), maker: maker, inset: m.searching || l == .first ? 8 : 28, marked: m.mark == k) { m.choose(k) }
        }
    }
}

/// the ground and frame of every line of the chooser: the marked one, and the one under the pointer
private extension View {
    func chooserLine(_ marked: Bool, _ hot: Bool) -> some View {
        frame(maxWidth: .infinity, alignment: .leading).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 5).fill(marked ? K.accent.opacity(0.35) : Color.white.opacity(hot ? 0.12 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(marked ? K.accent : .clear, lineWidth: 1))
            .contentShape(Rectangle())
    }
}
/// a plug-in: under its folder, or a match with its maker at the right
private struct ChooserRow: View {
    let title: String, maker: String, inset: CGFloat, marked: Bool, action: () -> Void
    @State private var hot = false
    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle).foregroundStyle(K.ink).layoutPriority(1)
                Spacer(minLength: 0)
                Text(maker).font(.system(size: 11)).lineLimit(1).foregroundStyle(K.dim)
            }.padding(.leading, inset).padding(.trailing, 8).chooserLine(marked, hot)
        }.buttonStyle(.plain).onHover { hot = $0 }.help("Add \(title)").accessibilityLabel(title)
    }
}
/// v81: a maker's folder: the arrow turns down when it is open, the number of its plug-ins stands at the right
private struct FolderRow: View {
    let title: String, count: Int, open: Bool, marked: Bool, toggle: () -> Void
    @State private var hot = false
    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Image(systemName: open ? "chevron.down" : "chevron.right")).font(.system(size: 10, weight: .bold)).foregroundStyle(K.accent).frame(width: 12)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.tail).foregroundStyle(K.ink)
                Spacer(minLength: 0)
                Text("\(count)").font(.system(size: 11)).monospacedDigit().foregroundStyle(K.dim)
            }.padding(.horizontal, 8).chooserLine(marked, hot)
        }.buttonStyle(.plain).onHover { hot = $0 }.help(open ? "Close \(title)" : "Show the plug-ins of \(title)")
            .accessibilityLabel(title).accessibilityValue(open ? "open" : "closed").accessibilityIdentifier("chooser-folder")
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
                if !Bench.apart { w.makeKey() }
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
