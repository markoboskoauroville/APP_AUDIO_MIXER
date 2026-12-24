#!/usr/bin/env python3
"""v58 (MV1): a process WITHOUT a bundle id (afplay; python3.10 = the voice of langsay) must move its strip's meter.
  voice.py live            the installed mixer: a quiet 1 kHz tone (-40 dB) through afplay, then one langsay line; reads only
  voice.py tap <AAM.app>   a candidate, beside the running mixer: its --taptest mode taps an afplay tone without muting it and plays
                           nothing; no API, no strips, no preferences. Needs the app's own recording permission: sign it "Mantra Apps"."""
import sys, os, json, math, struct, subprocess, tempfile, time, urllib.request, wave
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import push
from push import WS, check, bad

def tone(secs=5):
    f = os.path.join(tempfile.mkdtemp(), 'tone.wav')
    with wave.open(f, 'wb') as v:
        v.setnchannels(2); v.setsampwidth(2); v.setframerate(48000)
        v.writeframes(b''.join(struct.pack('<hh', *[int(327 * math.sin(2 * math.pi * 1000 * i / 48000))] * 2) for i in range(48000 * secs)))
    return f
def one(sid, cmd, secs):
    w = WS('ws://127.0.0.1:8855/ws'); w.wait('state', lambda o: True); t = time.time()
    p = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    a = w.wait('m', lambda o: max(o['s'].get(sid, [0])) > 0, t, secs)
    time.sleep(1.5); fr = [o['s'][sid] for _, o, _ in w.of('m', t) if sid in o['s']]
    d = next((x for x in push.get('http://127.0.0.1:8855', '/apps')['apps'] if x['id'] == sid), {})
    print(f"info  {sid}: {len(fr)} frames, {sum(max(x) > 0 for x in fr)} above 0, top {max([max(x) for x in fr] or [0])}, first after {a - t if a else None} s, calls {d.get('debug', {}).get('calls')}, error {d.get('error')!r}")
    check(a, f'{sid}: the meter is above 0'); p.wait(); w.s.close()
def live():
    print('info  mixer version', push.get('http://127.0.0.1:8855', '/status')['version'])
    one('afplay', ['afplay', tone()], 5)
    one('python3.10', ['langsay', 'en', 'Testing the meter of the voice strip.'], 12)
def tap(app):
    out = os.path.join(tempfile.mkdtemp(), 'tap.json'); p = subprocess.Popen(['afplay', tone(8)]); time.sleep(1)
    subprocess.run(['open', '-n', '-g', '-a', os.path.abspath(app), '--args', '--taptest', str(p.pid), out], check=True)
    for _ in range(60):
        if os.path.exists(out): break
        time.sleep(0.1)
    p.kill(); r = json.load(open(out)) if os.path.exists(out) else {}
    print('info ', r); check(r.get('bundle') == '', 'the process has no bundle id'); check(r.get('calls', 0) > 0, 'its tap is called'); check(r.get('peak', 0) > 0, 'its sound arrives')

if __name__ == '__main__':
    a = sys.argv[1:] or ['']
    if a[0] == 'live': live()
    elif a[0] == 'tap': tap(a[1])
    else: sys.exit(__doc__)
    print('voice: ' + ('FAILED ' + str(len(bad)) if bad else 'OK')); sys.exit(1 if bad else 0)
