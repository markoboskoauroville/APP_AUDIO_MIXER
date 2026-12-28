#!/usr/bin/env python3
"""v92 (AAM-N3): what each part adds to the way of a click, alone: MASTER's bus, a plug-in (on, off, rack Out), the converter. BlackHole only.
   parts.py <AAM.app> [bus] [plugin] [convert]"""
import os, sys, tempfile
from live import *
from delay import way
MODES = ('low', 'mid', 'high'); BH2, BH16 = 'BlackHole2ch_UID', 'BlackHole16ch_UID'
ZERO = 'AUParametricEQ'          # flat as it comes, no delay (a high-pass would take the 440 Hz away)
def effect(want):
    """a plug-in that is installed: the first of the names the app offers"""
    have = [e['name'] if isinstance(e, dict) else e for e in call('/effects')['effects']]
    return next((h for w in want for h in have if w.lower() in h.lower()), None)
def add(i, name):
    k = len(rack(i)[0]); call('/fx', {'app': i, 'add': name})
    assert until(lambda: len(rack(i)[0]) == k + 1, 40), f'{name} did not load in {i}'
    call('/fx', {'app': i, 'index': k, 'do': 'close'})
def rack(i):
    r = call('/status')['master']['rack'] if i == 'master' else next(a for a in call('/apps')['apps'] if a['id'] == i)
    return r['fx'], r['rack']
if __name__ == '__main__':
    what = sys.argv[2:] or ['bus', 'plugin', 'convert']
    for w in what:
        if w == 'convert': os.environ['EAR_HEAR'] = BH16; os.environ['EAR_SEE'] = '0.0005'
        l = Live(sys.argv[1], tempfile.mkdtemp())
        try:
            print(w, call('/bench/live', {'readout': BH2}), 'effects:', effect([ZERO]), effect(['Gullfoss Master', 'Gullfoss']))
            if w == 'convert':
                print(l.tap(out=BH16)); time.sleep(1); print(l.strip()['rates'])
                for m in MODES:
                    call('/latency', {'mode': m}); n, r = way(l, 6, 4, 0.001); call('/bench/look', {'pids': [l.ear.pid]}); a = l.strip()['rates']; x = call('/latency')
                    print(f"  {m}: click {n * 1000 / r['rate']:.2f} ms ({r['latency'][:3]}), app through {x['through_ms']:.2f}, converter says {a['delay_ms']}", flush=True)
                continue
            assert l.tap().get('ok'); i = l.strip()['id']; base = {}
            for m in MODES: call('/latency', {'mode': m}); base[m] = way(l)[0]
            print('  strip alone:', base, flush=True)
            if w == 'bus':
                add('master', effect([ZERO])); print(call('/bench/live', {'master': BH2}), rack('master')[1])
                for turn in range(2):
                    for m in MODES:
                        call('/latency', {'mode': m}); n, r = way(l); print(f"  {m}: bus adds {n - base[m]} samples (rack latency {rack('master')[1]['latency']}) {r['latency'][:2]} peak {r['peak']:.3f}", flush=True)
            else:
                call('/latency', {'mode': 'mid'}); add(i, effect(['Gullfoss Master', 'Gullfoss']))
                def show(t): n, r = way(l); f, k = rack(i); print(f"  {t}: adds {n - base['mid']}, rack latency {k['latency']}, asleep {[x.get('asleep') for x in f]} {r['latency'][:2]}", flush=True)
                show('on'); call('/fx', {'app': i, 'index': 0, 'do': 'bypass'}); show('off (asleep)')
                call('/fx', {'app': i, 'index': 0, 'do': 'bypass'}); show('on again'); call('/rack', {'app': i, 'bypass': True}); show('rack Out')
        finally: l.close(); os.environ.pop('EAR_HEAR', None); print('his preferences untouched:', l.kept, flush=True)
