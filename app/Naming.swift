// Naming.swift (v63, AAM-N1): what a sounding process WITHOUT an app is called. Marko, 25.12.2026: "Call this Python process
// voice engine." A strip never reads a bare interpreter or a pid: the voice engine reads Voice Engine, macOS's sound server
// System Sounds, a script its file name, anything else its executable's name.
import AppKit

enum Naming {
    typealias Named = (id: String, name: String, icon: NSImage?)
    private static var known: [pid_t: (path: String, named: Named)] = [:]      // the scan asks every second

    static func interpreter(_ exe: String) -> Bool {
        exe.range(of: "^(python|pypy|ruby|perl|node|bash|zsh|sh)[0-9.]*$", options: [.regularExpression, .caseInsensitive]) != nil
    }
    private static func path(_ pid: pid_t) -> String {      // also answers for another user's process, where proc_name does not
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, 4096) > 0 ? String(cString: buf) : ""
    }
    private static func args(_ pid: pid_t) -> [String] {
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0, size > 4 else { return [] }
        let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < size && buf[i] != 0 { i += 1 }            // the executable's path, then its padding
        while i < size && buf[i] == 0 { i += 1 }
        return buf[i..<size].split(separator: 0, omittingEmptySubsequences: false).prefix(argc).map { String(decoding: $0, as: UTF8.self) }
    }
    /// v66 (AAM-T1): a player started by a test of this repository says so in its arguments
    static func isTest(_ pid: pid_t) -> Bool { args(pid).contains("--aam-test") }
    /// the script an interpreter runs: its path, or the module after -m; nil for -c, stdin and a bare prompt
    private static func script(_ args: [String]) -> String? {
        var i = 1
        while i < args.count {
            let a = args[i]
            if a == "-m" { return i + 1 < args.count ? args[i + 1] : nil }
            if a == "-c" || a == "-e" || a == "-" { return nil }
            if a == "-W" || a == "-X" { i += 2; continue }
            if !a.hasPrefix("-") { return a }
            i += 1
        }
        return nil
    }
    private static func voiceIcon() -> NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "community.auroville.voiceengine").map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
    /// proc: proc_name of the process, "" when macOS does not tell it
    static func of(_ pid: pid_t, proc: String) -> Named {
        let p = path(pid)
        if let k = known[pid], k.path == p { return k.named }
        let exe = p.isEmpty ? proc : (p as NSString).lastPathComponent
        var n: Named = (proc.isEmpty ? exe : proc, exe, nil)
        if exe == "systemsoundserverd" {
            n = (exe, "System Sounds", nil)
        } else if interpreter(exe) {
            let s = script(args(pid)) ?? ""
            let file = (s as NSString).lastPathComponent
            if file == "voiced.py" && s.contains("MANTRA_VOICE/") {
                n = (n.id, "Voice Engine", voiceIcon())      // the id stays the interpreter's: his fader, rack and knob are saved under it
            } else if !file.isEmpty {
                n = (file, file, nil)
            } else {
                n.name = "Script"
            }
        }
        if n.id.isEmpty { n = ("unnamed", "Unnamed process", nil) }
        known[pid] = (p, n)
        return n
    }
}
