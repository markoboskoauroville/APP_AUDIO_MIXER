// Stand.swift (AAM-FR1): the "other app he works in" of tests/front: one small window on the MacBook's own display, in front.
//   Stand <log>        comes to the front, writes "<time> front" and "<time> lost" whenever that changes; ends with SIGTERM
//   Stand order        the windows on the screen from the front to the back: "<pid> <window number> <level>"
import AppKit

if CommandLine.arguments.last == "order" {
    for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
        print(w[kCGWindowOwnerPID as String] ?? 0, w[kCGWindowNumber as String] ?? 0, w[kCGWindowLayer as String] ?? 0)
    }
    exit(0)
}
let log = FileHandle(forWritingAtPath: CommandLine.arguments[1])!
func note(_ s: String) { log.write(Data("\(Date().timeIntervalSince1970) \(s)\n".utf8)) }
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let nc = NotificationCenter.default
let a = nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in note("front") }
let b = nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in note("lost") }
func builtin(_ s: NSScreen) -> Bool { (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false }
let home: NSScreen = NSScreen.screens.first(where: builtin) ?? NSScreen.main!
let w = NSWindow(contentRect: NSRect(x: home.visibleFrame.minX + 60, y: home.visibleFrame.minY + 60, width: 300, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
w.title = "AAM test: the app in front"
func come() { w.makeKeyAndOrderFront(app); app.activate(ignoringOtherApps: true) }
// "again" on the standard input: come to the front once more
FileHandle.standardInput.readabilityHandler = { h in
    let d = h.availableData
    if d.isEmpty { h.readabilityHandler = nil; return }
    DispatchQueue.main.async { come() }
}
DispatchQueue.main.async { come() }
app.run()
