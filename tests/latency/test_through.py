#!/usr/bin/env python3
"""v91 (AAM-N2): the ms behind High is the REAL way of a click through the mixer (delay.py measures it), within 1 ms, in Low, Mid and High; the
samples before the slash stay the buffer. BlackHole 2ch only, nothing on a speaker.   test_through.py <AAM.app>      exit 0 = green, v90 is red."""
import sys, tempfile
from live import *
from delay import way
bad = 0
def check(ok, what, seen=''):
    global bad; bad += not ok; print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
l = Live(sys.argv[1], tempfile.mkdtemp())
try:
    alone, r = way(l); hz = r['rate']; call('/bench/live', {'readout': 'BlackHole2ch_UID'})
    assert l.tap().get('ok'), 'no strip'
    for m in ('low', 'mid', 'high', 'mid', 'low'):
        call('/latency', {'mode': m}); n, r = way(l); real = (n - alone) * 1000 / hz; x = call('/latency'); u = call('/ui').get('latency_text') or {}
        buf = l.strip()['debug']['out_bytes'] // 8
        check(abs((x.get('through_ms') or -99) - real) <= 1, f'{m}: GET /latency through_ms {x.get("through_ms")} is the click, {n - alone} samples = {real:.2f} ms', x)
        check(abs((x.get('through_frames') or -9999) - (n - alone)) <= hz / 1000, f'{m}: through_frames {x.get("through_frames")} too', x)
        check(u.get('text') == x.get('shown') == f"{buf} / {x.get('through_ms') or 0:.1f} ms" and abs(float(u['text'].split('/')[1].split()[0]) - real) <= 1, f'{m}: the window shows {u.get("text")}: {buf} samples in the buffer, the click\'s ms', (u, real))
        check((x.get('shown_frames'), x.get('frames')) == (buf, buf) and abs(x.get('shown_ms', -9) - buf * 1000 / hz) < 0.05, f'{m}: the old fields stay: frames, shown_frames, shown_ms (one buffer)', x)
finally: l.close()
check(l.kept, 'his own preferences are untouched')
print('GREEN' if not bad else f'RED: {bad} failed'); sys.exit(bad > 0)
