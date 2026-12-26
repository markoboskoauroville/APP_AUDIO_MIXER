#!/usr/bin/env python3
"""v73 (AAM-R1): the rate of the input device: shown and chosen left of its name, set in macOS, followed, kept, in the API; the tone stays 1 kHz.
  test_inrate.py <AAM.app> [picture folder]      exit 0 = green.  v72 is red."""
import json, os, shutil, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../latency')
from live import Live, until, bench, call
IN, OUT = 'BlackHole2ch_UID', 'BlackHole16ch_UID'; USUAL = [32000, 44100, 48000, 88200, 96000, 176400, 192000]
fails = []; T = tempfile.mkdtemp()
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def mac(*a): return json.loads(subprocess.run([T + '/rate', *map(str, a)], capture_output=True, text=True, check=True).stdout)
def menu(k): return next((b for b in call('/ui')['buttons'].get('menus', []) if b['id'] == k), None)
def label(r): return f'{r / 1000:g} kHz'
def ui(d, shots):
    call('/bench/input', {'uid': IN}); time.sleep(0.5); r = call('/rates').get('input', {}); m = mac(IN)
    offers = [u for u in USUAL if any(a - 0.5 <= u <= b + 0.5 for a, b in m['offers'])]
    check(r.get('uid') == IN and r.get('rate') == m['rate'], 'GET /rates: the input device and the rate macOS reports', r)
    if not r: return
    check(r['offers'] == offers, f'only the rates the device offers: {offers}', r)
    for w, h in ((2000, 900), (1400, 800), (900, 700), (640, 700), (520, 700)):
        call('/bench/size', {'w': w, 'h': h}); time.sleep(0.8); a, b, c, e = [menu(k) for k in ('input.rate', 'input', 'output', 'output.rate')]
        check(all((a, b, c, e)) and a['x'] < b['x'] < c['x'] < e['x'] and max(abs(z['y'] - b['y']) for z in (a, c, e)) < 4 and a['x'] > 12, f'{w} wide: input rate, input, output, output rate in one row', (a, b, c, e))
        if w >= 900: check(all((a, e)) and e['x'] < w - 20, f'{w} wide: all of it is inside the window', e)
        if shots: bench.shot(f'{shots}/bench_{w}.png')
    call('/bench/size', {'w': 1400, 'h': 800})
    for v in (96000, 44100, 192000, 48000):
        r = call('/rate', {'input': 'default', 'rate': v}); time.sleep(0.5); m = mac(IN); b = menu('input.rate')
        check(r.get('ok') and r['rate'] == v == m['rate'] and b and label(v) in b['value'], f'POST /rate input {v}: the answer, macOS and the chooser say {label(v)}', (r, m['rate'], b))
    for v in (88200, 48000, 96000):
        mac(IN, v); ok = until(lambda: label(v) in menu('input.rate')['value'] and call('/rates')['input']['rate'] == v, 3)
        check(ok, f'{v} set outside the mixer: the chooser follows', menu('input.rate'))
    r = call('/rate', {'input': 'default', 'rate': 32000}); check(not r.get('ok') and mac(IN)['rate'] == 96000, 'a rate the device does not offer is refused, nothing moves', r)
    check('error' in call('/rate', {'input': 'no such thing', 'rate': 48000}), 'an unknown input is refused')
    call('/bench/input', {'uid': ''}); time.sleep(0.4); his = mac('defaults'); r = call('/rate', {'input': 'default', 'rate': 44100 if his['in_rate'] != 44100 else 48000})
    check('error' in r and mac('defaults') == his, 'the bench refuses to set the input he really uses', r)
    call('/bench/input', {'uid': IN}); call('/rate', {'input': 'BlackHole 2ch', 'rate': 88200}); bench.stop(clean=False); mac(IN, 48000); bench.start(d); call('/bench/input', {'uid': IN})
    check(until(lambda: mac(IN)['rate'] == 88200 and call('/rates')['input']['rate'] == 88200, 5), 'kept: after a restart the device gets the chosen rate again', mac(IN))
