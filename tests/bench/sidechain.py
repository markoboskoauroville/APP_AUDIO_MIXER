#!/usr/bin/env python3
"""v56: the sidechain through the running app (app/Bench.swift: invented strips, a quiet sine, real plugins, port 8870).
  sidechain.py <AAM.app>    on the GitHub runner only (CI=true): it starts the app itself, with the test unit of tests/probe
On a Mac: tools/test_v56.py, which runs these checks on a bench copy with its own preferences and any plugin with a sidechain."""
import sys, os, json, subprocess, time, signal, urllib.request, urllib.error
APP, VOICE, bad = 'Google Chrome', 'Music', []
def check(ok, what, got=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'   got: {got}'), flush=True)
    if not ok: bad.append(what)
def call(path, body=None):
    r = urllib.request.Request('http://127.0.0.1:8870' + path, data=None if body is None else json.dumps(body).encode(), headers={'Content-Type': 'application/json'})
    try: return json.load(urllib.request.urlopen(r, timeout=20))
    except urllib.error.HTTPError as e: return dict(json.load(e), code=e.code)
def fx(do=None, app=APP, **b):
    if do: b['do'] = do
    return call('/fx', dict(b, app=app))
def strip(name=APP): return next(s for s in call('/apps')['apps'] if s['name'] == name)
def unit(i=0): return strip()['fx'][i]
def until(f, secs=8):
    end = time.time() + secs
    while time.time() < end:
        if f(): return True
        time.sleep(0.1)
    return False
def feed(app, sound): return call('/bench/feed', {'app': app, 'sound': sound})
def key(): return unit().get('sidechain_peak', -1)

def rules(probe):
    """what may be chosen, the errors, the level that arrives"""
    fx(add=probe); until(lambda: len(strip()['fx']) == 1); fx(add='AULowpass'); until(lambda: len(strip()['fx']) == 2)
    check(len(strip()['fx']) == 2, 'two plugins in the rack', strip()['fx'])
    u, l = strip()['fx']
    check(u.get('sidechain_able') is True and u.get('sidechain', 0) is None, 'a plugin with a second input: sidechain_able, no source', u)
    check(l.get('sidechain_able') is False, 'a plugin with one input: not able', l)
    a = strip()['rack']; time.sleep(0.5); b = strip()['rack']
    check(b['ok'] > a['ok'] and b['bad'] == 0, 'no source: the rack runs, no error', b)
    check(key() == 0 and unit()['sidechain_feed']['pulls'] > 0, 'no source: the plugin asked for its key and got silence', unit())
    check(fx('sidechain', index=1, **{'from': VOICE}).get('code') == 409, 'refused on a plugin with no second input')
    check(fx('sidechain', index=0, **{'from': APP}).get('code') == 400, 'a strip cannot key itself')
    check(fx('sidechain', index=0, **{'from': 'master'}).get('code') == 400, 'MASTER is no source')
    check(fx('sidechain', index=0, **{'from': 'no such app'}).get('code') == 404, 'an unknown strip is refused')
    check(fx('sidechain', index=0).get('code') == 400 and unit()['sidechain'] is None, 'from missing: refused, nothing changed', unit())
    r = fx('sidechain', index=0, **{'from': VOICE})
    check(r.get('ok') is True and unit()['sidechain'] == VOICE, 'the source is set', r)

def level(ducks):
    check(until(lambda: key() > 0.08), 'sidechain_peak shows the source strip\'s sound', unit())
    if ducks: check(until(lambda: strip()['rack']['peak_out'] < 0.02), 'the plugin turns the music down', strip()['rack'])
    feed(VOICE, 'silent')
    check(until(lambda: key() < 0.001), 'the source is silent: sidechain_peak 0', unit())
    if ducks: check(until(lambda: strip()['rack']['peak_out'] > 0.08), 'and the music is back', strip()['rack'])
    feed(VOICE, 'on'); check(until(lambda: key() > 0.08), 'the source sounds again', unit())
    feed(VOICE, 'gone')
    check(until(lambda: key() == 0) and unit()['sidechain'] == VOICE, 'the source app stops: silence, the choice stays', unit())
    feed(VOICE, 'on'); check(until(lambda: key() > 0.08), 'it is back: the key is alive again', unit())
    print('info  the feed:', unit()['sidechain_feed'])
    fx('sidechain', index=0, **{'from': 'none'})
    check(until(lambda: key() == 0) and unit()['sidechain'] is None, 'none: silence', unit())
    fx(app=VOICE, add='AULowpass'); until(lambda: len(strip(VOICE)['fx']) == 1)
    fx('sidechain', index=0, **{'from': VOICE})
    check(until(lambda: key() > 0.08), 'a source strip with a plugin of its own is heard too', unit())

