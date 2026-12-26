import json, math, sys, time, urllib.request
N = 'AAM Place'; bad = []
def call(p, b=None): return json.load(urllib.request.urlopen(urllib.request.Request('http://127.0.0.1:8855' + p, data=b and json.dumps(b).encode(), headers={'Content-Type': 'application/json'}), timeout=5))
def app(): return next((a for a in call('/apps')['apps'] if a['name'] == N), None)
def until(f, s=5):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
def check(c, what, got): print('ok   ' if c else 'FAIL ', what, got); c or bad.append(what)
def seen():
    time.sleep(0.7); r = [app()['rack']['peak_in'] for _ in range(15)]; return round(20 * math.log10(max(max(r), 1e-9)), 2)
if not until(app): print('no strip for the player'); sys.exit(1)
call('/fx', {'app': N, 'add': 'AULowpass'}); until(lambda: app()['fx']); call('/set', {'app': N, 'db': -12})
pre = seen(); r = call('/rack', {'app': N, 'fader': 'post'}); post = seen(); raw = 20 * math.log10(app()['debug']['raw_peak']); a = app()
check(abs(pre - raw) < 0.3, 'PRE: the plug-in sees the app\'s own level, dB', (round(raw, 2), pre))
check(abs(post - pre + 12) < 0.3, 'POST: it sees 12 dB less', post); check(a['rack']['bad'] == 0 and not a['error'], 'no error in the rack', a['rack']['ok'])
call('/fx', {'app': N, 'index': 0, 'do': 'remove'}); until(lambda: not app()['fx']); call('/rack', {'app': N, 'fader': 'post'})
call('/fx', {'app': N, 'add': 'AULowpass'}); until(lambda: app()['fx']); later = seen()
check(app()['rack_fader'] == 'post' and abs(later - pre + 12) < 0.3, 'POST set on an empty rack: the plug-in added later sees 12 dB less', later)
call('/rack', {'app': N, 'fader': 'pre'}); call('/fx', {'app': N, 'index': 0, 'do': 'remove'}); call('/set', {'app': N, 'db': 0}); time.sleep(0.8)
print('strip gone', until(lambda: not app(), 20)); print('RED' if bad else 'GREEN'); sys.exit(bool(bad))
