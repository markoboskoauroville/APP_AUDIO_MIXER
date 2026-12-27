#!/usr/bin/env python3
"""v87 (AAM-IO3): In is out: every plug-in shows off, and a click on ONE turns on that one alone and the rack comes In by itself.
Marko, 27.12.2026: "I can still click on any plug-in and enable only that one ... it automatically comes on when I click any of the plug-ins,
for only that one selected." Bench copy, three real plug-ins, a sine nobody hears; clicked in the strip, in the drawer and by POST /fx.
  test_alone.py <AAM.app> [picture folder]      exit 0 = green.  v86 is red."""
import os, sys, time, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
APP, FX = 'Google Chrome', ('AUHipass', 'AUDistortion', 'AULowpass')
IDS = {APP: 'bench.0', 'MASTER': 'master'}
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=4):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def rack(n): return call('/status')['master']['rack'] if n == 'MASTER' else next(a for a in call('/apps')['apps'] if a['name'] == n)
def out(n): r = rack(n); return r['bypass'] if n == 'MASTER' else r['rack_bypass']
def own(n): return [not f['bypass'] for f in rack(n)['fx']]
def ui(n):
    """what is drawn: In, and which plug-ins are shown on and heard, in the strip and in the drawer"""
    u = call('/ui'); s = {x['name']: x for x in u['slots'] if x['app'] == n}; c = {x['name']: x for x in u['cards']}
    return {'in': next(r for r in u['racks'] if r['app'] == n)['in']['on'], 'strip': [s[f]['on'] for f in FX], 'drawer': [c[f]['on'] for f in FX],
            'heard': [s[f]['heard'] for f in FX], 'grey': [max(s[f]['lamp']) - min(s[f]['lamp']) < 0.01 and max(s[f]['fill']) - min(s[f]['fill']) < 0.01 for f in FX]}
def want(on, i=True): return {'in': i, 'strip': on, 'drawer': on, 'heard': on, 'grey': [not v for v in on]}
def shows(n, on, i, what):
    seen = {}
    def right(): seen.clear(); seen.update(ui(n)); return seen == want(on, i)
    check(until(right), f'{n}, {what}: In {"in" if i else "out"}, on: {[f for f, v in zip(FX, on) if v] or "none"}', seen)
def level():
    """the loudest sample that leaves the strip"""
    time.sleep(0.9); call('/bench/audio', {'reset': True}); time.sleep(0.6); return call('/bench/audio')['strips']['bench.0']['out']
def sounds(n, on, what):
    if n != APP: return                                      # MASTER's own rack carries no sound on the bench
    v, w = level(), LEVEL[tuple(on)]; check(abs(v - w) <= max(0.0005, 0.02 * w), f'{n}, {what}: the sine leaves at {v:.5f} (that chain alone {w:.5f})', LEVEL)
def asleep(n, on, what): check(until(lambda: [f['asleep'] for f in rack(n)['fx']] == [not v for v in on]), f'{n}, {what}: the ones that are off sleep', rack(n)['fx'])
def rackout(n, v): call('/rack', {'app': IDS[n], 'bypass': v}); time.sleep(0.3)
def setown(n, on):
    """the switches put as asked, with the rack in"""
    rackout(n, False)
    for i, v in enumerate(on):
        if own(n)[i] is not v: call('/fx', {'app': IDS[n], 'index': i, 'do': 'bypass'})
    time.sleep(0.2)
def buttons(): return call('/ui')['buttons']['front']
def slot(n, i, count=1):
    s = next(s for s in call('/ui')['front'] if s['name'] == n)
    b = next(b for b in buttons() if b['id'] == 'macwindow' and FX[i] in b['title'] and s['x'] < b['x'] < s['x'] + s['w'])
    call('/bench/click', {'x': b['x'] + 40, 'y': b['y'], 'count': count}); time.sleep(0.7)
def power(n, i):
    bs = buttons(); o = next(b for b in bs if b['id'] == 'plugin-open' and FX[i] in b['title'])
    b = next(b for b in bs if b['id'] == 'power' and abs(b['y'] - o['y']) < 4); call('/bench/click', {'x': b['x'], 'y': b['y']}); time.sleep(0.7)
