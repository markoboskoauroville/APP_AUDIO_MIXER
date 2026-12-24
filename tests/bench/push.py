#!/usr/bin/env python3
"""v57: the mixer pushes meters and changes over one WebSocket (app/Push.swift). Standard library only.
  push.py <AAM.app>              on the GitHub runner: starts the app's bench (port 8870) and checks it
  push.py bench                  the same checks on a bench that already runs (tools/bench.py)
  push.py live [ws url] [n]      the REAL mixer, by default through the relay (ws://127.0.0.1:8857/api/ws): a quiet 1 kHz tone (-40 dB,
                                 5 s) through QuickTime Player; only QuickTime's own strip is muted, for a moment. Changes nothing else."""
import sys, os, json, socket, base64, hashlib, struct, subprocess, time, threading, urllib.request, urllib.error, urllib.parse, tempfile, wave, math
bad = []
def check(ok, what, got=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'   got: {got}'), flush=True)
    if not ok: bad.append(what)

class WS:
    """a listener: .log = [(time, object, bytes)]"""
    def __init__(self, url, headers=''):
        u = urllib.parse.urlparse(url); key = base64.b64encode(os.urandom(16)).decode()
        self.s = socket.create_connection((u.hostname, u.port), 5)
        self.s.sendall(f'GET {u.path} HTTP/1.1\r\nHost: {u.netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n{headers}\r\n'.encode())
        self.b = b''
        while b'\r\n\r\n' not in self.b:
            d = self.s.recv(4096)
            if not d: break
            self.b += d
        head, _, self.b = self.b.partition(b'\r\n\r\n')
        self.status = int(head.split()[1])
        if self.status != 101: raise ConnectionError(f'no WebSocket at {url}: HTTP {self.status}')
        want = base64.b64encode(hashlib.sha1((key + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest())
        self.accepted = want in head
        self.log, self.pongs, self.closed = [], [], False
        threading.Thread(target=self.run, daemon=True).start()
    def need(self, n):
        while len(self.b) < n:
            d = self.s.recv(65536)
            if not d: raise ConnectionError('closed')
            self.b += d
        r, self.b = self.b[:n], self.b[n:]; return r
    def run(self):
        try:
            while True:
                h = self.need(2); n = h[1] & 127
                if n == 126: n = struct.unpack('>H', self.need(2))[0]
                elif n == 127: n = struct.unpack('>Q', self.need(8))[0]
                body = self.need(n)
                if h[0] & 15 == 1: self.log.append((time.time(), json.loads(body), n))
                elif h[0] & 15 == 10: self.pongs.append(body)
        except (OSError, ConnectionError): self.closed = True
    def ping(self, b=b'hi'): m = os.urandom(4); self.s.sendall(bytes([0x89, 0x80 | len(b)]) + m + bytes(x ^ m[i & 3] for i, x in enumerate(b)))
    def of(self, t, since=0): return [(a, o, n) for a, o, n in list(self.log) if o['t'] == t and a >= since]
    def wait(self, t, f, since=0, secs=3):
        end = time.time() + secs
        while time.time() < end:
            for a, o, n in self.of(t, since):
                if f(o): return a
            time.sleep(0.002)
        return None

def post(base, path, body):
    r = urllib.request.Request(base + path, data=json.dumps(body).encode(), headers={'Content-Type': 'application/json'})
    try: return json.load(urllib.request.urlopen(r, timeout=5))
    except urllib.error.HTTPError as e: return dict(json.load(e), code=e.code)
def get(base, path): return json.load(urllib.request.urlopen(base + path, timeout=5))

def meters(w, since, secs, loud, quiet):
    fr = w.of('m', since); fr = [x for x in fr if x[0] <= since + secs]
    rate = 10 if os.environ.get('CI') == 'true' else 20          # the runner has no graphics card: its main thread draws at 14 a second (24.12.2026)
    check(len(fr) >= rate * secs, f'{rate * secs:.0f} or more meter frames in {secs} s', len(fr))
    top = lambda i: max([max(o['s'].get(i, [0, 0])) for _, o, _ in fr] or [0])
    check(top(loud) > 0, 'the sounding strip is above 0', top(loud)); check(top(quiet) == 0, 'the silent strip is 0', top(quiet))
    check(max([max(o['m']) for _, o, _ in fr] or [0]) > 0 or loud.startswith('bench'), 'MASTER is above 0')
    gaps = [b[0] - a[0] for a, b in zip(fr, fr[1:])] or [9]
    print(f'info  {len(fr) / secs:.1f} meter frames a second, {fr[-1][2] if fr else 0} bytes each for {len(fr[-1][1]["s"]) if fr else 0} strips, longest gap {max(gaps) * 1000:.0f} ms')
def mute(w, base, sid):
    for on in (True, False):
        t = time.time(); r = post(base, '/set', {'app': sid, 'mute': on})
        a = w.wait('strip', lambda o: o['strip']['id'] == sid and o['strip']['mute'] is on, t)
        check(r.get('ok') and a and a - t < 0.2, f'mute {on} by the API arrives on the socket within 200 ms', a and a - t)
        if a: print(f'info  mute {on}: {(a - t) * 1000:.0f} ms')

def bench(base='http://127.0.0.1:8870', url='ws://127.0.0.1:8870/ws'):
    A, B = 'bench.0', 'bench.4'
    post(base, '/bench/feed', {'app': B, 'sound': 'silent'}); time.sleep(2)
    w = WS(url); check(w.accepted, 'the handshake answers the key')
    check(w.wait('state', lambda o: True) and w.log[0][1]['t'] == 'state', 'the whole state comes first')
    st = w.log[0][1]; api = get(base, '/apps')['apps']
    check([s['id'] for s in st['strips']] == [a['id'] for a in api] and st['v'] == get(base, '/status')['version'], 'the state is what the API says')
    t = time.time(); time.sleep(3.1); meters(w, t, 3, A, B)
    check(not w.of('strip', t) and not w.of('state', t), 'nothing changed, no event', len(w.of('strip', t)))
    mute(w, base, A)
    w2 = WS(url); w2.wait('state', lambda o: True)
    t = time.time(); post(base, '/set', {'app': A, 'db': -12})
    check(all(x.wait('strip', lambda o: o['strip']['id'] == A and o['strip']['db'] == -12, t) for x in (w, w2)), 'a fader reaches both remotes')
    had = len(next(s for s in w.log[0][1]['strips'] if s['id'] == A)['fx'])       # the test before this one may have left plugins
    t = time.time(); post(base, '/fx', {'app': A, 'add': 'AULowpass'})
    check(w.wait('strip', lambda o: o['strip']['id'] == A and len(o['strip']['fx']) == had + 1, t, 8), 'a plugin is told')
    t = time.time(); post(base, '/duck', {'db': -20, 'seconds': 1})
    check(w.wait('state', lambda o: o['duck_db'] == -20, t) and w.wait('state', lambda o: o['duck_db'] == 0, t, 4), 'a duck and its end are told')
    w.ping(); time.sleep(0.3); check(w.pongs == [b'hi'], 'a ping is answered', w.pongs)
    w2.s.close(); time.sleep(0.5); check(get(base, '/status')['push']['clients'] == 1, 'a remote that went is forgotten', get(base, '/status')['push'])
    try: WS(url, 'Origin: http://example.com\r\n'); check(False, 'a page of another site is refused')
    except ConnectionError: check(True, 'a page of another site is refused')
    # the bench is safe: an output is chosen and no real app comes in (AAM_REMOTE LESSONS.md, 24.12.2026)
    outs = get(base, '/outputs')['outputs']; print('info  outputs on this machine:', [o['name'] for o in outs])
    safe = lambda: [a for a in get(base, '/apps')['apps'] if not a['id'].startswith('bench.') or a['debug']['tap'] or a['pids']]
    if outs:
        o = outs[-1]
        for q in (o['uid'], o['name']):
            t = time.time(); r = post(base, '/set', {'app': A, 'out': q})
            check(r.get('ok') and r['app']['out'] == o['name'], 'output by ' + ('uid' if q == o['uid'] else 'name'), r)
            check(w.wait('strip', lambda x: x['strip']['out_uid'] == o['uid'], t) or q != o['uid'], 'the new output is told')
        post(base, '/set', {'app': A, 'out': ''})
    r = post(base, '/set', {'app': A, 'out': 'a device that is gone'}); check(r.get('code') == 404, 'a device that is gone: 404', r)
    time.sleep(2.5); check(not safe(), 'after /set out the bench still has only its own strips, no tap', safe())
    check(post(base, '/output', {'device': 'x'}).get('code') == 409 and post(base, '/takeover', {}).get('code') == 409, 'the bench does not touch the Mac\'s devices or apps')
    post(base, '/bench/feed', {'app': B, 'sound': 'on'}); post(base, '/set', {'app': A, 'db': 0})

def live(url, clients=1):
    base = 'http://127.0.0.1:8855'; f = os.path.join(tempfile.mkdtemp(), 'tone.wav')
    with wave.open(f, 'wb') as v:
        v.setnchannels(2); v.setsampwidth(2); v.setframerate(48000)
        v.writeframes(b''.join(struct.pack('<hh', *[int(327 * math.sin(2 * math.pi * 1000 * i / 48000))] * 2) for i in range(48000 * 7)))
    ws = [WS(url) for _ in range(clients)]; w = ws[0]
    check(w.wait('state', lambda o: True), 'the whole state comes first')
    qt = 'com.apple.QuickTimePlayerX'
    p = subprocess.Popen(['osascript', '-e', f'tell application "QuickTime Player"\nset d to open POSIX file "{f}"\nplay d\ndelay 7\nclose d saving no\nif (count documents) = 0 then quit\nend tell'], stdout=subprocess.DEVNULL)
    a = w.wait('m', lambda o: max(o['s'].get(qt, [0])) > 0, secs=8)
    check(a, 'the tone reaches the socket')
    if a:
        quiet = next((s for s in w.log[-1][1].get('s', {}) if s == 'com.anthropic.claudefordesktop'), None) or 'python3.10'
        time.sleep(max(0, a + 3.1 - time.time())); meters(w, a, 3, qt, quiet); mute(w, base, qt)
    p.wait()

if __name__ == '__main__':
    a = sys.argv[1:] or ['']
    try:
        if a[0] == 'live': live(a[1] if len(a) > 1 else 'ws://127.0.0.1:8857/api/ws', int(a[2]) if len(a) > 2 else 1)
        elif a[0] == 'bench': bench()
        elif a[0].endswith('.app'):
            if os.environ.get('CI') != 'true': sys.exit('only on the runner; on a Mac: tools/bench.py, then push.py bench')
            p = subprocess.Popen([os.path.join(a[0], 'Contents/MacOS/AppAudioMixer'), '--bench'])
            for _ in range(60):
                try: get('http://127.0.0.1:8870', '/status'); break
                except OSError: time.sleep(0.5)
            try: bench()
            finally: p.kill()
        else: sys.exit(__doc__)
    except (ConnectionError, OSError) as e: check(False, 'the socket opens', e)
    print('push: ' + ('FAILED ' + str(len(bad)) if bad else 'OK')); sys.exit(1 if bad else 0)
