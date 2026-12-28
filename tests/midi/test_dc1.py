#!/usr/bin/env python3
"""AAM-DC1 (v108): see run.sh. In map mode no MIDI number on a drawer card covers its order number or a letter of its name, at any width.
  test_dc1.py <AAM.app> [picture folder]      v107 is red."""
import os, sys, time, shutil, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, ident, picture, A
def over(a, b): return a[0] < b[0] + b[2] - 0.5 and b[0] < a[0] + a[2] - 0.5 and a[1] < b[1] + b[3] - 0.5 and b[1] < a[1] + a[3] - 0.5
FX = ('AUHipass', 'AULowpass')
def cards(): return call('/ui')['card_boxes']
def fx(): return next(a for a in call('/apps')['apps'] if a['name'] == A)['fx']
def main(application, shots):
    d = tempfile.mkdtemp()
    try:
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        a = ident()
        for k, u in enumerate(FX): call('/fx', {'app': a, 'add': u}); until(lambda: len(fx()) == k + 1, 20)
        call('/ui', {'panel': A}); time.sleep(1)
        post(do='mode', on=True)
        for tag, m in (('e16', dict(e16=2, push=True)), ('the widest number', dict(channel=16, cc=127))):
            for k in range(len(FX)):
                r = post(do='map', control=f'{a}.fx.{k}', **(m if 'channel' not in m else dict(m, cc=127 - k))); check(r.get('ok') is True, f'map plug-in {k + 1}: {tag}', r)
                m = dict(m, e16=3) if 'e16' in m else m
            for w, side in ((900, 500), (1210, 500), (1570, 700), (1570, 1000)):
                call('/bench/size', {'w': w, 'h': 760}); call('/ui', {'mixer_width': w - side}); time.sleep(1.2)
                until(lambda: all('number.elsewhere' in c for c in cards())); bs = cards()
                for k, b in enumerate(bs):
                    n = b.get('number.elsewhere')
                    ok = bool(n and b.get('order') and b.get('name')) and not over(n, b['order']) and not over(n, b['name'])
                    check(ok, f'{tag}, {w} wide, card {k + 1} ({call("/ui")["window"]}): the number covers neither the order number nor the name', b)
                check(len(bs) == len(FX), 'a card for each plug-in', bs)
                picture((shots or d) + f'/card_{"e16" if "e16" in m else "wide"}_{w}_{side}.png')
        post(do='mode', on=False); time.sleep(0.8)
        check(all('number.elsewhere' not in c for c in cards()), 'map mode off: no number', cards())
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
