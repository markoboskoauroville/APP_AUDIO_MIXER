// Push.swift (v57): the mixer TELLS its remotes, they never ask. Marko, 24.12.2026: "volume meters from Mac must drive remote volume
// meters ... Please do the system same as CQ12T mixer. Whatever is happening in the mixer, also in remote control is happening."
// The CQ-12T pushes its meters about 25 times a second and every parameter change as it happens. Here both go over ONE WebSocket,
// GET /ws on the API's own port, because the remote is also a web page (no UDP, no OSC there). Text frames, one JSON object each:
//   {"t":"state", v, strips:[strip], master:{}, outputs:[{uid,name}], default, duck_db}   at connect, and when strips or devices come, go or move
//   {"t":"strip", "strip":{...}}    one strip changed (fader, mute, output, plugin, colour, name ...), whole strip
//   {"t":"master","master":{...}}   MASTER changed
//   {"t":"m","s":{id:[L,R]},"m":[L,R]}   meters, every turn of the meter clock (25 a second), 0...1 = -60...0 dB
// Changes are found by comparing with what was last sent, on the same clock (so within 40 ms), whoever made them: the window, the E16,
// the API, another remote, a glide. No place in the app can forget to tell. Nothing is computed while nobody listens.
// The socket only listens: a remote changes things with the POST routes, as before.
import Foundation
import Network
import CryptoKit

