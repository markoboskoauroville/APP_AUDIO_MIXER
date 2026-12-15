// Processing.swift (v46): "Close other audio processing" opens a window that lists what else processes sound, to pick from.
// Marko, 15.12.2026: "Close other processing button. It should open the new window listing all other audio processing and I
// can select which one I'm killing, or if there is nothing it can say nothing."
// Listed: the per-app sound processors this mixer knows (SoundSource, Audio Hijack, Loopback, eqMac, Background Music) that
// are running, the router daemon arkaudiod they leave behind, and the Voice Engine's own duck when it is on. Nothing is closed
// until he ticks it and presses Close selected. POST /takeover still closes all, as before.
import SwiftUI
import AppKit

struct Rival: Identifiable, Hashable {
    enum Kind: Hashable { case app(pid_t), daemon(String), duck }
    let id: String; let name: String; let detail: String; let kind: Kind
}

extension Mixer {
    /// what else is processing sound right now
    func rivalsNow() -> [Rival] {
        var out: [Rival] = []
        for a in NSWorkspace.shared.runningApplications {
            if let n = Self.rivals[a.bundleIdentifier ?? ""] { out.append(Rival(id: "app.\(a.processIdentifier)", name: n, detail: "app, pid \(a.processIdentifier)", kind: .app(a.processIdentifier))) }
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep"); p.arguments = ["-x", "arkaudiod"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit(); if p.terminationStatus == 0 {
            out.append(Rival(id: "daemon.arkaudiod", name: "arkaudiod", detail: "the audio router left by Rogue Amoeba apps", kind: .daemon("arkaudiod"))) } }
        CFPreferencesAppSynchronize("community.auroville.voiceengine" as CFString)
        let duck = (CFPreferencesCopyAppValue("duckOthers" as CFString, "community.auroville.voiceengine" as CFString) as? Bool) ?? true
        if duck { out.append(Rival(id: "duck.voiceengine", name: "Voice Engine's own duck", detail: "it lowers other apps itself; this mixer can do it instead", kind: .duck)) }
        return out
    }
    /// close only these
    @discardableResult func close(_ list: [Rival]) -> [String] {
        var did: [String] = []
        for r in list {
            switch r.kind {
            case .app(let pid):
                if let a = NSRunningApplication(processIdentifier: pid) {
                    a.terminate(); did.append("quit " + r.name)
                    DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if !a.isTerminated { a.forceTerminate() } }
                }
            case .daemon(let name):
                let k = Process(); k.executableURL = URL(fileURLWithPath: "/usr/bin/killall"); k.arguments = [name]; try? k.run(); did.append("stopped " + name)
            case .duck:
                CFPreferencesSetAppValue("duckOthers" as CFString, kCFBooleanFalse, "community.auroville.voiceengine" as CFString)
                CFPreferencesAppSynchronize("community.auroville.voiceengine" as CFString); did.append("Voice Engine: its own duck off")
            }
        }
        return did
    }
}

struct ProcessingView: View {
    @ObservedObject var m = Mixer.shared
    @State private var list: [Rival] = []
    @State private var picked: Set<String> = []
    @State private var done: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("OTHER AUDIO PROCESSING").font(.system(size: 14, weight: .semibold, design: .rounded)).tracking(0.5).foregroundStyle(K.accent)
            if list.isEmpty {
                Text(done.isEmpty ? "Nothing. No other app is processing the sound; this mixer alone controls the output." : "Nothing left. " + done.joined(separator: ", ") + ".")
                    .font(.system(size: 13)).foregroundStyle(K.ink).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(list) { r in
                    Toggle(isOn: Binding(get: { picked.contains(r.id) }, set: { if $0 { picked.insert(r.id) } else { picked.remove(r.id) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.name).font(.system(size: 13, weight: .semibold))
                            Text(r.detail).font(.system(size: 11)).foregroundStyle(K.dim)
                        }
                    }.toggleStyle(.checkbox)
                }
                if !done.isEmpty { Text(done.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(K.dim) }
            }
            Spacer(minLength: 0)
            HStack {
                Button("Refresh") { reload() }
                Spacer()
                if !list.isEmpty {
                    Button(picked.count == list.count ? "Select none" : "Select all") { picked = picked.count == list.count ? [] : Set(list.map(\.id)) }
                    Button("Close selected (\(picked.count))") {
                        done = m.close(list.filter { picked.contains($0.id) })
                        picked = []
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { reload() }
                    }.keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
                } else {
                    Button("Close") { ProcessingWindow.shared.close() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(18).frame(minWidth: 380, minHeight: 200)
        .foregroundStyle(K.ink).tint(K.accent).preferredColorScheme(.dark).background(K.stripFill)
        .onAppear { reload() }
    }
    private func reload() { list = m.rivalsNow(); picked = picked.intersection(Set(list.map(\.id))) }
}

final class ProcessingWindow {
    static let shared = ProcessingWindow()
    private var window: NSWindow?
    func show() {
        if let w = window { w.contentView = NSHostingView(rootView: ProcessingView()); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 260), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = "Other audio processing"; w.isReleasedWhenClosed = false; w.level = .floating
        w.identifier = NSUserInterfaceItemIdentifier("aam.processing")
        w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true        // one title only: the view draws its own
        w.contentView = NSHostingView(rootView: ProcessingView()); w.center()
        window = w; w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func close() { window?.orderOut(nil) }
}
