// Api.swift: the Application Audio Mixer from outside. HTTP on 127.0.0.1:8855 (the next free one when taken; the port is
// written to ~/.mantra/appmixer_api.json). JSON in, JSON out. Python client: tools/appmixer.py.
import Foundation
import AppKit
import Network
import QuartzCore

final class Api {
    static let shared = Api()
    private var listener: NWListener?
    private(set) var port: UInt16 = 8855
    private let q = DispatchQueue(label: "appmixer.api")

    func start(_ p: UInt16 = 8855) {
        port = p
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true          // v57: a meter frame leaves at once
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!)
        guard let l = try? NWListener(using: params) else { if p < 8860 { start(p + 1) }; return }
        l.stateUpdateHandler = { [weak self] st in
            switch st {
            case .ready:
                if Bench.on { break }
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
                if r.method == "GET", r.path == "/ws", r.headers["upgrade"]?.lowercased() == "websocket", let key = r.headers["sec-websocket-key"], Push.ownPage(r.headers) {
                    DispatchQueue.main.async { Push.shared.add(c, key: key) }      // v57: from here on the mixer talks (Push.swift)
                    return
                }
                DispatchQueue.main.async {
                    let (code, ctype, body) = Front.during(!r.path.hasPrefix("/bench/")) { self.route(r) }      // v94: a bench call is a hand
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

    func json(_ o: Any, _ code: Int = 200) -> (Int, String, Data) {
        (code, "application/json", (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .prettyPrinted])) ?? Data("{}".utf8))
    }
    func fail(_ m: String, _ code: Int = 400) -> (Int, String, Data) { json(["ok": false, "error": m], code) }

    // MARK: routes

    private func strip(_ s: Strip) -> [String: Any] {
        let m = Mixer.shared
        return ["id": s.id, "name": s.name, "db": Double(s.db), "mute": s.mute, "recording": s.recording, "record_error": s.recordError, "hidden": m.hidden.contains(s.id), "sounding": s.sounding, "ducked": m.ducked(s), "icon": s.icon != nil,
                "meter": [Double(s.meterL), Double(s.meterR)], "pids": s.pids.map { Int($0) }, "error": s.problem, "tap_error": s.error, "fx_error": s.fxError,
                "fx": s.fx.map { (["name": $0.name, "bypass": $0.bypass, "open": $0.open, "window": $0.floating, "snapshot": $0.preset, "changed": $0.changed, "snapshots": $0.presetNames, "snapshot_undo": $0.undo?.text ?? ""] as [String: Any]).merging($0.keyJson) { a, _ in a } },
                "colour": m.rgb7(s.id), "colour_custom": m.custom(s.id), "rack_bypass": s.rackOff, "rack_fader": s.rackPost ? "post" : "pre",
                "out": s.outUID.isEmpty ? "default" : m.outName(s.outUID), "plays_to": m.outName(s.builtOut),
                "rates": ["plays_into": m.outName(m.inDevice(s)), "in": Int(s.inRate), "out": Int(s.outRate), "text": s.rateText, "converting": s.converting, "delay_ms": s.delayMs.rounded(toPlaces: 1), "underruns": s.underruns, "overruns": s.bridge?.overruns ?? 0, "ratio_ppm": (s.bridge?.adjPPM ?? 0).rounded(toPlaces: 1), "ratio_refused": s.bridge?.ratioRefused ?? false, "ring_fill": s.bridge?.fill ?? 0, "remembered_in": RateStore.channel(s.id).map { Int($0) } ?? 0] as [String: Any],
                "debug": ["tap": Int(s.tapID), "device": Int(s.aggID), "calls": s.dsp.calls, "in_bufs": s.dsp.inBufs, "in_skip": s.dsp.inSkip, "in_bytes": s.dsp.inBytes, "out_bufs": s.dsp.outBufs, "out_bytes": s.dsp.outBytes, "raw_peak": Double(s.dsp.rawPeak), "gain": Double(s.dsp.cur), "objects": s.objects.map { Int($0) }, "out": s.builtOut] as [String: Any],
                "rack": ["rate": Int(s.rackRate), "latency": s.dsp.chain?.late ?? 0, "renders": s.fx.map { $0.input.renders }, "strip_rate": Int(s.rate), "converts": s.dsp.chain?.converts ?? false, "short_blocks": s.dsp.chain?.shortBlocks ?? 0, "ok": s.dsp.chain?.ok ?? 0, "bad": s.dsp.chain?.bad ?? 0, "last_error": Int(s.dsp.chain?.lastErr ?? 0), "peak_in": Double(s.dsp.place.seen), "peak_out": Double(s.dsp.chain?.peakOut ?? 0)] as [String: Any]]
    }
    private func e16Summary() -> [String: Any] {
        let e = E16Link.shared
        let t1 = E16Link.sentLog.last?.0 ?? 0
        return ["on": e.on, "connected": e.connected, "state": e.state, "brightness": e.brightness, "leds_muted": e.ledsMuted, "led_level": e.ledLevel, "screen": e.screen,
                "holder": E16Hub.shared.holder ?? "", "mine": E16Hub.shared.mine,                            // v75
                "sent": E16Link.sentLog.suffix(8).map { ["ago_s": ($0.0 - t1).rounded(toPlaces: 3), "what": $0.1, "bytes": $0.2] as [String: Any] }]
    }
    private func updateState() -> [String: Any] { ["state": Updater.state, "latest": Updater.latest, "looked": Updater.looked, "text": UpdateLine.shared.text] }
    /// v74: a snapshot renamed, updated, deleted, or the last of these two taken back: the list's own functions, but a name that is not there is refused
    private func snapshot(_ act: String, _ s: Strip, _ u: FXUnit, _ b: [String: Any]) -> (Int, String, Data) {
        let m = Mixer.shared
        if act == "snapshot_undo" { return m.undoSnapshot(u) ? json(["ok": true, "app": strip(s)]) : fail("nothing to undo", 409) }
        guard ["snapshot_rename", "snapshot_update", "snapshot_delete"].contains(act) else { return fail("do: snapshot, snapshot_rename, snapshot_update, snapshot_delete, snapshot_undo") }
        m.loadPresetNames(u)
        guard let n = b["name"] as? String else { return fail("name: the snapshot's name") }
        guard u.presetNames.contains(n) else { return fail("no such snapshot: \(n)", 404) }
        if act == "snapshot_rename" {
            guard let to = b["to"] as? String else { return fail("to: the new name") }
            if let why = m.renamePreset(u, n, to) { return fail(why, 409) }
        } else if act == "snapshot_update" { guard m.updatePreset(u, n) else { return fail(u.note, 409) } }
        else { m.deletePreset(u, n); guard !u.presetNames.contains(n) else { return fail(u.note, 409) } }
        return json(["ok": true, "app": strip(s)])
    }
    private func uiState() -> [String: Any] {
        let h = RackHost.shared, m = Mixer.shared
        func bar(_ s: ThickScroll?, up: Bool) -> [String: Any] {
            guard let s, let d = s.documentView else { return [:] }
            let c = s.contentView.bounds
            return ["bar": s.barOn, "at": Double(up ? c.minY : c.minX), "view": Double(up ? c.height : c.width), "content": Double(up ? d.frame.height : d.frame.width)]
        }
        let w = Shell.shared.window?.contentView?.bounds.size ?? .zero
        let cards: [[String: Any]] = (m.panelStrip?.fx ?? []).compactMap { u in
            guard let c = h.cards[u.id] else { return nil }
            return ["name": u.short, "open": u.open, "loaded": c.guest != nil, "frame": NSStringFromRect(c.frame), "in_window": NSStringFromRect(c.convert(c.bounds, to: nil)), "stripe": Double(c.spot.stripe), "plugin": NSStringFromSize(u.viewSize),
                    "view": c.guest.map { NSStringFromRect($0.frame) } ?? "", "pane_hidden": c.pane.isHidden, "side_bar": bar(c.pane, up: false)].merging(OnOff.json(c.u)) { a, _ in a }
        }
        let pop = NSApp.windows.last { $0.isVisible && String(describing: type(of: $0)).contains("Popover") }
        return ["buttons": ["front": DrawnButtons.of(Shell.shared.window), "gear": DrawnButtons.of(pop), "menus": DrawnButtons.menus(Shell.shared.window)],   // v61
                "duck_boxes": RackSizes.header(MidiMap.duckDepth),                                      // v107
                "fader_boxes": RackSizes.at.keys.filter { RackSizes.at[$0]?["fader"] != nil }.reduce(into: [String: Any]()) { $0[$1] = RackSizes.header($1) },      // v109
                "card_boxes": (m.panelStrip.map { s in s.fx.indices.map { RackSizes.header("card." + s.id + MidiMap.fx + String($0)) } }) ?? [],      // v108
                "latency": Latency.shared.drawn,                                                                   // v71
                "latency_text": Latency.shared.drawnReadout,                                                       // v89
                "hairline": [-20, -8, -1].map { HairlineScale.rgb($0) },                                           // v90: the level line's colours
                "front": StripMenu.drawn(), "menu": Bench.menu, "menu_more": Bench.menuMore,                       // v64
                "open_windows": NSApp.windows.filter { $0.isVisible }.map { $0.title },
                "window": NSStringFromSize(w), "selected": Selection.shared.id ?? NSNull() as Any, "drawer": m.drawerOpen, "app": m.panelStrip?.name ?? "", "mixer_width": Double(m.drawerOpen ? Split.mixer(wish: SplitStore.shared.wish, window: w.width) : w.width), "wish": Double(SplitStore.shared.wish),
                "strips": bar(MixScroll.live, up: false), "rack": bar(h.scroll, up: true), "cards": cards, "windows": PluginWindows.shared.json, "chooser": ChooserModel.live?.json ?? [:] as [String: Any],
                "racks": m.rackStrips.map(RackSizes.json),
                "slots": m.rackStrips.flatMap { s in s.fx.map { u -> [String: Any] in
                    let p = FXSlot.paint(s, u)
                    return ["app": s.name, "name": u.short, "fill": p.fill, "ink": p.ink, "edge": p.edge, "window_fill": p.windowFill, "window_ink": p.windowInk, "sidechain_mark": u.keyFrom.isEmpty ? [] : p.ink].merging(OnOff.json(u)) { a, _ in a } } }]
    }
    private func route(_ r: Req) -> (Int, String, Data) {
        let m = Mixer.shared
        // v57: the bench has nothing to do with the Mac's own sound: it changes no device, no rate, and closes nobody's app
        if Bench.on, r.method == "POST", ["/output", "/input", "/takeover"].contains(r.path) { return fail("not on the bench", 409) }
        switch (r.method, r.path) {
        case ("GET", "/"):
            return json(["about": "Application Audio Mixer (Mantra) v\(VERSION). One fader per app that makes sound.",
                         "GET /apps": "every strip: name, db, mute, meter, ducked",
                         "GET /ws": "WebSocket (v57): the whole state at connect, then every change as it happens and the meters 25 times a second (app/Push.swift has the frames)",
                         "GET /rates": "every output device: rate, the rates it offers, who else uses it; the Mac's default (v51); input = the Mac's default input the same way, inputs = every input device (v73)",
                         "POST /rate": "{input: name, uid or \"default\" (an input device, v73) | device?: name, uid or \"default\", app?: name (then the INPUT rate of that channel = the rate of the device it plays into), rate: 44100 ... 192000}  the answer is the rate the device reports afterwards (v51)",
                         "POST /set": "{app, db?, mute?}  app = name, part of the name, or bundle id; db -60 (-inf) ... +12",
                         "GET /record": "what is being recorded now (app, file, seconds, rate, lost_frames), the folder, and the take that ended last (v110)",
                         "POST /record": "{app, on: bool}  record a channel into a WAV in the root of the Music folder, named by the channel, the date and the time; taken before the plug-ins, the fader and the mute, so a muted channel records too. The answer names the file (v110)",
                         "GET /latency": "the latency setting (v71): mode, the block in frames, the blocks of the three modes; shown, shown_frames, shown_ms (v89): the readout behind High, the block the output device granted and how long one lasts at its rate; through_frames, through_ms (v91): how much later the sound is heard through the mixer, what the window shows after the slash, v92: the longest way sounding now; parts (v92): that way's app and its ms one by one: strip_ms, strip_plugins_ms, converter_ms, master_bus_ms (less than 0 when MASTER's bus is quicker than the strip's own output), master_plugins_ms, read = false while a part has not been read yet; since the last change or reset: dropouts (blocks that never came), late (blocks that took longer than they last), busiest (the largest share of a block the work took, 1 = all of it), per strip too",
                         "POST /latency": "{mode?: low | mid | high, reset?: true}  the block changes under the running sound, racks stay; reset = the counters to 0 (v71)",
                         "GET /hidden": "the ids of the strips hidden from the window (hidden is not muted), and whether they are shown now (v64)",
                         "POST /hidden": "{app: name or id, hide: bool}  hide or unhide one strip; {show: bool}  show or hide the hidden ones (v64)",
                         "POST /duck": "{db? (default the depth set in the app), except_pids?: [..], except?: [names], seconds? (default 90)}  every other app goes down",
                         "POST /duck/depth": "{db: whole dB, -60 ... -3}  how deep a duck goes when it names no depth (DUCK DEPTH in the header), kept (v74)",
                         "POST /skin": "{name: COPPER | PLATES | FOUNDRY | HEAVEN}  the look of the window, kept; GET /status has skin (v74)",
                         "POST /update": "look for a newer version now, as a click on the version does: a newer one installs itself and restarts the app, also under sound. How it went: GET /status update {state: idle, looking, downloading, newest, found, waits, installing, not taken, failed; latest; looked; text} (v74)",
                         "POST /quit": "quit the app, as its X does: everything is saved, the apps play past the mixer again (v74)",
                         "POST /reset": "every app fader to 0 dB and un-muted (v32); MASTER, duck, outputs, colours and racks stay",
                         "POST /unduck": "the apps come back",
                         "GET /effects": "every Audio Unit effect on this Mac",
                         "POST /fx": "{app, add?: effect name, window?: true (as from a slot)} or {app, index, do: place, x, y, minimized} (its own window, frame in GET /ui windows, v75) or {app, index, do: window|close|open|toggle|bypass|remove|up|down|snapshot|recall, name?} (bypass = off: the plug-in sleeps, it is not rendered and gives its render resources back; asleep, latency in frames and wake_ms stand in GET /apps fx, how often each was rendered in rack renders, v86; while the whole rack is out it turns this one on alone, the others off, and the rack comes in, v87) or {app, index, do: sidechain, from: strip name | none} (v56, only a plugin with sidechain_able) or {app, index, do: snapshot_rename (name, to) | snapshot_update (name: the present settings into it) | snapshot_delete (name) | snapshot_undo (the last update or delete)} (v74) or {app, do: undo} (within 8 s)  refused and nothing changed: an unknown do or a missing field 400, an index with no plug-in 404 (v77)  the rack of one app; window / close = the plugin's own floating window (v53), over the other windows, the app in front stays in front (v94); snapshot = a picture named Snapshot N (v50)",
                         "POST /rack": "{app: name, id or master, bypass?: bool, fader?: pre | post}  bypass: the whole rack of a strip out of the sound or back in, every plug-in keeps its own bypass (v65), sleeps meanwhile (v86) and shows off in GET /ui (v87); fader: the whole rack before or after the strip's fader (v68)",
                         "GET /ui": "the divider, the strips' scroller and the plugin cards as they lie in the window (v50), the plugin windows (v53), the slots' colours (v54), the racks as drawn: slots from the fader up, heights of strip, fader and meter (v60), the In button (on, fill, works) and the arrow under the slots (v67), the open plug-in chooser: typed, marked (v58), shows: folders (nothing typed: folders = maker, count, open, plugins of the open one) or matches (typed: rows) (v81), the buttons drawn in the front window and under the open gear, the visible windows (v61)",
                         "POST /chooser": "{app: name, id or master: open the plug-in chooser at the empty slot of this strip, alone in its call} or, in the open one, {typed?: text in its search box, folder?: a maker whose folder opens, \"\" = all closed} or {shown: false}; it stands in GET /ui chooser, a plug-in is added with POST /fx (v81)",
                         "GET /processing": "what else is processing the sound right now; window: the list is open, picked: ticked in it, done: what the last close did (v75)",
                         "POST /processing/window": "{shown?: bool, picked?: [ids]}  open or close the list of other audio processing (the button under the gear); picked = ticked in it (v75); the app in front stays in front (v94)",
                         "POST /processing/close": "{ids: [ids of GET /processing]}  close only these, as Close selected does (v75)",
                         "GET /midi": "the MIDI map (v95): mode, selected, mappings [{control, name, path, what, channel, cc or note, a fader and a plug-in's parameter also min, max, unit; a knob of the OXI E16 has e16 and push instead of channel and cc, v105}], sources (every MIDI source but the OXI E16), last (the last Control Change)",
                         "POST /midi": "{do: mode, on: bool} the MIDI button | {do: select, control: name, id, master or none} in map mode: the next Control Change is memorized for it | {do: map, control, channel: 1 ... 16, cc: 0 ... 127} without a controller | {do: map, control, e16: 1 ... 16, push?: true for a button} a knob of the OXI E16: while the mixer holds it the mapping wins over the knob's fixed job, v105 | {do: unmap, control} | {do: range, control, min?, max?: -60 ... 12 dB or \"-inf\"} a fader's mapping, v99, or a plug-in parameter's in its own unit and range (GET /fx/params), v102 | {do: invert, control} | {do: takeover, mode: none, pickup or scaling} what an absolute knob does where it does not stand, v103 | {do: kind, control, kind: absolute, signed, signed2, binoffset or twos} (also kind in do: map) Live's relative modes for endless encoders, v104 | {do: clear}  0 ... 127 moves the fader or parameter from Min to Max (its whole way when not set); kept per app (v95)",
                         "POST /select": "{app: name, id, master or none}  the strip that the arrows and the wheel move; GET /ui has selected (v75)",
                         "POST /ui": "{panel?: name, id or master: whose rack is shown; strips_at?, rack_at?: points from the start, at in GET /ui strips and rack, alone in their call (v75); mixer_width?: points, fit_strips?: true, drawer?: bool}  the divider and the plugin side (v50)",
                         "POST /takeover": "close all other audio processing (SoundSource and the like), this mixer alone controls the output",
                         "GET /status": "version, duck state and depth, skin, update, permission text, window {shown, top}, master, e16",
                         "POST /master": "{db?: -60 (-inf) ... +12, volume?: 0...1, mute?: bool}  MASTER as a dB fader (v33): up to 0 dB the Mac's volume (0 dB = 100 %), above 0 dB the volume stays at 100 % and every app gets the extra gain",
                         "GET /e16": "the OXI E16: on, connected, LED brightness, and what it shows (title, 16 labels, 16 rings)",
                         "POST /e16": "{claim?: true (this app takes the E16, as a click on E16; holder and mine in GET /e16, v75), brightness?: 0.01...1 (0 = mute), leds_muted?: bool (every LED dark), screen?: bool or 0 | 1 (off = screen cleared)}  the E16 is always on (v27)",
                         "POST /e16/inject": "{bytes: [status, data1, data2], test?: bool}  as if the E16 sent it; test = measure even while another app holds the E16 (v49)",
                         "GET /e16/latency": "turn -> main thread -> fader moving -> fader there -> ring sent: median / p95 / max ms, and the fader's step sequence (v49)",
                         "POST /e16/latency/reset": "forget the measured turns (v49)",
                         "POST /colour": "{app (or \"master\"), rgb?: [r, g, b] 0-127, default?: true}  a channel's colour, kept per app",
                         "POST /window": "{shown?, top?, minimized?, settings?: bool; x, y and / or w, h: points}  x, y: the lower left corner on the screens, w, h: the whole window (its upper left corner stays), frame in GET /status; settings: the gear open or closed (v75). The mixer's window open or put away (v50: there is no attached panel any more); TOP keeps it above all; shown: true puts it over the other windows, the app in front stays in front (v94)"])
        case ("GET", "/apps"): return json(["apps": m.strips.map(strip)])
        case ("GET", "/rates"):
            func one(_ d: OutDev) -> [String: Any] {
                ["name": d.name, "uid": d.uid, "rate": Int(DevRate.rate(d.id)), "offers": DevRate.supported(d.id).map { Int($0) }, "also_used_by": DevRate.users(of: d.id)]
            }
            let i = Inputs.shared
            return json(["default": m.defaultOut, "note": m.rateLine, "devices": m.outs.map(one), "input": i.list.first { $0.uid == i.def }.map(one) ?? [:], "inputs": i.list.map(one)])
        case ("POST", "/rate"):
            guard let want = (r.body["rate"] as? Double) ?? (r.body["rate"] as? Int).map(Double.init) else { return fail("rate: a number such as 48000") }
            if let a = r.body["app"] as? String {
                guard let s = m.find(a) else { return fail("no such app: \(a)", 404) }
                guard Bench.maySet(m.inDevice(s)) else { return fail("not on the bench", 409) }
                m.setInputRate(s, want)
                let dev = m.inDevice(s)
                return json(["ok": abs(DevRate.rate(uid: dev) - want) < 0.5, "rate": Int(DevRate.rate(uid: dev)), "device": m.outName(dev), "note": m.rateLine])
            }
            let i = Inputs.shared, ofIn = r.body["input"] as? String                 // v73
            let q = ofIn ?? (r.body["device"] as? String) ?? "default"
            let uid = q == "default" ? (ofIn == nil ? m.defaultOut : i.def) : (Outs.find(q, in: ofIn == nil ? m.outs : i.list)?.uid ?? "")
            guard !uid.isEmpty else { return fail("no such device: \(q)", 404) }
            guard Bench.maySet(uid) else { return fail("not on the bench", 409) }
            let now = m.setDeviceRate(uid: uid, want)
            return json(["ok": abs(now - want) < 0.5, "rate": Int(now), "note": m.rateLine])
        case ("GET", "/status"):
            return json(["ok": true, "version": VERSION, "duck_db": Double(m.duckDb), "duck_depth": Double(m.duckDepth), "skin": SkinStore.shared.id.rawValue, "update": updateState(), "permission": m.permission, "conflict": m.conflict, "strips": m.strips.count,
                         "window": ["shown": Shell.shared.shown, "top": Shell.shared.onTop, "frame": Shell.shared.window.map { NSStringFromRect($0.frame) } ?? "", "minimized": Shell.shared.window?.isMiniaturized ?? false, "settings": GearState.shown] as [String: Any],
                         "latency": Latency.shared.short, "master": Master.shared.json, "e16": e16Summary(), "midi": MidiMap.shared.short, "push": Push.shared.json, "input_level": InputLevel.shared.json,
                         "right_clicks": ["seen": RightClickView.seen, "by_monitor": RightClickView.byMonitor, "by_hit": RightClickView.byHit, "menus": StripMenu.opened],
                         "hidden": ["shown": m.showHidden, "ids": m.hidden.sorted()] as [String: Any]])
        case ("POST", "/master"):
            let ms = Master.shared
            guard !Api.outside(r.body, "db", -60...12), !Api.outside(r.body, "volume", 0...1), Api.wrongBool(r.body, "mute") == nil else { return fail("db: -60 ... 12; volume: 0 ... 1; mute: true or false") }
            if let d = r.body["db"] as? NSNumber {
                guard ms.settable else { return fail("the output \(ms.device) has no volume this app can set", 409) }
                ms.set(db: d.floatValue)
            } else if let v = r.body["volume"] as? NSNumber {
                guard ms.settable else { return fail("the output \(ms.device) has no volume this app can set", 409) }
                ms.set(vol: v.floatValue)
            }
            if let mu = r.body["mute"] as? Bool { ms.set(mute: mu) }
            ms.read()
            return json(["ok": true, "master": ms.json])
        case ("GET", "/e16"):
            let l = E16Link.shared.shown
            var o = e16Summary()
            o["title"] = l.title; o["labels"] = l.labels
            o["rings"] = l.rings.map { ["r": $0.r, "g": $0.g, "b": $0.b, "amount": $0.amount] as [String: Any] }
            return json(o)
        case ("POST", "/e16"):
            let e = E16Link.shared
            guard !Api.outside(r.body, "brightness", 0...1), r.body["screen"] == nil || (r.body["screen"] as? NSNumber).map({ (0...1).contains($0.doubleValue) }) == true, Api.wrongBool(r.body, "leds_muted") == nil else { return fail("brightness: 0 ... 1; screen: true, false, 0 or 1; leds_muted: true or false") }
            if let c = r.body["claim"] {                                    // v75: the click on E16
                guard c as? Bool == true else { return fail("claim: true (another app takes it by its own badge)") }
                if !E16Hub.shared.mine { E16Hub.shared.claim() }
            }
            if let b = r.body["brightness"] as? NSNumber { e.setBrightness(b.doubleValue) }
            if let sc = r.body["screen"] as? NSNumber { e.setScreen(sc.doubleValue) }
            if let m = r.body["leds_muted"] as? Bool { e.setLedsMuted(m) }
            return json(e16Summary())
        case ("GET", "/e16/log"):
            // v23: what came from the E16 (bytes, decoded turn) and MASTER's glide frame by frame (target vs written)
            let midi: [[String: Any]] = E16Link.rawLog.suffix(Int(r.query["n"] ?? "200") ?? 200).map { e in
                var o: [String: Any] = ["t": e.0.rounded(toPlaces: 4), "hex": e.1.map { String(format: "%02X", $0) }.joined(separator: " ")]
                if e.1.count >= 3, e.1[0] & 0xF0 == 0xB0 { let raw = Int(e.1[2]); o["knob"] = Int(e.1[1]); o["step"] = raw < 64 ? raw : raw - 128 }
                return o
            }
            let trace: [[Double]] = Mixer.masterTrace.suffix(Int(r.query["n"] ?? "600") ?? 600).map { [$0.0.rounded(toPlaces: 4), $0.1.rounded(toPlaces: 4), $0.2.rounded(toPlaces: 4)] }
            // v26: every display frame while a fader glides (time, ms since the one before, as the main thread got it), and
            // every time a fader's cap was drawn again; a summary over the last `secs` seconds (default 10)
            let secs = Double(r.query["secs"] ?? "10") ?? 10, now = CACurrentMediaTime()
            let fr = FrameClock.log.filter { now - $0.0 <= secs }
            let caps = CapTrace.times.filter { now - $0 <= secs }
            var capGaps: [Double] = []
            for i in 1..<max(1, caps.count) { capGaps.append((caps[i] - caps[i - 1]) * 1000) }
            let summary: [String: Any] = ["seconds": secs, "frames": fr.count, "frame_gap_max_ms": (fr.map { $0.1 }.max() ?? 0).rounded(toPlaces: 2),
                                          "frame_gaps_over_20ms": fr.filter { $0.1 > 20 }.count, "cap_redraws": caps.count,
                                          "cap_gap_max_ms_within_moves": (capGaps.filter { $0 < 250 }.max() ?? 0).rounded(toPlaces: 2),
                                          "device_writes": Master.shared.writes, "echoes": Master.shared.echoes, "outside_changes": Master.shared.outside,
                                          "volume_conflicts": Mixer.volumeConflicts]
            return json(["midi": midi, "master_trace_t_target_written": trace, "device_volume": Master.shared.deviceVolume().map { Double($0) } ?? -1,
                         "frames_t_gapms": fr.suffix(600).map { [$0.0.rounded(toPlaces: 4), $0.1.rounded(toPlaces: 2)] },
                         "cap_redraw_t": caps.suffix(1200).map { $0.rounded(toPlaces: 4) }, "smooth": summary])
        case ("GET", "/e16/latency"):
            return json(E16Probe.json)
        case ("POST", "/e16/latency/reset"):
            E16Probe.reset(); return json(["ok": true])
        case ("POST", "/e16/inject"):
            // v23: bytes as if the E16 sent them, e.g. {"bytes": [176, 1, 1]} = knob 1 one click clockwise
            guard let b = r.body["bytes"] as? [NSNumber], b.count >= 3, b.allSatisfy({ (0...255).contains($0.intValue) }) else { return fail("bytes: [status, data1, data2]") }
            E16Link.shared.inject(b.map { UInt8(truncatingIfNeeded: $0.intValue) }, test: r.body["test"] as? Bool ?? false)
            return json(["ok": true, "target_db": Double(m.masterTarget()), "db": Double(Master.shared.dbValue()), "volume": Double(Master.shared.vol)])
        case ("POST", "/colour"):
            guard let q = r.body["app"] as? String else { return fail("app missing") }
            var id = Master.id
            if q.lowercased() != Master.id { guard let s = m.find(q) else { return fail("no such app; GET /apps lists them", 404) }; id = s.id }
            if r.body["default"] as? Bool == true { m.setColour(id, nil) }
            else if let c = r.body["rgb"] as? [NSNumber], c.count == 3, c.allSatisfy({ Api.number($0).map { (0...127).contains($0) } == true }) { m.setColour(id, c.map { $0.intValue }) }
            else { return fail("rgb: [r, g, b] (0-127 each) or default: true") }
            return json(["ok": true, "app": id, "colour": m.rgb7(id), "colour_custom": m.custom(id)])
        case ("POST", "/window"):
            return windowRoute(r.body)
        case ("GET", "/midi"): return json(MidiMap.shared.json)       // v95
        case ("POST", "/midi"): return midiRoute(r.body)
        case ("POST", "/select"): return selectRoute(r.body)          // v75
        case ("POST", "/set"):
            guard let q = r.body["app"] as? String, let s = m.find(q) else { return fail("no such app; GET /apps lists them", 404) }
            guard !Api.outside(r.body, "db", -60...12), Api.wrongBool(r.body, "mute") == nil, r.body["out"] == nil || r.body["out"] is String else { return fail("db: -60 ... 12; mute: true or false; out: an output's name, or default") }
            if let o = r.body["out"] as? String, !o.isEmpty, o.lowercased() != "default", Outs.find(o, in: m.outs) == nil { return fail("no such output; GET /outputs lists them", 404) }     // v77: before db and mute are set
            m.set(s, db: (r.body["db"] as? NSNumber)?.floatValue, mute: r.body["mute"] as? Bool)
            if let o = r.body["out"] as? String {
                if o.isEmpty || o.lowercased() == "default" { m.setOut(s, uid: "") }
                else if let d = Outs.find(o, in: m.outs) { m.setOut(s, uid: d.uid) } else { return fail("no such output; GET /outputs lists them", 404) }
            }
            return json(["ok": true, "app": strip(s)])
        case ("GET", "/record"): return json(Recorder.shared.json)    // v110
        case ("POST", "/record"): return recordRoute(r.body)
        case ("GET", "/latency"): return json(Latency.shared.json)
        case ("POST", "/latency"):                                  // v71
            let want = (r.body["mode"] as? String).flatMap { LatencyMode(rawValue: $0.lowercased()) }, reset = r.body["reset"] as? Bool == true
            guard want != nil || (r.body["mode"] == nil && reset), Api.wrongBool(r.body, "reset") == nil else { return fail("mode: low, mid or high; reset: true") }
            if let want { Latency.shared.choose(want) }
            if reset { Latency.shared.zero() }
            return json(Latency.shared.json)
        case ("GET", "/hidden"), ("POST", "/hidden"):
            if r.method == "POST" {
                guard r.body["app"] != nil || r.body["show"] is Bool else { return fail("app and hide, or show") }
                if let q = r.body["app"] as? String {
                    guard let on = r.body["hide"] as? Bool else { return fail("hide: true or false") }
                    guard let id = m.hidden.contains(q) ? q : m.find(q)?.id else { return fail("no such app; GET /apps lists them", 404) }
                    m.setHidden(id, on)
                }
                if let on = r.body["show"] as? Bool { m.setShowHidden(on) }
            }
            return json(["ok": true, "hidden": m.hidden.sorted(), "shown": m.showHidden])
        case ("GET", "/outputs"):
            m.refreshOuts()
            return json(["default": m.outName(m.defaultOut), "outputs": m.outs.map { ["name": $0.name, "uid": $0.uid, "default": $0.uid == m.defaultOut] as [String: Any] }])
        case ("POST", "/output"):
            m.refreshOuts()
            guard let q = r.body["device"] as? String, let d = Outs.find(q, in: m.outs) else { return fail("no such output; GET /outputs lists them", 404) }
            guard Outs.setDefault(d) else { return fail("the Mac refused that output", 500) }
            m.scan()
            return json(["ok": true, "default": d.name])
        case ("GET", "/inputs"):
            let i = Inputs.shared; i.refresh()
            return json(["default": i.name(i.def), "inputs": i.list.map { ["name": $0.name, "uid": $0.uid, "default": $0.uid == i.def] as [String: Any] }])
        case ("POST", "/input"):
            let i = Inputs.shared; i.refresh()
            guard let q = r.body["device"] as? String, let d = Outs.find(q, in: i.list) else { return fail("no such input; GET /inputs lists them", 404) }
            guard i.setDefault(d) else { return fail("the Mac refused that input", 500) }
            return json(["ok": true, "default": d.name])
        case ("POST", "/duck"):
            guard !Api.outside(r.body, "db", -60...0), !Api.outside(r.body, "seconds", 0...1e9), r.body["except"] == nil || r.body["except"] is [String], r.body["except_pids"] == nil || r.body["except_pids"] is [NSNumber] else { return fail("db: -60 ... 0; seconds: 0 or more; except: [names]; except_pids: [numbers]") }
            let pids = (r.body["except_pids"] as? [NSNumber] ?? []).map { pid_t($0.int32Value) }
            m.duck(db: (r.body["db"] as? NSNumber)?.floatValue, exceptPids: pids, exceptNames: r.body["except"] as? [String] ?? [],
                   seconds: (r.body["seconds"] as? NSNumber)?.doubleValue ?? 90)
            return json(["ok": true, "duck_db": Double(m.duckDb), "ducked": m.strips.filter { m.ducked($0) }.map { $0.name }])
        case ("POST", "/reset"):
            let n = m.resetAll()
            return json(["ok": true, "reset": m.strips.count, "changed": n, "apps": m.strips.map(strip)])
        case ("POST", "/duck/depth"):                               // v74
            guard let d = r.body["db"] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID(), (-60 ... -3).contains(d.doubleValue), d.doubleValue == d.doubleValue.rounded() else { return fail("db: a whole number from -60 to -3") }
            m.setDuckDepth(d.floatValue); return json(["ok": true, "duck_depth": Double(m.duckDepth)])
        case ("POST", "/skin"):                                     // v74
            guard let n = r.body["name"] as? String, let id = SkinID(rawValue: n.uppercased()) else { return fail("name: " + SkinID.allCases.map { $0.rawValue }.joined(separator: ", ")) }
            SkinStore.shared.id = id; return json(["ok": true, "skin": id.rawValue])
        case ("POST", "/update"): Updater.checkAtStart(delay: 0, manual: true); return json(["ok": true, "update": updateState()])      // v74
        case ("POST", "/quit"):                                     // v74: the answer leaves first
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
            return json(["ok": true, "quitting": true])
        case ("POST", "/unduck"): m.unduck(); return json(["ok": true, "duck_db": 0])
        case ("GET", "/effects"): return json(["effects": Mixer.fxList.map { ["name": $0.name, "maker": $0.manufacturerName] }])
        case ("GET", "/fx/params"): return paramsRoute(r.query)       // v101
        case ("POST", "/fx"):
            guard let q = r.body["app"] as? String, let s = (q.lowercased() == Master.id ? m.masterRack : m.find(q)) else { return fail("no such app; GET /apps lists them", 404) }
            // v77 (AAM-A5): a call that could do nothing is refused before anything is touched; do: undo is the only word without an index
            let words = ["window", "close", "place", "open", "toggle", "bypass", "remove", "up", "down", "snapshot", "recall", "sidechain", "snapshot_rename", "snapshot_update", "snapshot_delete", "snapshot_undo", "undo"]
            if r.body["add"] != nil, !(r.body["add"] is String) { return fail("add: the effect's name; GET /effects lists them") }
            if let v = r.body["do"] {
                guard let w = v as? String, words.contains(w) else { return fail("do: " + words.joined(separator: ", ")) }
                guard r.body["add"] == nil else { return fail("add or do: one of them in a call") }
                if w != "undo" {
                    guard let n = Api.number(r.body["index"]) else { return fail("index: the plug-in's place in the rack, from 0") }
                    guard n >= 0, n < Double(s.fx.count), n == n.rounded() else { return fail("index: no plug-in there; the rack has \(s.fx.count), from 0", 404) }
                }
                if w == "recall", !(r.body["name"] is String) { return fail("name: the snapshot's name") }
            }
            if let a = r.body["add"] as? String {
                guard let c = Mixer.findEffect(a) else { return fail("no such effect; GET /effects lists them", 404) }
                m.addEffect(s, c, window: r.body["window"] as? Bool ?? false)
            }
            let i = (r.body["index"] as? NSNumber)?.intValue ?? -1
            if let act = r.body["do"] as? String, act.hasPrefix("snapshot_") {     // v74
                return snapshot(act, s, s.fx[i], r.body)
            }
            if let act = r.body["do"] as? String, act != "undo" {
                let u = s.fx[i]
                if act == "place" { return placeRoute(u, r.body) ?? json(["ok": true, "app": strip(s)]) }     // v75
                if act == "sidechain" {                                          // v56
                    guard u.key.able else { return fail("\(u.short) has no sidechain input", 409) }
                    guard let n = r.body["from"] as? String, !n.isEmpty else { return fail("from: a strip's name, or none") }
                    if n.lowercased() == "none" { m.setSidechain(s, u, from: nil); return json(["ok": true, "app": strip(s)]) }
                    if n.lowercased() == Master.id { return fail("MASTER is not a sidechain source") }
                    guard let f = m.find(n) else { return fail("no such strip: \(n)", 404) }
                    guard f !== s else { return fail("a strip cannot key itself") }
                    m.setSidechain(s, u, from: f); return json(["ok": true, "app": strip(s)])
                }
                if act == "remove" { m.removeEffect(s, u) } else if act == "bypass" { m.toggleBypass(s, u) } else if act == "open" { m.openEffect(s, u) }
                else if act == "window" { PluginWindows.shared.open(s, u) } else if act == "close" { PluginWindows.shared.close(u) }
                else if act == "toggle" { m.toggleOpen(s, u) } else if act == "up" || act == "down" { m.moveEffect(s, u, by: act == "up" ? -1 : 1) }
                else if act == "snapshot" { m.takeSnapshot(u) } else if act == "recall", let n = r.body["name"] as? String {
                    m.loadPresetNames(u)                    // v76: a name that is not there is refused before anything is touched
                    guard u.presetNames.contains(n) else { return fail("no such snapshot: \(n)", 404) }
                    guard m.recallPreset(u, n) else { return fail(u.note, 409) }
                }
            }
            if r.body["do"] as? String == "undo" { guard m.undoRemove(s) else { return fail("nothing to undo") } }
            return json(["ok": true, "app": strip(s)])
        case ("POST", "/rack"):
            guard let q = r.body["app"] as? String, let s = (q.lowercased() == Master.id ? m.masterRack : m.find(q)) else { return fail("no such app; GET /apps lists them", 404) }
            let on = r.body["bypass"] as? Bool, side = (r.body["fader"] as? String)?.lowercased()          // v68: fader
            guard on != nil || side != nil, r.body["bypass"] == nil || on != nil, r.body["fader"] == nil || side == "pre" || side == "post" else { return fail("bypass: true or false; fader: pre or post") }
            if let on { m.setRackOff(s, on) }
            if let side { m.setRackPost(s, side == "post") }
            return json(["ok": true, "app": s.id, "rack_bypass": s.rackOff, "rack_fader": s.rackPost ? "post" : "pre"])
        case ("POST", "/chooser"): return chooserRoute(r.body)        // v81
        case ("GET", "/ui"): return json(uiState())
        case ("POST", "/ui"):
            guard !Api.outside(r.body, "mixer_width", 0...Double(Shell.largest.width)), Api.wrongBool(r.body, "drawer", "fit_strips") == nil else { return fail("mixer_width: points, 0 ... \(Int(Shell.largest.width)); drawer, fit_strips: true or false") }
            if let no = uiMore(r.body) { return no }                        // v75
            if let w = r.body["mixer_width"] as? NSNumber { SplitStore.shared.set(max(1, CGFloat(w.doubleValue)), keep: true) }
            if r.body["fit_strips"] as? Bool == true { SplitStore.shared.fitStrips() }
            if let d = r.body["drawer"] as? Bool { m.drawerOpen = d }
            return json(["ok": true])
        case ("POST", let p) where Bench.on && p.hasPrefix("/bench/"), ("GET", let p) where Bench.on && p.hasPrefix("/bench/"):
            return json(Bench.route(p, r.body))
        case ("POST", "/takeover"): return json(["ok": true, "did": m.takeOver()])
        case ("GET", "/processing"): return json(["others": m.rivalsNow().map { ["id": $0.id, "name": $0.name, "detail": $0.detail] }, "window": ProcessingWindow.shared.shown, "picked": ProcessingList.shared.picked.sorted(), "done": ProcessingList.shared.done])
        case ("POST", "/processing/window"): return processingWindow(r.body)
        case ("POST", "/processing/close"): return processingClose(r.body)                                // v75
        default: return fail("unknown route; GET / lists them", 404)
        }
    }
}

extension Double { func rounded(toPlaces n: Int) -> Double { let p = pow(10, Double(n)); return (self * p).rounded() / p } }