final class Push {
    static let shared = Push()
    private final class Client {
        let c: NWConnection; var waiting = 0; var buf = Data()
        init(_ c: NWConnection) { self.c = c }
    }
    private var clients: [ObjectIdentifier: Client] = [:] {      // main thread only, as everything here except listen()
        didSet {                                                 // while a remote listens macOS may not slow the meter clock down (App Nap: the mixer is mostly behind other windows)
            if !clients.isEmpty, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "a remote shows the meters") }
            else if clients.isEmpty, let a = awake { ProcessInfo.processInfo.endActivity(a); awake = nil }
        }
    }
    private var awake: NSObjectProtocol?
    private var sentStrips: [String: Data] = [:], sentOrder: [String] = [], sentMaster = Data(), sentRest = Data()
    private(set) var meterFrames = 0, dropped = 0
    var json: [String: Any] { ["clients": clients.count, "meter_frames": meterFrames, "meter_frames_dropped": dropped] }

    /// the handshake's answer (RFC 6455)
    static func accept(_ key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
    }
    /// a page of another site open in a browser on this Mac may not listen: its Origin is not the address it asks
    static func ownPage(_ h: [String: String]) -> Bool {
        guard let o = h["origin"] else { return true }
        return o == "http://" + (h["host"] ?? "")
    }

    func add(_ c: NWConnection, key: String) {
        let cl = Client(c), id = ObjectIdentifier(c)
        c.stateUpdateHandler = { [weak self] st in
            switch st { case .failed, .cancelled: DispatchQueue.main.async { self?.clients[id] = nil }; default: break }
        }
        c.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(Push.accept(key))\r\n\r\n".utf8), completion: .contentProcessed { _ in })
        if clients.isEmpty { look() }                            // nobody listened: what was last sent is old
        clients[id] = cl
        send(cl, stateData(), meter: false)
        listen(cl)
    }

    /// what a client says: ping, close, or nothing we need. On the API's queue.
    private func listen(_ cl: Client) {
        cl.c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] d, _, done, err in
            guard let self else { return }
            if let d { cl.buf.append(d) }
            while let (op, body, used) = Push.frame(cl.buf) {
                cl.buf = Data(cl.buf.dropFirst(used))
                if op == 9 { cl.c.send(content: Push.wrap(body, op: 10), completion: .contentProcessed { _ in }) }
                if op == 8 { cl.c.send(content: Push.wrap(Data(body.prefix(2)), op: 8), completion: .contentProcessed { _ in cl.c.cancel() }); return }
            }
            if done || err != nil || cl.buf.count > 1 << 16 { cl.c.cancel(); return }
            self.listen(cl)
        }
    }
    /// one whole frame at the head of `d`: (opcode, unmasked body, bytes used); nil = not all here yet
    static func frame(_ d: Data) -> (UInt8, Data, Int)? {
        let b = [UInt8](d)
        guard b.count >= 2 else { return nil }
        var n = Int(b[1] & 0x7F), at = 2
        if n == 126 { guard b.count >= 4 else { return nil }; n = Int(b[2]) << 8 | Int(b[3]); at = 4 }
        else if n == 127 { guard b.count >= 10 else { return nil }; n = b[6..<10].reduce(0) { $0 << 8 | Int($1) }; at = 10 }
        var mask: [UInt8] = []
        if b[1] & 0x80 != 0 { guard b.count >= at + 4 else { return nil }; mask = Array(b[at..<at + 4]); at += 4 }
        guard b.count >= at + n else { return nil }
        var body = Array(b[at..<at + n])
        if !mask.isEmpty { for i in body.indices { body[i] ^= mask[i & 3] } }
        return (b[0] & 0x0F, Data(body), at + n)
    }
    static func wrap(_ body: Data, op: UInt8 = 1) -> Data {
        var h = Data([0x80 | op])
        if body.count < 126 { h.append(UInt8(body.count)) }
        else if body.count < 65536 { h.append(contentsOf: [126, UInt8(body.count >> 8), UInt8(body.count & 0xFF)]) }
        else { h.append(127); for k in (0..<8).reversed() { h.append(UInt8((body.count >> (8 * k)) & 0xFF)) } }
        return h + body
    }

    /// a client that does not keep up loses meter frames, never a change; one that takes nothing at all is let go
    private func send(_ cl: Client, _ body: Data, meter: Bool) {
        if meter, cl.waiting >= 3 { dropped += 1; return }
        if cl.waiting > 200 { cl.c.cancel(); return }
        cl.waiting += 1
        cl.c.send(content: Push.wrap(body), completion: .contentProcessed { e in
            DispatchQueue.main.async { cl.waiting -= 1 }
            if e != nil { cl.c.cancel() }
        })
    }
    private func all(_ body: Data, meter: Bool = false) { for cl in clients.values { send(cl, body, meter: meter) } }

    // MARK: what is told
    private static func data(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8) }
    private static func r2(_ x: Float) -> NSDecimalNumber { NSDecimalNumber(string: String(format: "%.2f", x)) }      // 0.33, not 0.33000001311302185
    private static func fx(_ s: Strip) -> [[String: Any]] {
        s.fx.map { ["name": $0.name, "bypass": $0.bypass, "snapshot": $0.preset, "sidechain": $0.keyFrom.isEmpty ? "" : $0.keyName] }
    }
    private func strip(_ s: Strip) -> [String: Any] {
        let m = Mixer.shared
        return ["id": s.id, "name": s.name, "db": Push.r2(s.db), "mute": s.mute, "recording": s.recording, "sounding": s.sounding, "ducked": m.ducked(s), "error": s.problem,
                "out": s.outUID.isEmpty ? "default" : m.outName(s.outUID), "out_uid": s.outUID, "colour": m.rgb7(s.id), "rack_bypass": s.rackOff, "rack_fader": s.rackPost ? "post" : "pre", "fx": Push.fx(s)]
    }
    private func master() -> [String: Any] {
        let ms = Master.shared
        return ["db": Push.r2(ms.dbValue()), "mute": ms.mute, "settable": ms.settable, "can_mute": ms.canMute, "device": ms.device,
                "colour": Mixer.shared.rgb7(Master.id), "rack_bypass": Mixer.shared.masterRack.rackOff, "rack_fader": Mixer.shared.masterRack.rackPost ? "post" : "pre", "fx": Push.fx(Mixer.shared.masterRack)]
    }
    private func rest() -> [String: Any] {
        let m = Mixer.shared
        return ["v": VERSION, "duck_db": Push.r2(m.duckDb), "latency": Latency.shared.mode.rawValue, "input": ["uid": Inputs.shared.def, "name": Inputs.shared.name(Inputs.shared.def), "rate": Int(Inputs.shared.rate)] as [String: Any], "default": m.defaultOut, "outputs": m.outs.map { ["uid": $0.uid, "name": $0.name] }]
    }
    private func stateData() -> Data {
        var o = rest(); o["t"] = "state"; o["strips"] = Mixer.shared.strips.map(strip); o["master"] = master()
        return Push.data(o)
    }
    /// remembers how everything is now; returns the strips that differ from what was last sent
    @discardableResult private func look() -> (whole: Bool, strips: [[String: Any]], master: [String: Any]?) {
        let m = Mixer.shared, order = m.strips.map(\.id), rd = Push.data(rest()), mo = master(), md = Push.data(mo)
        let whole = order != sentOrder || rd != sentRest
        var moved: [[String: Any]] = [], now: [String: Data] = [:]
        for s in m.strips { let o = strip(s), d = Push.data(o); now[s.id] = d; if sentStrips[s.id] != d { moved.append(o) } }
        let mm = md != sentMaster
        sentStrips = now; sentOrder = order; sentRest = rd; sentMaster = md
        return (whole, moved, mm ? mo : nil)
    }
    /// called by the meter clock (Engine.swift, 25 a second, main thread)
    func turn() {
        guard !clients.isEmpty else { return }
        let l = look()
        if l.whole { all(stateData()) } else {
            for s in l.strips { all(Push.data(["t": "strip", "strip": s])) }
            if let o = l.master { all(Push.data(["t": "master", "master": o])) }
        }
        var s: [String: Any] = [:]
        for x in Mixer.shared.strips { s[x.id] = [Push.r2(x.meterL), Push.r2(x.meterR)] }
        meterFrames += 1
        all(Push.data(["t": "m", "s": s, "m": [Push.r2(Master.shared.meterL), Push.r2(Master.shared.meterR)]]), meter: true)
    }
}
