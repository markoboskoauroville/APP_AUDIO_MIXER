// Sidechain.swift (v56): which strip keys which plugin. The choice lives in the plugin (FXUnit.keyFrom, the source strip's id), is saved
// with its rack, and is wired here: KeyRing per source strip (KeyFeed.swift), KeyReader in the plugin's FXKey (Chain.swift).
// A source that is not there (its app has quit) = silence; the choice stays and comes alive when the app is back.
import AppKit
import AudioToolbox

extension Mixer {
    /// one ring per source strip id, kept while the app runs: an audio thread may hold it, and an app that comes back finds its listeners
    private static var rings: [String: KeyRing] = [:]
    private static var oldReaders: [KeyReader] = []          // like `graveyard`: the audio thread may still hold one

    /// main thread, after every scan, every rebuilt chain and every choice: who listens to whom, at which rates
    func syncKeys() {
        var heard = Set<String>()
        for s in rackStrips {
            for u in s.fx {
                func give(_ r: KeyReader?) { if let o = u.key.reader { Self.oldReaders.append(o) }; u.key.reader = r }
                guard u.key.able, !u.keyFrom.isEmpty, u.keyFrom != s.id else { if u.key.reader != nil { give(nil) }; continue }
                guard let from = strips.first(where: { $0.id == u.keyFrom }) else { continue }        // gone: its ring is dry = silence
                if u.keyName != from.name { u.keyName = from.name }
                let ring = Self.rings[from.id] ?? KeyRing()
                Self.rings[from.id] = ring; heard.insert(from.id)
                if let r = u.key.reader, r.ring === ring, r.inRate == from.rate, r.rate == u.rate { continue }
                give(KeyReader(ring: ring, inRate: from.rate, rate: u.rate))
            }
        }
        for s in strips { let k = heard.contains(s.id) ? Self.rings[s.id] : nil; if s.dsp.key !== k { s.dsp.key = k } }
    }
    /// the slot's menu and POST /fx do: sidechain. nil = no source
    func setSidechain(_ s: Strip, _ u: FXUnit, from: Strip?) {
        u.keyFrom = from?.id ?? ""; u.keyName = from?.name ?? ""
        syncKeys(); saveRack(s)
    }
    /// the strips a plugin on `s` may listen to: every app's but its own; MASTER is not one
    func keySources(_ s: Strip) -> [Strip] { strips.filter { $0.id != s.id } }
}

extension FXUnit {
    /// for GET /apps and GET /status (MASTER's rack)
    var keyJson: [String: Any] {
        let r = key.reader, from: Any = keyFrom.isEmpty ? NSNull() : keyName
        return ["asleep": asleep, "latency": input.late, "wake_ms": wakeMs.rounded(toPlaces: 1),      // v86
                "sidechain_able": key.able, "sidechain": from,
                "sidechain_peak": Double(key.peak),
                "sidechain_feed": ["pulls": key.pulls, "delay_frames": r?.delay ?? 0, "source_rate": Int(r?.inRate ?? 0), "rate": Int(r?.rate ?? 0),
                                   "underruns": r?.underruns ?? 0, "overruns": r?.overruns ?? 0, "dropped": r?.dropped ?? 0] as [String: Any]]
    }
}

/// the slot's right-click menu: SIDECHAIN, only for a plugin that has the input
final class KeyMenuItem: NSMenuItem {
    private let pick: () -> Void
    init(_ title: String, on: Bool, _ pick: @escaping () -> Void) {
        self.pick = pick
        super.init(title: title, action: #selector(KeyMenuItem.go), keyEquivalent: "")
        target = self; state = on ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc func go() { pick() }
    static func menu(_ s: Strip, _ u: FXUnit) -> NSMenuItem? {
        guard u.key.able else { return nil }
        let m = Mixer.shared, sub = NSMenu(), list = m.keySources(s)
        sub.addItem(KeyMenuItem("none", on: u.keyFrom.isEmpty) { m.setSidechain(s, u, from: nil) })
        sub.addItem(.separator())
        for f in list { sub.addItem(KeyMenuItem(f.name, on: u.keyFrom == f.id) { m.setSidechain(s, u, from: f) }) }
        if !u.keyFrom.isEmpty, !list.contains(where: { $0.id == u.keyFrom }) {       // chosen, but its app is not running now
            let gone = NSMenuItem(title: "\(u.keyName) (not running)", action: nil, keyEquivalent: ""); gone.state = .on; sub.addItem(gone)
        }
        let i = NSMenuItem(title: "SIDECHAIN", action: nil, keyEquivalent: ""); i.submenu = sub
        return i
    }
}
