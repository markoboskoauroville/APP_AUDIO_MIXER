#!/usr/bin/env python3
"""v86 (AAM-D2): a plug-in that is off sleeps. Marko, 27.12.2026: "they should release all processing power. They are not just bypassed. They are
basically sleeping." On the bench, real plug-ins: the process's CPU with a heavy one on, off and removed; the sine through every switch; the
latency and the settings on, asleep and on again.      test_sleep.py <AAM.app>      exit 0 = green.  v85 is red."""
import os, sys, time, shutil, tempfile, subprocess, base64, plistlib
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
A, LIMIT = 'bench.0', 2.0                    # LIMIT: points of one core that a sleeping plug-in may cost over a removed one
HEAVY = ('Clarity Vx Pro (s)', 'Gullfoss Master')
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=10):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.05)
    return bool(f())
def strip(): return call('/apps')['apps'][0]
def fx(i=0): return strip()['fx'][i]
def renders(i=0): return (strip()['rack'].get('renders') or [None] * 9)[i]
def do(what, i=0, **k): return call('/fx', {'app': A, 'index': i, 'do': what, **k})
def cpu():
    p = open(bench.PIDF).read(); s = 0
    for x in subprocess.run(['ps', '-o', 'time=', '-p', p], capture_output=True, text=True).stdout.strip().split(':'): s = s * 60 + float(x)
    return s
def share(sec=4):
    a, t = cpu(), time.time(); time.sleep(sec); return 100 * (cpu() - a) / (time.time() - t)
def state(i=0):
    r = call('/bench/state', {'app': A, 'index': i}); return plistlib.loads(base64.b64decode(r['state'])) if r.get('state') else None
def add(n):
    k = len(strip()['fx']); call('/fx', {'app': A, 'add': n}); return until(lambda: len(strip()['fx']) == k + 1, 30)
def listen(sec, during=None):
    call('/bench/audio', {'reset': True}); (during or (lambda: None))(); time.sleep(sec); return call('/bench/audio')
def asleep(want=True): return until(lambda: fx().get('asleep') is want, 5)

def heavy(n, empty):
    if not add(n): return print('skip  ' + n + ' is not on this Mac')
    do('close'); time.sleep(1.5); before, lat, on = state(), (fx().get('latency'), strip()['rack'].get('latency')), share()
    dry = 0.1 * 0.0576                                        # the largest step of the bench's own sine: 440 Hz at 0.1, 48 kHz
    a = listen(0.8, lambda: do('bypass')); check(a['bad'] == 0 and a['strips'][A]['step'] <= dry * 1.05, f'{n}: going off makes no step ({a["strips"][A]["step"]:.5f}, the sine alone {dry:.5f})', a)
    check(asleep(), f'{n}: off = asleep', fx()); off, r0 = share(), renders(); time.sleep(0.3)
    check(r0 is not None and renders() == r0, f'{n}: its render is not called', r0)
    check(off <= empty + LIMIT, f'{n}: CPU on {on:.1f} %, off {off:.1f} %, removed {empty:.1f} % (limit removed + {LIMIT})')
    check(lat[0] is not None and (fx()['latency'], strip()['rack']['latency']) == lat, f'{n}: latency the same on and off: {lat}', fx())
    check(before is not None and state() == before, f'{n}: settings the same while it sleeps')
    a = listen(1.5, lambda: do('bypass')); check(a['bad'] == 0 and a['strips'][A]['step'] <= dry * 1.05, f'{n}: coming on makes no step ({a["strips"][A]["step"]:.5f})', a)
    print(f'      {n}: started again in {fx().get("wake_ms")} ms; longest gap of the bench {a["longest_gap_ms"]:.1f} ms')
    check(fx().get('asleep') is False and (renders() or 0) > (r0 or 0), f'{n}: on = it runs', (fx(), renders()))
    check(state() == before and (fx()['latency'], strip()['rack']['latency']) == lat, f'{n}: settings and latency the same after off and on')
    do('remove'); time.sleep(0.3)

def main(d):
    empty = share()
    for n in HEAVY: heavy(n, empty)
    # a plug-in that lets the sine through: no gap, however the switch is flipped
    add('AULowpass'); do('window'); time.sleep(0.8); a = listen(0.6); own, low = a['strips'][A]['step'], a['quietest_block']
    def flips(wait, k):
        for _ in range(k): do('bypass'); time.sleep(wait)
    for wait, k in ((0.7, 4), (0.09, 12), (0.33, 6)):
        a = listen(0.3, lambda: flips(wait, k)); check(a['bad'] == 0 and a['strips'][A]['step'] <= own * 1.05 and a['quietest_block'] >= low * 0.97, f'{k} switches {wait} s apart: no step, no gap (step {a["strips"][A]["step"]:.5f} of {own:.5f}, quietest {a["quietest_block"]:.4f} of {low:.4f})', a)
    check(fx()['bypass'] is False and fx()['window'] is True and fx()['open'] is True, 'its window stayed open through the switches', fx())
    do('bypass'); check(asleep() and fx()['window'] is True, 'and while it sleeps')
    # the whole rack out: all asleep; one that is off itself sleeps on when the rack comes back
    add('AUHipass'); call('/rack', {'app': A, 'bypass': True}); check(until(lambda: all(f.get('asleep') for f in strip()['fx'])), 'the whole rack out: every plug-in sleeps', strip()['fx'])
    call('/rack', {'app': A, 'bypass': False}); time.sleep(0.6); check([f.get('asleep') for f in strip()['fx']] == [True, False], 'the rack back in: only the one that is on wakes', strip()['fx'])
    # a chain rebuilt around a sleeper leaves it asleep; a removed sleeper comes back
    do('up', 1); time.sleep(0.6); check([(f['name'], f.get('asleep')) for f in strip()['fx']] == [('AUHipass', False), ('AULowpass', True)] and not strip()['fx_error'], 'moved: it sleeps on', strip()['fx'])
    do('remove', 1); call('/fx', {'app': A, 'do': 'undo'}); do('bypass', 1); time.sleep(0.5); check(fx(1).get('asleep') is False and strip()['rack']['bad'] == 0, 'removed, taken back and switched on: it runs', fx(1))
    do('bypass', 1); time.sleep(0.6); bench.stop(clean=False); bench.start(d); until(lambda: len(strip()['fx']) == 2)
    check(until(lambda: [f.get('asleep') for f in strip()['fx']] == [False, True]), 'after a restart: the one that is off sleeps', strip()['fx'])
    a = listen(0.8, lambda: do('bypass', 1)); check(a['bad'] == 0 and fx(1).get('asleep') is False and a['strips'][A]['step'] <= own * 1.05, 'and wakes without a step', a)

if __name__ == '__main__':
    d = tempfile.mkdtemp()
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '1'])
        bench.start(d); time.sleep(2); main(d)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
