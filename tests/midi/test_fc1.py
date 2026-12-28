#!/usr/bin/env python3
"""AAM-FC1 (v109): see run.sh. In map mode the MIDI number of a mapped fader covers no mark of its scale, at any width, high or low.
  test_fc1.py <AAM.app> [picture folder]      v108 is red."""
import os, sys, time, shutil, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, ident, picture, A, B
def over(a, b): return a[0] < b[0] + b[2] - 0.5 and b[0] < a[0] + a[2] - 0.5 and a[1] < b[1] + b[3] - 0.5 and b[1] < a[1] + a[3] - 0.5
def boxes(i): return call('/ui')['fader_boxes'].get(i, {})
def main(application, shots):
    d = tempfile.mkdtemp()
    try:
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        ids = (ident(A), ident(B), 'master')
        post(do='mode', on=True)
        for tag, maps in (('e16', [dict(e16=12), dict(e16=9), dict(e16=16)]), ('the widest numbers', [dict(channel=16, cc=127), dict(channel=16, cc=126), dict(channel=16, cc=125)])):
            for i, m in zip(ids, maps):
                r = post(do='map', control=i, **m); check(r.get('ok') is True, f'map {i}: {tag}', r)
            for w, h in ((520, 760), (640, 760), (900, 760), (1100, 760), (1300, 760), (1500, 760), (1570, 760), (1570, 1000), (900, 500)):
                call('/bench/size', {'w': w, 'h': h}); time.sleep(0.8)
                until(lambda: all('number.fader' in boxes(i) for i in ids))
                for i in ids:
                    b = boxes(i); n = b.get('number.fader'); marks = {k: v for k, v in b.items() if k.startswith('mark.')}
                    hit = [k for k, v in marks.items() if n and over(n, v)]
                    check(bool(n) and len(marks) == 8 and not hit, f'{tag}, {w}x{h}, {i}: the number covers no mark', (hit, n, len(marks)))
                    part = b.get('place') or b.get('in')      # the row above the fader
                    if n and part: check(not over(n, part), f'{tag}, {w}x{h}, {i}: nor the row above the fader', (n, part))
                if tag == 'e16' and (w, h) in ((1570, 760), (900, 500)): picture((shots or d) + f'/fader_{w}x{h}.png')
        post(do='mode', on=False); time.sleep(0.8)
        check(not any('number.fader' in boxes(i) for i in ids), 'map mode off: no number', [boxes(i) for i in ids])
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
