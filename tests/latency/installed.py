import json, sys, time, urllib.request
bad = []
def call(p, b=None): return json.load(urllib.request.urlopen(urllib.request.Request('http://127.0.0.1:8855' + p, data=b and json.dumps(b).encode(), headers={'Content-Type': 'application/json'}), timeout=5))
def app(): return next((a for a in call('/apps')['apps'] if a['name'] == 'AAM Lat'), None)
def check(c, what, got): print('ok   ' if c else 'FAIL ', what, got); c or bad.append(what)
def state(): return {a['id']: (a['db'], a['mute'], a['out'], a['rack_fader'], a['rack_bypass'], [f['name'] for f in a['fx']]) for a in call('/apps')['apps'] if a['name'] != 'AAM Lat'}, call('/status')['master']['db']
t = time.time()
while not app() and time.time() - t < 8: time.sleep(0.1)
if not app(): print('no strip for the player'); sys.exit(1)
time.sleep(1); mine, was = call('/latency')['mode'], state()
try:
    for k in range(24): call('/latency', {'mode': ('low', 'high', 'mid')[k % 3]}); time.sleep(0.05 if k < 12 else 0.2)
    check(state() == was and not app()['error'], '24 quick switches: alive, faders and racks as before', '')
    for m in ('low', 'mid', 'high'):
        call('/latency', {'mode': m}); time.sleep(1.5); call('/latency', {'reset': True}); time.sleep(8); r = call('/latency'); a = app()
        check(a['debug']['out_bytes'] == r['modes'][m] * 8 and r['dropouts'] == 0 and a['debug']['raw_peak'] > 0, f"{m} on {a['plays_to'].strip()}: blocks of {a['debug']['out_bytes'] // 8}, dropouts {r['dropouts']}, busiest {r['busiest']}", '')
finally: call('/latency', {'mode': mine}); print('his setting again:', call('/latency')['mode'])
print('RED' if bad else 'GREEN'); sys.exit(bool(bad))