def tone(l, far):
    def turn(p, w): p.stdin.write(w + '\n'); p.stdin.flush(); return json.loads(p.stdout.readline())
    call('/bench/input', {'uid': IN}); r = l.tap(out=OUT); check(r.get('ok') is True, 'the bench taps the player on BlackHole 2ch and plays into BlackHole 16ch', r)
    names = l.add(['Pro-Q 4', 'Gullfoss']); i = l.strip()['id']; check(len(names) == 2, 'two plug-ins in the rack', names)
    for k in range(len(names)): call('/fx', {'app': i, 'index': k, 'do': 'snapshot', 'name': 'before'})
    call('/fx', {'app': i, 'index': 1, 'do': 'bypass'}); call('/rack', {'app': i, 'fader': 'post'})
    def rack(): a = l.strip(); return [(f['name'], f['bypass'], f['snapshot'], f['changed']) for f in a['fx']], a['rack_fader'], a['rack_bypass'], round(a['db'], 2), a['fx_error']
    time.sleep(1); was = rack(); rates = call('/rates')['input']['offers']; n = 0; level = 0.05 * 10 ** (mac(OUT)['db'] / 20)      # BlackHole 16ch has a volume of its own, left as he set it
    for b in rates:
        mac(OUT, b)
        for a in rates:
            r = call('/rate', {'input': 'default', 'rate': a}); g = [turn(l.ear, 'go'), turn(far, 'go')]; call('/bench/look', {'pids': [l.ear.pid]})
            seen = {}
            def good():
                time.sleep(0.4); seen.update(turn(far, 'read')); return abs(seen['hz'] - 1000) < 0.5 and abs(seen['peak'] / level - 1) < 0.05
            ok = until(good, 9); s = l.strip(); q = s['rates']
            ok = ok and r.get('ok') and mac(IN)['rate'] == a and (q['in'], q['out']) == (a, b) and q['converting'] == (a != b) and not s['error']; n += ok
            if not ok: check(False, f'input {a}, output {b}: 1 kHz in, 1 kHz out', (seen, q, r, s['error']))
    check(n == len(rates) ** 2, f'1 kHz comes out as 1 kHz (within 0.5 Hz), at its level, at all {len(rates) ** 2} pairs of input and output rate', n)
    check(rack() == was, 'the rack, its order, bypass and plug-in states are as before', (was, rack())); check(l.alive(), 'the app lives')
if __name__ == '__main__':
    shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    subprocess.run(['swiftc', '-O', '-o', T + '/rate', HERE + '/Rate.swift'], check=True)
    at0 = {u: mac(u) for u in (IN, OUT)}; his = mac('defaults')
    if any(v['runs'] or v['default'] for v in at0.values()): print('BlackHole is in use now: not run', at0); sys.exit(2)
    l = far = None; d = tempfile.mkdtemp()
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2']); bench.start(d); time.sleep(1); ui(d, shots); bench.stop()
        if not fails:
            l = Live(sys.argv[1], tempfile.mkdtemp(), ear=HERE + '/RateEar.swift')
            far = subprocess.Popen([l.d + '/AAM Ear.app/Contents/MacOS/arkaudiod', 'listen'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
            h = json.loads(far.stdout.readline()); check('error' not in h, 'the listener hears BlackHole 16ch', h); tone(l, far)
    except (Exception, SystemExit) as e: check(False, 'the test ran to its end', repr(e))
    finally:
        if far: far.stdin.close(); far.wait(5)
        (l.close(), check(l.kept, 'his own preferences are untouched')) if l else bench.stop()
        for u, v in at0.items(): mac(u, v['rate'])
        check(all(mac(u)['rate'] == v['rate'] for u, v in at0.items()), 'both BlackHoles have their old rates back'); check(mac('defaults') == his, 'his input and output, and their rates, are as before', (his, mac('defaults')))
        shutil.rmtree(d, ignore_errors=True); shutil.rmtree(T, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
