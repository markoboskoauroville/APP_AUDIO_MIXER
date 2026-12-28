// Front.swift (v94, AAM-FR1): who may bring the mixer forward. A hand (icon, slot, menu, Dock) may; a route of the API never does: its window
// comes over the others, and the app he works in stays the front app, with the keyboard.
import AppKit

enum Front {
    /// a route of the API is being answered (main thread). What a route starts and what ends later takes this along with `during`
    private(set) static var route = false
    static func during<T>(_ asked: Bool, _ work: () -> T) -> T {
        let was = route; route = asked; defer { route = was }
        return work()
    }
    static func show(_ w: NSWindow, route: Bool = Front.route) {
        let small = w.isMiniaturized
        if small { w.deminiaturize(nil) }
        if route, !NSApp.isActive {
            guard small else { w.orderFrontRegardless(); return }
            var once: NSObjectProtocol?                    // ordered while it still grows out of the Dock, it lands behind the other app
            once = NotificationCenter.default.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: w, queue: .main) { [weak w] _ in
                if let once { NotificationCenter.default.removeObserver(once) }
                once = nil; w?.orderFrontRegardless()
            }
            return
        }
        w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
}
