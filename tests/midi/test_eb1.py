#!/usr/bin/env python3
"""AAM-EB1 (v107): see run.sh. In map mode the MIDI number of DUCK DEPTH (E16/2) covers no letter of its label or its value, at any width.
  test_eb1.py <AAM.app> [picture folder]      v106 is red."""
import os, sys, time, shutil, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, picture
def over(a, b): return a[0] < b[0] + b[2] - 0.5 and b[0] < a[0] + a[2] - 0.5 and a[1] < b[1] + b[3] - 0.5 and b[1] < a[1] + a[3] - 0.5
def boxes(): return call('/ui')['duck_boxes']
def main(application, shots):
    d = tempfile.mkdtemp()
    try:
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        post(do='mode', on=True)
        for tag, m in (('e16', dict(e16=2)), ('the widest number', dict(channel=16, cc=127))):
            r = post(do='map', control='duckdepth', **m); check(r.get('ok') is True, 'map duck depth: ' + tag, r)
            for w in (520, 640, 900, 1100, 1300, 1500, 1570):
                call('/bench/size', {'w': w, 'h': 760}); time.sleep(0.8)
                until(lambda: 'number.elsewhere' in boxes()); b = boxes(); n = b.get('number.elsewhere')
                ok = bool(n and b.get('label') and b.get('value')) and not over(n, b['label']) and not over(n, b['value'])
                check(ok, f'{tag}, {w} wide ({call("/ui")["window"]}): the number covers no letter', b)
                if tag == 'e16': picture((shots or d) + f'/duck_{w}.png')
        post(do='mode', on=False); time.sleep(0.8)
        check('number.elsewhere' not in boxes(), 'map mode off: no number', boxes())
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