def button(n): b = next(b for b in buttons() if b['id'] == 'rack-in.' + IDS[n]); call('/bench/click', {'x': b['x'], 'y': b['y']}); time.sleep(0.7)
WAYS = {'a click in the strip': slot, 'a click in the drawer': power, 'POST /fx': lambda n, i: (call('/fx', {'app': IDS[n], 'index': i, 'do': 'bypass'}), time.sleep(0.3))}
LEVEL = {}
ALL, NONE = [True] * 3, [False] * 3

def main(shots, d):
    call('/ui', {'drawer': True}); call('/bench/size', {'w': 1100, 'h': 760}); time.sleep(1)
    for n in (APP, 'MASTER'):
        for k, u in enumerate(FX): call('/fx', {'app': IDS[n], 'add': u}); until(lambda: len(own(n)) == k + 1, 20)
        call('/ui', {'panel': n}); time.sleep(1)
        for i, c in enumerate(rack(n)['fx']):
            if c['open']: call('/fx', {'app': IDS[n], 'index': i, 'do': 'toggle'})
        time.sleep(0.5)
        if n == APP:
            for k in range(8): on = [bool(k & 1), bool(k & 2), bool(k & 4)]; setown(n, on); LEVEL[tuple(on)] = level()
            print('info  levels', {'+'.join(f for f, v in zip(FX, k) if v) or 'none': round(v, 5) for k, v in LEVEL.items()})
        for how, do in WAYS.items():
            setown(n, ALL); shows(n, ALL, True, how + ', at the start')
            button(n); shows(n, NONE, False, how + ', (1) In clicked out'); asleep(n, NONE, how + ', (1)'); sounds(n, NONE, how + ', (1)')
            if shots and how == 'a click in the strip': bench.shot(f'{shots}/{IDS[n]}_1_out.png')
            on = [False, True, False]; do(n, 1); shows(n, on, True, how + ', (2) one clicked'); check(own(n) == on and not out(n), f'{n}, {how}, (2): the saved switches say the same', (own(n), out(n)))
            asleep(n, on, how + ', (2)'); sounds(n, on, how + ', (2)')
            if shots and how == 'a click in the strip': bench.shot(f'{shots}/{IDS[n]}_2_one.png')
            on = [False, True, True]; do(n, 2); shows(n, on, True, how + ', (3) a second one'); sounds(n, on, how + ', (3)')
            button(n); shows(n, NONE, False, how + ', (4) out again'); sounds(n, NONE, how + ', (4)')
            button(n); shows(n, on, True, how + ', (4) In by hand: the ones from before the Out'); sounds(n, on, how + ', (4) In by hand')
            # one that was off itself before the Out comes on just the same
            button(n); do(n, 0); on = [True, False, False]; shows(n, on, True, how + ', one that was off before the Out'); sounds(n, on, how + ', that one')
        # a double click opens the window and leaves the rack as it was: out, with its memory
        setown(n, [True, True, False]); rackout(n, True); slot(n, 1, 2)
        shows(n, NONE, False, 'a double click while out'); check(own(n) == [True, True, False] and len(call('/ui')['windows']) == 1, f'{n}: it opens the window, the switches stay', (own(n), call('/ui')['windows']))
        call('/fx', {'app': IDS[n], 'index': 1, 'do': 'close'})
        slot(n, 2); shows(n, [False, False, True], True, 'and one click after it'); slot(n, 2); shows(n, NONE, True, 'clicked off: the rack stays in')
        slot(n, 1, 2); shows(n, NONE, True, 'a double click while in'); call('/fx', {'app': IDS[n], 'index': 1, 'do': 'close'}); time.sleep(0.6)
    rackout('MASTER', True); check(not out(APP), 'one rack does not move the other'); call('/ui', {'panel': APP}); time.sleep(0.5)
    setown(APP, ALL); rackout(APP, True); slot(APP, 1); time.sleep(0.5)
    bench.stop(clean=False); bench.start(d); until(lambda: len(own(APP)) == 3 and len(own('MASTER')) == 3, 30); call('/ui', {'drawer': True, 'panel': APP}); time.sleep(1.5)
    shows(APP, [False, True, False], True, 'after a restart'); sounds(APP, [False, True, False], 'after a restart')

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(shots, d)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
