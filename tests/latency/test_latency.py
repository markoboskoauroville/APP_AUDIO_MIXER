#!/usr/bin/env python3
"""v71 (AAM-L1): Low / Mid / High beside the version, and a dropout counter. Part 1 on the bench: the buttons, the API, saved. Part 2 on real
CoreAudio (live.py: BlackHole 2ch, nothing on a speaker): the block and the round trip really change, the racks stay, quick switching, 2 minutes of Low.
  test_latency.py <AAM.app> [picture folder] [--short]      exit 0 = green.  v70 is red."""
import os, sys, tempfile, shutil, subprocess, time, json
from live import Live, PLUGS, until, bench, call
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
MODES = ('low', 'mid', 'high')
ORANGE, DARK = [0xD2, 0x69, 0x1E], [26, 26, 26]                  # PRE's colour; the ground of an empty button
def button(k): return next((b for b in call('/ui')['buttons']['front'] if b['id'] == k), None)
def devread(d, frames, uid=None):
    exe = d + '/devread'
    if not os.path.exists(exe): subprocess.run(['swiftc', '-o', exe, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'DevRead.swift')], check=True, capture_output=True)
    return json.loads(subprocess.run([exe, str(frames), *([uid] if uid else [])], capture_output=True, text=True).stdout)
def readout(d, m, frames, uid=None):
    """v89 (AAM-N1): the frames the output device grants, read here too; v91 (AAM-N2): behind the slash the way through the mixer (test_through.py proves it by a click)"""
    want = devread(d, frames, uid); ms = want['frames'] * 1000 / want['rate']
    until(lambda: (call('/ui').get('latency_text') or {}).get('frames') == want['frames'] and abs(call('/ui')['latency_text']['ms'] - ms) <= 0.05, 1)
    t, r = call('/ui').get('latency_text') or {}, call('/latency')
    thr = (2 * want['frames'] + 2048 * want['rate'] / 48000 + 1072 - 512) * 1000 / want['rate'] + 1       # the measured law, docs/v91/TABLE.md
    check(t.get('frames') == want['frames'] and abs(t.get('ms', -9) - ms) <= 0.05 and abs(t.get('through_ms', -9) - thr) <= 0.1 and t.get('text') == f"{want['frames']} / {t.get('through_ms', 0):.1f} ms", f"{m}: the readout says {want['frames']} / {thr:.1f} ms within 1 s", t)
    check((r.get('shown_frames'), r.get('shown')) == (t.get('frames'), t.get('text')) and abs(r.get('shown_ms', -9) - ms) <= 0.05, f'{m}: GET /latency carries the same', r)
    return t