def menu(name):
    """the slot's right-click menu and its mark, in the small window"""
    call('/ui', {'drawer': False}); call('/bench/size', {'w': 520, 'h': 690}); time.sleep(1)
    def at(x, y, **b): return call('/bench/menu', dict(b, x=x, y=y))
    def find(n): return next(((x, y) for y in range(180, 330, 6) for x in range(180, 262, 20) if any(n in t for t in at(x, y).get('items') or [])), None)
    p, q = find(name), find('Lowpass')
    check(p is not None and q is not None, 'both slots are in the window', (p, q))
    if not p or not q: return
    check('SIDECHAIN' in at(*p)['items'] and 'SIDECHAIN' not in at(*q)['items'], 'the menu line stands only on the plugin that has the input', (at(*p), at(*q)))
    l = at(*p)['sidechain']
    check(l[0] == 'none' and '* ' + VOICE in l and APP not in l and 'MASTER' not in l, 'it lists none and the other strips, the source ticked', l)
    mark = lambda: next(s for s in call('/ui')['slots'] if s['app'] == APP)
    f = lambda v: v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    lum = lambda c: 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2])
    m = mark(); ink = m.get('sidechain_mark') or []
    a, b = (lum(ink), lum(m['fill'])) if ink else (0, 0)
    check((max(a, b) + 0.05) / (min(a, b) + 0.05) >= 4.5, 'the mark is there, 4.5 : 1 or more', m)
    at(*p, sidechain='none'); check(until(lambda: unit()['sidechain'] is None) and not mark()['sidechain_mark'], 'none chosen in the menu: no source, no mark', unit())
    at(*p, sidechain=VOICE); check(until(lambda: unit()['sidechain'] == VOICE), 'a strip chosen in the menu', unit())

def again():
    """after a restart of the app"""
    check(until(lambda: len(strip()['fx']) == 2, 20) and unit()['sidechain'] == VOICE, 'after a restart: the choice is there', strip()['fx'])
    check(until(lambda: key() > 0.08), 'after a restart: the key arrives', unit())
    fx('remove', index=0); until(lambda: len(strip()['fx']) == 1); fx('undo')
    check(until(lambda: len(strip()['fx']) == 2 and unit()['sidechain'] == VOICE and key() > 0.08), 'removed and undone: the key is back', strip()['fx'])

def run(probe, short, start, stop, ducks=True):
    try:
        start(); rules(probe); level(ducks); menu(short); time.sleep(1); stop(); start(); again()
        r = strip()['rack']; check(r['bad'] == 0, 'no render error in the whole run', r)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: stop()
    print('GREEN' if not bad else f'RED: {len(bad)} failed'); return 1 if bad else 0

if __name__ == '__main__':
    if len(sys.argv) < 2 or os.environ.get('CI') != 'true': raise SystemExit(__doc__)
    p = [None]
    def start():
        p[0] = subprocess.Popen([os.path.join(sys.argv[1], 'Contents/MacOS/AppAudioMixer'), '--bench'])
        for _ in range(80):
            try: call('/ui'); time.sleep(1); return
            except Exception: time.sleep(0.5)
            if p[0].poll() is not None: raise SystemExit(f'the app ended by itself: {p[0].returncode}')
    def stop():
        if p[0] and p[0].poll() is None: p[0].send_signal(signal.SIGTERM); p[0].wait(10)
        elif p[0]: check(False, 'the app lived', p[0].returncode)
    sys.exit(run('ProbeStereo', 'ProbeStereo', start, stop))
