// DrawnButtons.swift (v61): the buttons a window really draws, read from its accessibility tree, for GET /ui and tests/gear.
import AppKit

enum DrawnButtons {
    /// title, identifier and middle point (from the top left of the window's content) of every button in the window
    static func of(_ w: NSWindow?, press: String? = nil) -> [[String: Any]] {
        guard let w, let cv = w.contentView else { return [] }
        let area = w.convertToScreen(cv.convert(cv.bounds, to: nil))
        var out: [[String: Any]] = []
        // SwiftUI builds its accessibility tree only for somebody who asks as an assistive app does
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        func walk(_ e: Any, _ depth: Int) {
            guard depth < 40, let o = e as? NSObject else { return }
            func text(_ name: String) -> String {
                let s = NSSelectorFromString(name)
                return o.responds(to: s) ? (o.perform(s)?.takeUnretainedValue() as? String ?? "") : ""
            }
            func value(_ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
            // SwiftUI's nodes answer these without declaring the protocol, so they are asked one by one
            if text("accessibilityRole") == NSAccessibility.Role.button.rawValue, let f = (value("accessibilityFrame") as? NSValue)?.rectValue {
                let title = [text("accessibilityTitle"), text("accessibilityLabel")].first { !$0.isEmpty } ?? ""
                let id = text("accessibilityIdentifier")
                out.append(["title": title, "id": id, "x": Double(f.midX - area.minX), "y": Double(area.maxY - f.midY)])
                // the bench presses the button itself: a tap gesture does not take a posted click in an app that is not active
                if let p = press, p == id || p == title { _ = o.perform(NSSelectorFromString("accessibilityPerformPress")) }
            }
            for c in value("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
        }
        walk(cv, 0)
        return out
    }
    /// v73: the four choosers of the header, v74: DUCK DEPTH and SKIN too (id, value, middle point): a menu is no button in the tree
    static func menus(_ w: NSWindow?) -> [[String: Any]] {
        guard let w, let cv = w.contentView else { return [] }
        let area = w.convertToScreen(cv.convert(cv.bounds, to: nil)), ids = ["input.rate", "input", "output", "output.rate", "duck-depth", "skin"]
        var out: [String: [String: Any]] = [:]
        NSApp.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        func walk(_ e: Any, _ depth: Int) {
            guard depth < 40, let o = e as? NSObject else { return }
            func value(_ name: String) -> Any? { o.responds(to: NSSelectorFromString(name)) ? o.value(forKey: name) : nil }
            if let id = value("accessibilityIdentifier") as? String, ids.contains(id), out[id] == nil, let f = (value("accessibilityFrame") as? NSValue)?.rectValue {
                out[id] = ["id": id, "value": value("accessibilityValue") as? String ?? "", "x": Double(f.midX - area.minX), "y": Double(area.maxY - f.midY)]
            }
            for c in value("accessibilityChildren") as? [Any] ?? [] { walk(c, depth + 1) }
        }
        walk(cv, 0)
        return ids.compactMap { out[$0] }
    }
}