def ui(d, shots):
    r = call('/latency'); check(r.get('mode') == 'mid' and set(r.get('modes', {})) == set(MODES), 'GET /latency: Mid until he chooses', r)
    if r.get('mode') is None: return
    f = r['modes']; check(f['low'] < f['mid'] < f['high'] and f['mid'] == 512, f'the blocks rise, Mid is what it was: {f}', f)
    for w, h in ((1400, 800), (900, 700), (640, 700), (520, 700)):
        call('/bench/size', {'w': w, 'h': h}); time.sleep(0.8); v, b = button('version'), [button('latency.' + m) for m in MODES]
        check(all(b) and v and all(abs(x['y'] - v['y']) < 4 for x in b) and v['x'] < b[0]['x'] < b[1]['x'] < b[2]['x'] < w - 10 and b[0]['x'] - v['x'] < 170 and v['x'] > 0, f'{w} wide: Low, Mid, High in the row of the version, right of it, inside the window', (v, b))
        q = {k: button(k) for k in ('reset', 'drawer', 'top', 'settings', 'quit')}
        check(all(x and 12 < x['x'] < w - 10 for x in q.values()) and q['reset']['x'] > 50, f'{w} wide: RESET, the side panel, TOP, the gear and the X are inside the window', q)
        if shots: bench.shot(f'{shots}/bench_{w}.png')
    call('/bench/size', {'w': 900, 'h': 700}); time.sleep(0.5)
    for m in ('low', 'high', 'mid', 'low'):
        b = button('latency.' + m); call('/bench/click', {'x': b['x'], 'y': b['y']}); time.sleep(0.4)
        r, u = call('/latency'), call('/ui')['latency']
        check(r['mode'] == m and [k for k in MODES if u[k]['on']] == [m], f'a click on {m}: in the state and alone lit', (r['mode'], u))
        # v79 (AAM-L2), his word: like PRE: the chosen one filled orange, the others an outline only, never green
        rgb = lambda c: [round(255 * v) for v in c]
        t = readout(d, m, f[m])
        rgb = lambda c: [round(255 * v) for v in c]
        check(rgb(t.get('ink', [])) == ORANGE, f'{m}: the readout is written in the orange of the buttons, no green', t)
        h = button('latency.high'); check(h and h['x'] < t.get('x', -1) < h['x'] + 90, f'{m}: it stands right after High', (h, t))
        check(all(u[k].get('solid') is (k == m) and rgb(u[k].get('lamp', [])) == ORANGE and rgb(u[k].get('ground', [])) == (ORANGE if k == m else DARK) for k in MODES), f'{m} is filled orange like PRE, the others are an outline only', u)
    # the rate of the device changes: the ms follow (a BlackHole stands in for the output; the bench may set no other rate)
    bh = 'BlackHole16ch_UID'
    was = devread(d, f['low'], bh)['rate']; call('/bench/live', {'readout': bh})
    try:
        for hz in (44100, 96000):
            call('/rate', {'device': bh, 'rate': hz}); time.sleep(0.5); readout(d, f'BlackHole 16ch at {hz}', f['low'], bh)
    finally: call('/rate', {'device': bh, 'rate': int(was)}); call('/bench/live', {'readout': ''})
    check(call('/status')['latency']['mode'] == 'low', 'it is in GET /status')
    for bad in ({'mode': 'lower'}, {}, {'mode': 3}): check('error' in call('/latency', bad), f'a wrong call is refused: {bad}')
    bench.stop(clean=False); bench.start(d); check(call('/latency')['mode'] == 'low', 'kept over a restart')
