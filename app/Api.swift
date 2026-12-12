// Api.swift: the Application Audio Mixer from outside. HTTP on 127.0.0.1:8855 (the next free one when taken; the port is
// written to ~/.mantra/appmixer_api.json). JSON in, JSON out. Python client: tools/appmixer.py.
import Foundation
import AppKit
import Network

final class Api {
    static let shared = Api()
    private var listener: NWListener?
    private(set) var port: UInt16 = 8855
    private let q = DispatchQueue(label: "appmixer.api")

    func start(_ p: UInt16 = 8855) {
        port = p
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!)
        guard let l = try? NWListener(using: params) else { if p < 8860 { start(p + 1) }; return }
        l.stateUpdateHandler = { [weak self] st in
            switch st {
            case .ready:
                let dir = NSString(string: "~/.mantra").expandingTildeInPath
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try? "{\"port\": \(p), \"pid\": \(ProcessInfo.processInfo.processIdentifier)}".write(toFile: dir + "/appmixer_api.json", atomically: true, encoding: .utf8)
            case .failed:
                l.cancel()
                if p < 8860 { self?.start(p + 1) }
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in self?.serve(c) }
        l.start(queue: q)
        listener = l
    }

    // MARK: HTTP

    private func serve(_ c: NWConnection) {
        c.start(queue: q)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ have: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, err in
            guard let self = self else { return }
            var buf = have
            if let d = data { buf.append(d) }
            if let r = self.parse(buf) {
                DispatchQueue.main.async {
                    let (code, ctype, body) = self.route(r)
                    var head = "HTTP/1.1 \(code) \(code == 200 ? "OK" : "Error")\r\nContent-Type: \(ctype)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                    head += ""
                    var out = Data(head.utf8); out.append(body)
                    c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
                }
            } else if err != nil || done || buf.count > (8 << 20) { c.cancel() }
            else { self.read(c, buf) }
        }
    }

    struct Req { var method: String; var path: String; var query: [String: String]; var headers: [String: String]; var body: [String: Any] }

    private func parse(_ d: Data) -> Req? {
        guard let split = d.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: d[..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ").map(String.init)
        guard first.count >= 2 else { return nil }
        var h: [String: String] = [:]
        for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let need = Int(h["content-length"] ?? "0") ?? 0
        let body = d[split.upperBound...]
        if body.count < need { return nil }
        var obj: [String: Any] = [:]
        if need > 0, let j = try? JSONSerialization.jsonObject(with: body.prefix(need)) as? [String: Any] { obj = j }
        let comps = URLComponents(string: first[1])
        var qs: [String: String] = [:]
        for i in comps?.queryItems ?? [] { qs[i.name] = i.value ?? "" }
        return Req(method: first[0].uppercased(), path: comps?.path ?? first[1], query: qs, headers: h, body: obj)
    }

    private func json(_ o: Any, _ code: Int = 200) -> (Int, String, Data) {
        (code, "application/json", (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .prettyPrinted])) ?? Data("{}".utf8))
    }
    private func fail(_ m: String, _ code: Int = 400) -> (Int, String, Data) { json(["ok": false, "error": m], code) }

    // MARK: routes

    private func strip(_ s: Strip) -> [String: Any] {
        let m = Mixer.shared
        return ["id": s.id, "name": s.name, "db": Double(s.db), "mute": s.mute, "sounding": s.sounding, "ducked": m.ducked(s),
                "meter": [Double(s.meterL), Double(s.meterR)], "pids": s.pids.map { Int($0) }, "error": s.error,
                "fx": s.fx.map { ["name": $0.name, "bypass": $0.bypass] as [String: Any] },
                "out": s.outUID.isEmpty ? "default" : m.outName(s.outUID), "plays_to": m.outName(s.builtOut),
                "debug": ["tap": Int(s.tapID), "device": Int(s.aggID), "calls": s.dsp.calls, "in_bufs": s.dsp.inBufs, "in_bytes": s.dsp.inBytes, "out_bufs": s.dsp.outBufs, "out_bytes": s.dsp.outBytes, "raw_peak": Double(s.dsp.rawPeak), "gain": Double(s.dsp.cur), "objects": s.objects.map { Int($0) }, "out": s.builtOut] as [String: Any],
                "rack": ["ok": s.dsp.chain?.ok ?? 0, "bad": s.dsp.chain?.bad ?? 0, "last_error": Int(s.dsp.chain?.lastErr ?? 0), "peak_out": Double(s.dsp.chain?.peakOut ?? 0)] as [String: Any]]
    }
    private func route(_ r: Req) -> (Int, String, Data) {
        let m = Mixer.shared
        switch (r.method, r.path) {
        case ("GET", "/"):
            return json(["about": "Application Audio Mixer (Mantra) v\(VERSION). One fader per app that makes sound.",
                         "GET /apps": "every strip: name, db, mute, meter, ducked",
                         "POST /set": "{app, db?, mute?}  app = name, part of the name, or bundle id; db -60 (off) ... +6",
                         "POST /duck": "{db? (default the depth set in the app), except_pids?: [..], except?: [names], seconds? (default 90)}  every other app goes down",
                         "POST /unduck": "the apps come back",
                         "GET /effects": "every Audio Unit effect on this Mac",
                         "POST /fx": "{app, add?: effect name} or {app, index, do: open|bypass|remove}  the rack of one app",
                         "POST /takeover": "close all other audio processing (SoundSource and the like), this mixer alone controls the output",
                         "GET /status": "version, duck state, permission text, window {detached, top}",
                         "POST /window": "{detached?: bool, top?: bool}  the mixer in its own window or in the menu bar; TOP keeps the window above all"])
        case ("GET", "/apps"): return json(["apps": m.strips.map(strip)])
        case ("GET", "/status"):
            return json(["ok": true, "version": VERSION, "duck_db": Double(m.duckDb), "duck_depth": Double(m.duckDepth), "permission": m.permission, "conflict": m.conflict, "strips": m.strips.count,
                         "window": ["detached": Shell.shared.detached, "top": Shell.shared.onTop, "frame": Shell.shared.window.map { NSStringFromRect($0.frame) } ?? ""] as [String: Any]])
        case ("POST", "/window"):
            let sh = Shell.shared
            if let d = r.body["detached"] as? Bool { if d { sh.detach() } else { sh.attach(showPanel: false) } }
            if let t = r.body["top"] as? Bool { sh.setOnTop(t) }
            return json(["ok": true, "detached": sh.detached, "top": sh.onTop])
        case ("POST", "/set"):
            guard let q = r.body["app"] as? String, let s = m.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            m.set(s, db: (r.body["db"] as? NSNumber)?.floatValue, mute: r.body["mute"] as? Bool)
            if let o = r.body["out"] as? String {
                if o.isEmpty || o.lowercased() == "default" { m.setOut(s, uid: "") }
                else if let d = Outs.find(o, in: m.outs) { m.setOut(s, uid: d.uid) } else { return fail("no such output; GET /outputs lists them", 404) }
            }
            return json(["ok": true, "app": strip(s)])
        case ("GET", "/outputs"):
            m.refreshOuts()
            return json(["default": m.outName(m.defaultOut), "outputs": m.outs.map { ["name": $0.name, "uid": $0.uid, "default": $0.uid == m.defaultOut] as [String: Any] }])
        case ("POST", "/output"):
            m.refreshOuts()
            guard let q = r.body["device"] as? String, let d = Outs.find(q, in: m.outs) else { return fail("no such output; GET /outputs lists them", 404) }
            guard Outs.setDefault(d) else { return fail("the Mac refused that output", 500) }
            m.scan()
            return json(["ok": true, "default": d.name])
        case ("POST", "/duck"):
            let pids = (r.body["except_pids"] as? [NSNumber] ?? []).map { pid_t($0.int32Value) }
            m.duck(db: (r.body["db"] as? NSNumber)?.floatValue, exceptPids: pids, exceptNames: r.body["except"] as? [String] ?? [],
                   seconds: (r.body["seconds"] as? NSNumber)?.doubleValue ?? 90)
            return json(["ok": true, "duck_db": Double(m.duckDb), "ducked": m.strips.filter { m.ducked($0) }.map { $0.name }])
        case ("POST", "/unduck"): m.unduck(); return json(["ok": true, "duck_db": 0])
        case ("GET", "/effects"): return json(["effects": Mixer.fxList.map { ["name": $0.name, "maker": $0.manufacturerName] }])
        case ("POST", "/fx"):
            guard let q = r.body["app"] as? String, let s = m.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            if let a = r.body["add"] as? String {
                guard let c = Mixer.findEffect(a) else { return fail("no such effect; GET /effects lists them", 404) }
                m.addEffect(s, c)
            }
            let i = (r.body["index"] as? NSNumber)?.intValue ?? -1
            if let act = r.body["do"] as? String, i >= 0, i < s.fx.count {
                let u = s.fx[i]
                if act == "remove" { m.removeEffect(s, u) } else if act == "bypass" { m.toggleBypass(s, u) } else if act == "open" { m.openEffect(s, u) }
            }
            return json(["ok": true, "app": strip(s)])
        case ("POST", "/takeover"): return json(["ok": true, "did": m.takeOver()])
        default: return fail("unknown route; GET / lists them", 404)
        }
    }
}
