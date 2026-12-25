#!/usr/bin/env python3
"""reads the installed mixer while tests/live/run.sh plays: the strip's tap runs, its meter moves, MASTER's rack passes the sound"""
import json, time, urllib.request, sys
g = lambda p: json.load(urllib.request.urlopen('http://127.0.0.1:8855' + p, timeout=5))
end = time.time() + 8; calls = []; meter = raw = out = 0; ok = []; r = {}
while time.time() < end:
    a = next((a for a in g('/apps')['apps'] if a['name'] == 'AAM Tone'), None); s = g('/status'); r = s['master']['rack']
    if a: calls.append(a['debug']['calls']); meter = max(meter, *a['meter']); raw = max(raw, a['debug']['raw_peak'])
    out = max(out, r['rack']['peak_out']); ok.append(r['rack']['ok']); time.sleep(0.05)
bad = []
def check(c, what, got):
    print('ok   ' if c else 'FAIL ', what, got); c or bad.append(what)
check(len(calls) > 1 and calls[-1] > calls[0], 'the tap of the strip runs: calls', (calls[:1], calls[-1:]))
check(meter > 0.3, 'the strip meter moves', round(meter, 2))
if r['fx']:
    check(ok[-1] > ok[0] and r['rack']['bad'] == 0 and not r['error'], 'the rack of MASTER runs', (ok[-1] - ok[0], r['rack']['bad'], r['error']))
    check(out > raw / 4, 'the speech comes out of the rack of MASTER: in, out', (round(raw, 4), round(out, 4)))
print('v', s['version'], [(f['name'], 'bypass' if f['bypass'] else 'on') for f in r['fx']]); print('RED' if bad else 'GREEN'); sys.exit(bool(bad))