def live(l, short):
    r = l.tap(); check(r.get('ok') is True, 'a strip of the bench taps the test player on BlackHole', r)
    a = l.strip(); check(not a['error'] and a['debug']['calls'] > 20, 'its tap runs', (a['error'], a['debug']))
    way = {}
    for m in MODES:
        call('/latency', {'mode': m}); r = l.run(6); f = r['app']['modes'][m]; a = l.strip()
        way[m] = r['latency'][0][0] if r['latency'] else None
        check(a['debug']['out_bytes'] == f * 8 and r['app']['strips'][0]['frames'] == f, f'{m}: the audio thread gets blocks of {f}', (a['debug'], r['app']['strips']))
        check(r['app'].get('shown_frames') == a['debug']['out_bytes'] // 8, f'{m}: the readout names the block the audio thread really gets', r['app'].get('shown'))
        check(r['peak'] > 0.04 and r['breaks'] == 0 and r['app']['dropouts'] == 0, f'{m}: the sound comes back whole; round trip {way[m]} samples = {(way[m] or 0) * 1000 / r["rate"]:.1f} ms', r)
        check(r['block'] == l.hello['block'], f'{m}: the player beside it on the same device keeps its own block', r['block'])
    check(None not in way.values() and way['low'] < way['mid'] < way['high'], 'the round trip rises from Low to High', way)
    # another device at another rate: the converter's ring must hold the larger blocks (it counts when it runs dry)
    l.tap(out='BlackHole16ch_UID'); until(lambda: l.strip()['rates']['converting']); a = l.strip()['rates']
    if a['in'] == a['out']: print('      BlackHole 16ch runs at the same rate: the converter was not tried')
    else:
        late = []
        for m in ('high', 'low', 'high', 'mid'):
            call('/latency', {'mode': m}); time.sleep(2.5); call('/latency', {'reset': True}); time.sleep(6); x = call('/latency'); call('/bench/look', {'pids': [l.ear.pid]}); a = l.strip()['rates']      # the look scans: only a scan reads the delay anew
            check(a['converting'] and a['ring_fill'] > 0 and x['dropouts'] == 0 and a['overruns'] == 0, f"{m} through the converter {a['in']} to {a['out']}: no dropout, {a['delay_ms']} ms", (a, x)); late.append(a['delay_ms'])
        check(late[1] < late[0] - 20 and late[2] > late[1] + 20 and late[3] < late[2] - 20, f'the converter follows the setting both ways: {late} ms', late)
    l.tap()
    got = l.add(PLUGS); print('      chain:', got); i = l.strip()['id']; check(len(got) >= 3, 'a heavy chain is in the rack', got)
    for k in range(len(got)): call('/fx', {'app': i, 'index': k, 'do': 'snapshot', 'name': 'before'})
    call('/fx', {'app': i, 'index': 1, 'do': 'bypass'}); call('/rack', {'app': i, 'fader': 'post'}); call('/set', {'app': i, 'db': -3})
    def rack(): a = l.strip(); return [(f['name'], f['bypass'], f['snapshot'], f['changed']) for f in a['fx']], a['rack_fader'], a['rack_bypass'], round(a['db'], 2), a['fx_error']
    time.sleep(1); was = rack(); ok0 = l.strip()['rack']['ok']
    for k in range(30): call('/latency', {'mode': MODES[(k * 2) % 3]}); time.sleep(0.02 if k < 15 else 0.15)
    call('/latency', {'mode': 'low'}); time.sleep(2); a = l.strip()
    check(l.alive() and rack() == was, '30 quick switches: the app lives, the rack, its order, bypasses and plug-in states are as before', (was, rack()))
    check(a['rack']['ok'] > ok0 and a['rack']['bad'] == 0 and not a['error'], 'the plug-ins run on', a['rack'])
    call('/rack', {'app': i, 'fader': 'pre'}); call('/set', {'app': i, 'db': 0})
    for k in range(len(got)):
        if not l.strip()['fx'][k]['bypass']: call('/fx', {'app': i, 'index': k, 'do': 'bypass'})      # the plug-ins run at full cost, the sine passes them whole
    call('/latency', {'mode': 'high'}); r = l.run(15); check(r['breaks'] == 0 and r['app']['dropouts'] == 0, f"High with Clarity Vx Pro in the chain: no dropout in 15 s, cpu {r['cpu']:.0f} %", r)
    # measured (docs/v71/TABLE.md): Clarity Vx Pro computes in bursts of 5 to 20 ms, no block below 1024 carries it for 2 minutes, not even 512 of v70. Low is for the rest.
    call('/latency', {'mode': 'low'}); call('/fx', {'app': i, 'index': 0, 'do': 'remove'}); time.sleep(9); print('      Low runs with:', [f['name'] for f in l.strip()['fx']])
    n = 20 if short else 120; r = l.run(n)
    check(r['breaks'] == 0 and r['peak'] > 0.04 and r['app']['dropouts'] == 0, f'{n} s of Low with the heavy chain: no dropout in the sound, none counted', r)
    print(f"      Low, heavy chain: cpu {r['cpu']:.1f} %, busiest block {r['app']['busiest']:.2f}, player's own misses {r['own_misses']}")
    call('/bench/live', {'stall_ms': 60}); time.sleep(1); r = call('/latency'); check(r['dropouts'] > 0, 'a block that comes 60 ms late is counted as a dropout', r)
    call('/latency', {'reset': True}); check(call('/latency')['dropouts'] == 0, 'reset sets the counter to 0')
if __name__ == '__main__':
    arg = [a for a in sys.argv[1:] if not a.startswith('--')]; short = '--short' in sys.argv; shots = arg[1] if len(arg) > 1 else None
    if shots: os.makedirs(shots, exist_ok=True)
    d = tempfile.mkdtemp(); l = None
    try:
        bench.prepare(arg[0], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2']); bench.start(d); time.sleep(1); ui(d, shots); bench.stop()
        l = Live(arg[0], tempfile.mkdtemp()); live(l, short)
    except (Exception, SystemExit) as e: check(False, 'the test ran to its end', repr(e))
    finally:
        (l.close(), check(l.kept, 'his own preferences are untouched')) if l else bench.stop()
        shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
