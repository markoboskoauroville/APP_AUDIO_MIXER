#!/usr/bin/env python3
"""v84 (AAM-OR1): the strip and the side drawer (Mantra PatchWork) list the plug-ins of a rack in the same order from top to bottom, read from
where they are DRAWN (GET /ui: racks.slots y, cards in_window), after add, reorder from either side, remove, undo and a restart. The signal
order stays the strip's, from the fader up: shown by the level that leaves the rack, which differs with the order of a filter and a distortion.
  test_order.py <AAM.app> [picture folder]      exit 0 = green.  v83 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
APP, HP, DIST, LP = 'Google Chrome', 'AUHipass', 'AUDistortion', 'AULowpass'
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=6):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def rect(s): return [float(v) for v in re.findall(r'-?[\d.]+', s)]
def strip(): return next(a for a in call('/apps')['apps'] if a['name'] == APP)
def signal(): return [f['name'] for f in strip()['fx']]
def fx(do, i): return call('/fx', {'app': APP, 'index': i, 'do': do})
def in_strip():
    """top to bottom; the strip's own y runs down"""
    r = next(r for r in call('/ui')['racks'] if r['app'] == APP)
    return [s['name'] for s in sorted(r['slots'], key=lambda s: s['y']) if not s['empty']]
def cards(): return sorted(call('/ui')['cards'], key=lambda c: -(rect(c['in_window'])[1] + rect(c['in_window'])[3]))      # window points run up
def in_drawer(): return [c['name'] for c in cards()]
def same(what, want=None):
    """want = the signal order, first plug-in first"""
    seen = {}
    def right():
        seen.update(strip=in_strip(), drawer=in_drawer(), signal=signal())
        return len(seen['strip']) > 0 and seen['strip'] == seen['drawer'] and (want is None or seen['signal'] == want)
    check(until(right), what + ': drawer = strip', seen)
    check(seen['strip'] == seen['signal'][::-1], what + ': the signal runs through the strip from the bottom up', seen)
def arrow(name, up):
    """a click on the arrow drawn on the card of that name"""
    c = next(c for c in cards() if c['name'] == name); x, y, w, h = rect(c['in_window']); H = rect(call('/ui')['window'])[1]
    return call('/bench/click', {'x': x + w - 6 - 24 * (3 if up else 2) + 12, 'y': H - (y + h) + 18})
def level():
    time.sleep(1.2); v = []
    for _ in range(8): v.append(strip()['rack']['peak_out']); time.sleep(0.12)
    return round(sorted(v)[len(v) // 2], 4)
def near(a, b): return abs(a - b) <= 0.05 * max(a, b, 1e-6)

def main(shots, d):
    call('/ui', {'panel': APP}); call('/bench/size', {'w': 1100, 'h': 760}); time.sleep(1)
    for k, n in enumerate((HP, DIST, LP)):
        call('/fx', {'app': APP, 'add': n}); until(lambda: len(signal()) == k + 1, 20)
    names = signal(); check(len(names) == 3, 'three plug-ins', names)
    a, b, c = names
    for i in range(3):
        if call('/ui')['cards'][i]['open']: fx('toggle', i)
    time.sleep(0.8); print('info  signal order', names)
    same('added', [a, b, c]); first = level()
    if shots: bench.shot(shots + '/strip_and_drawer_bench.png')
    # from the drawer: the card goes where its arrow points
    was = in_drawer(); arrow(was[1], up=False); until(lambda: in_drawer() != was, 3)
    check(in_drawer() == [was[0], was[2], was[1]], 'drawer, arrow down: the card goes one place down', (was, in_drawer()))
    same('reordered in the drawer, down'); second = level()
    arrow(was[1], up=True); until(lambda: in_drawer() == was, 3)
    check(in_drawer() == was, 'drawer, arrow up: and one place up again', in_drawer()); same('reordered in the drawer, up', [a, b, c])
    arrow(in_drawer()[0], up=True); arrow(in_drawer()[-1], up=False); time.sleep(0.6)
    check(signal() == [a, b, c], 'the top card cannot go up, the lowest cannot go down', signal())
    # the strip's order, set by the route both share (index and up / down follow the signal)
    fx('up', 1); same('reordered by POST /fx up', [b, a, c]); swapped = level()
    print('info  level out of the rack:', {'hp dist lp': first, 'after the arrow': second, 'dist hp lp': swapped})
    check(not near(first, swapped), 'the level tells the two orders apart', (first, swapped))
    fx('down', 0); same('and back by POST /fx down', [a, b, c]); check(near(level(), first), 'the first order sounds as before', first)
    fx('remove', 1); same('one removed', [a, c])
    call('/fx', {'app': APP, 'do': 'undo'}); same('undo', [a, b, c])
    fx('up', 2); same('before the restart', [a, c, b]); time.sleep(1)
    bench.stop(clean=False); bench.start(d); until(lambda: len(signal()) == 3, 30); call('/ui', {'panel': APP}); time.sleep(1)
    same('after a restart', [a, c, b])

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(shots, d)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
