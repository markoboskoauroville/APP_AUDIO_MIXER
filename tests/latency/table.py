#!/usr/bin/env python3
"""The measurement behind Low / Mid / High (docs/v71/TABLE.md): each block on real CoreAudio (live.py), a heavy chain that runs at full cost while the
sine passes it whole (every plug-in bypassed: the app's bypass keeps the plug-in running).   table.py <AAM.app> <seconds> <blocks,..> [light | plug-in,plug-in]"""
import sys, tempfile
from live import *
l = Live(sys.argv[1], tempfile.mkdtemp())
try:
    r = l.tap(); assert r.get('ok'), r
    chain = PLUGS if len(sys.argv) < 5 else [] if sys.argv[4] == 'light' else sys.argv[4].split(','); got = l.add(chain) if chain else []; i = l.strip()['id']
    for k in range(len(got)): call('/fx', {'app': i, 'index': k, 'do': 'bypass'})
    print('chain:', got or 'none', '| load of the Mac:', os.getloadavg()[0])
    print('block | sound breaks | gaps counted | late blocks | busiest | round trip samples, ms | cpu % | own misses')
    for f in map(int, sys.argv[3].split(',')):
        l.tap(frames=f); r = l.run(float(sys.argv[2])); a = r['app']; w = r['latency'][0][0] if r['latency'] else 0
        print(f"{l.strip()['debug']['out_bytes'] // 8:5} | {r['breaks']:4} | {a['dropouts']:4} | {a['late']:4} | {a['busiest']:.2f} | {w} = {w * 1000 / r['rate']:.1f} | {r['cpu']:.1f} | {r['own_misses']} | peak {r['peak']:.4f}", flush=True)
    print('rack bad', l.strip()['rack']['bad'])
finally: l.close(); print('his preferences untouched:', l.kept)
