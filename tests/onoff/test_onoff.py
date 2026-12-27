#!/usr/bin/env python3
"""v85 (AAM-D1): one on / off per plug-in, shown the same in the side drawer (power icon) and in the strip (slot), changed from either place,
also with the whole rack out (In off): there every plug-in is off, and a click on one brings the rack in with that one alone (v87, tests/rack/test_alone.py).
Real clicks; the colours are read from the window's own picture. On = orange, off = grey.
  test_onoff.py <AAM.app> [picture folder]      exit 0 = green.  v84 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
from PIL import Image
APP, FX = 'Google Chrome', ('AUHipass', 'AULowpass')
IDS = {APP: 'bench.0', 'MASTER': 'master'}
fails = []; TOP = 0
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=5):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def rack(n): return call('/status')['master']['rack'] if n == 'MASTER' else next(a for a in call('/apps')['apps'] if a['name'] == n)
def model(n): return {f['name']: not f['bypass'] for f in rack(n)['fx']}
def size(): return [float(v) for v in re.findall(r'[\d.]+', call('/ui')['window'])]
def buttons(): return call('/ui')['buttons']['front']
def near(n):
    """the middle and half width of a strip"""
    s = next(s for s in call('/ui')['front'] if s['name'] == n); return s['x'], s['x'] + s['w']
def slot(n, fx):
    """the slot's window icon in that strip"""
    a, b = near(n); return next(b_ for b_ in buttons() if b_['id'] == 'macwindow' and fx in b_['title'] and a < b_['x'] < b)
def power(fx):
    """the power icon on the drawer's card: in the row of the card's own open button"""
    o = next(b for b in buttons() if b['id'] == 'plugin-open' and fx in b['title'])
    return next(b for b in buttons() if b['id'] == 'power' and abs(b['y'] - o['y']) < 4)
def kind(px):
    """orange, grey, or dark, of the strongest colour in a list of pixels"""
    r, g, b = max(px, key=lambda p: (max(p) - min(p), max(p)))
    if r - b > 90 and r > 170 and r > g > b: return 'orange'
    return 'green' if g - r > 50 else 'grey'
def picture():
    f = bench.shot(os.path.join(tempfile.gettempdir(), 'aam_onoff.png')); im = Image.open(f).convert('RGB'); w, h = size(); k = im.width / w
    global TOP; TOP = im.height / k - h; return im, k          # the title bar: the buttons are measured under it
def area(im, k, x, y, w, h):
    y += TOP
    return [im.getpixel((min(im.width - 1, int(i)), min(im.height - 1, int(j)))) for i in range(int((x - w) * k), int((x + w) * k) + 1) for j in range(int((y - h) * k), int((y + h) * k) + 1)]
def drawn(n):
    """what the picture shows: {plug-in: (slot is on, filled or outline, drawer's icon)}"""
    im, k = picture(); out = {}
    for fx in FX:
        s, p = slot(n, fx), power(fx)
        whole, inside = kind(area(im, k, s['x'], s['y'], 11, 9)), kind(area(im, k, s['x'] + 11, s['y'], 1, 4))
        out[fx] = (whole, 'filled' if inside == 'orange' else 'empty', kind(area(im, k, p['x'], p['y'], 8, 8)))
    return out
def wanted(on, out): return {f: (('orange', 'filled', 'orange') if on[f] and not out else ('grey', 'empty', 'grey')) for f in FX}
def agree(n, on, out, what):
    seen = {}
    def right(): seen.update(model=model(n), drawn=drawn(n)); return seen['model'] == on and seen['drawn'] == wanted(on, out)
    check(until(right, 3), f'{n}, rack {"out" if out else "in"}, {what}: drawer = strip = state', seen)
    ui = {s.get('name'): (s.get('on'), s.get('heard')) for s in call('/ui')['slots'] if s['app'] == n}
    cards = {c['name']: c.get('on') for c in call('/ui')['cards']}
    check(ui == {f: (on[f] and not out,) * 2 for f in FX} and cards == {f: on[f] and not out for f in FX}, f'{n}, rack {"out" if out else "in"}, {what}: GET /ui says it for both', (ui, cards))
def click(b, dx=0): call('/bench/click', {'x': b['x'] + dx, 'y': b['y']}); time.sleep(0.7)      # apart: two quick ones are a double click

def main(shots, d):
    call('/ui', {'drawer': True}); call('/bench/size', {'w': 1100, 'h': 760}); time.sleep(1); left = {}
    for n in (APP, 'MASTER'):
        for k, u in enumerate(FX): call('/fx', {'app': IDS[n], 'add': u}); until(lambda: len(model(n)) == k + 1, 20)
        call('/ui', {'panel': n}); time.sleep(1)
        for i, c in enumerate(rack(n)['fx']):
            if c['open']: call('/fx', {'app': IDS[n], 'index': i, 'do': 'toggle'})
        time.sleep(0.8); on = {f: True for f in FX}
        agree(n, on, False, 'both on')
        for v in (False, True):
            on[FX[1]] = v; click(power(FX[1])); agree(n, on, False, f'{"on" if v else "off"} by a click in the drawer')
            on[FX[0]] = v; click(slot(n, FX[0]), 40); agree(n, on, False, f'{"on" if v else "off"} by a click in the strip')
        on[FX[0]] = False; click(power(FX[0])); agree(n, on, False, 'off in the drawer')
        if shots: bench.shot(f'{shots}/{"master" if n == "MASTER" else "app"}_in.png')
        on[FX[0]] = True; click(slot(n, FX[0]), 40); agree(n, on, False, 'on again in the strip')
        for where, one in (('drawer', lambda: click(power(FX[1]))), ('strip', lambda: click(slot(n, FX[1]), 40))):
            call('/rack', {'app': IDS[n], 'bypass': True}); agree(n, on, True, 'every one off')
            if shots: bench.shot(f'{shots}/{"master" if n == "MASTER" else "app"}_out.png')
            one(); on = {FX[0]: False, FX[1]: True}; agree(n, on, False, f'one clicked in the {where} while out')
            on = {f: True for f in FX}; click(slot(n, FX[0]), 40); agree(n, on, False, 'the other one added')
        call('/fx', {'app': IDS[n], 'index': 1, 'do': 'bypass'}); on[FX[1]] = False; agree(n, on, False, 'off by POST /fx')
        left[n] = on
    call('/rack', {'app': 'master', 'bypass': True}); time.sleep(1.5)
    bench.stop(clean=False); bench.start(d); until(lambda: all(len(model(n)) == 2 for n in left), 30)
    call('/ui', {'drawer': True}); call('/bench/size', {'w': 1100, 'h': 760})
    for n in left: call('/ui', {'panel': n}); time.sleep(1); agree(n, left[n], n == 'MASTER', 'after a restart')

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(shots, d)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
