#!/usr/bin/env python3
"""v89 (AAM-N1): the REAL way of a click, beside the ms the window shows. BlackHole 2ch only, nothing on a speaker, no plug-in.
The ear plays one pulse a second into the device and hears the device: alone first (the device's own way), then with the mixer's strip
tapping it (app -> tap -> mixer -> device).   delay.py <AAM.app>"""
import sys, tempfile, time
from live import *
def way(l, s=6, settle=2.0, least=0.04):
    time.sleep(settle); l.tell('mark'); time.sleep(s); r = l.read()
    assert r['peak'] > least and r['latency'], ('no signal', r)             # the signal is alive
    n, hits = r['latency'][0]; assert hits >= s - 2, ('the pulse does not stand still', r['latency'])
    return n, r
if __name__ == '__main__':
    l = Live(sys.argv[1], tempfile.mkdtemp())
    try:
        alone, r = way(l); hz = r['rate']
        print(f"alone (no mixer): {alone} samples = {alone * 1000 / hz:.2f} ms at {hz:.0f} Hz, the player's own block {r['block']}; peak {r['peak']:.3f}")
        assert l.tap().get('ok'), 'no strip'
        print('mode | shown | click through the mixer, whole | minus the way alone | minus shown ms')
        for m in ('low', 'mid', 'high'):
            call('/latency', {'mode': m}); n, r = way(l); got = l.strip()['debug']['out_bytes'] // 8
            x = call('/latency'); ms = x['frames'] * 1000 / hz; add = (n - alone) * 1000 / hz
            print(f"{m:4} | {got} / {got * 1000 / hz:.1f} ms | {n} = {n * 1000 / hz:.2f} ms | {n - alone} = {add:.2f} ms | {add - got * 1000 / hz:+.2f}   breaks {r['breaks']}", flush=True)
        call('/latency', {'mode': 'mid'})
    finally: l.close(); print('his preferences untouched:', l.kept)
