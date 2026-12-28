#!/usr/bin/env python3
"""AAM-MM1 (v95): see run.sh. Map mode by the API and by a click, a CC learned from the test's own virtual source, the fader follows it over its
whole way, another CC moves nothing, the mapping is there after a restart, unmapped = nothing moves; the picture shows highlight and outline.
  test_midi.py <AAM.app> [picture folder]      exit 0 = green.  v94 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'); sys.path.insert(0, ROOT + '/tools')
import bench
from bench import call
A, B, NAME = 'Music', 'Firefox', 'AAM test knobs'
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=5):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.05)
    return bool(f())
def post(**b): return call('/midi', b)
def midi(): return call('/midi')
def db(n=A): return call('/status')['master']['db'] if n == 'master' else next(a for a in call('/apps')['apps'] if a['name'] == n)['db']
def ident(n=A): return 'master' if n == 'master' else next(a for a in call('/apps')['apps'] if a['name'] == n)['id']
def maps(): return {m['control']: (m['channel'], m['cc']) for m in midi().get('mappings', [])}
def law(v):
    """the fader's printed law (Fader.taper): 0 ... 127 over its whole way, in dB"""
    t = [(-60, 0), (-40, .16), (-24, .34), (-12, .52), (-6, .64), (0, .76), (6, .88), (12, 1)]; p = v / 127
    for (a, x), (b, y) in zip(t, t[1:]):
        if p <= y: return a + (b - a) * (p - x) / (y - x)
def button(i): return next((b for b in call('/ui')['buttons']['front'] if b['id'] == i), None)
def click(b): return call('/bench/click', {'x': b['x'], 'y': b['y']})
def picture(out):
    import io
    from PIL import Image, ImageCms
    bench.shot(out); raw = Image.open(out); im = raw.convert('RGB')
    if raw.info.get('icc_profile'): im = ImageCms.profileToProfile(im, ImageCms.ImageCmsProfile(io.BytesIO(raw.info['icc_profile'])), ImageCms.createProfile('sRGB'))      # the display's own colours -> the ones in the code
    w, h = [float(x) for x in re.findall(r'[\d.]+', call('/ui')['window'])]
    k = im.width / w; return im, k, im.height / k - h
def copper(shot, b, w, h):
    """how much of the box around a point is the kit's copper, the outline's colour, +- 14"""
    im, k, top = shot; x0, y0 = b['x'] - w / 2, b['y'] - h / 2 + top
    px = list(im.crop([int(v * k) for v in (x0, y0, x0 + w, y0 + h)]).getdata())
    return sum(all(abs(c - d) <= 14 for c, d in zip(p, (0xe9, 0x85, 0x3b))) for p in px) / len(px), tuple(sum(p[i] for p in px) / len(px) for i in range(3))
def main(app, shots):
    d = tempfile.mkdtemp(); src = None
    def send(cc, v, ch=1): src.stdin.write(f'{0xB0 + ch - 1} {cc} {v}\n'); src.stdin.flush(); src.stdout.readline()
    def moves(cc, v, want, n=A, ch=1): send(cc, v, ch); ok = until(lambda: abs(db(n) - want) < 0.05); return ok
    def still(cc, v, n=A, ch=1): was = db(n); send(cc, v, ch); time.sleep(0.5); return db(n) == was
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', ROOT + '/tests/midi/Source.swift'], check=True)
        bench.prepare(app, d); bench.start(d); call('/bench/size', {'w': 1300, 'h': 760}); time.sleep(1)
        if 'mode' not in midi(): check(False, 'GET /midi answers', midi()); return
        # the source comes while the mixer runs, as a controller plugged in does
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'a source that comes later is heard', midi()['sources'])
        call('/set', {'app': A, 'db': 0}); check(still(21, 100), 'nothing mapped: CC 21 moves nothing')
        check(call('/status').get('midi', {}).get('mode') is False, 'GET /status has midi')
        # his way: the button, a click on the fader, a turn
        plain = picture(d + '/off.png'); bt = button('midi')
        check(bool(bt), 'a MIDI button in the header'); check(button('midi-map.' + ident()) is None, 'map mode off: no fader is highlighted')
        call('/bench/press', {'name': 'midi'}); check(until(lambda: midi()['mode']), 'the button turns map mode on')
        until(lambda: button('midi-map.' + ident()))
        spots = {n: button('midi-map.' + ident(n)) for n in (A, B, 'master')}; check(all(spots.values()), 'strip faders and MASTER are highlighted', spots)
        was = db(); click(spots[A]); check(until(lambda: midi()['selected'] == ident()), 'a click chooses the fader', midi()['selected']); check(db() == was, 'and does not move it', db())
        post(do='select', control='none'); post(do='select', control=A); check(midi()['selected'] == ident(), 'the API chooses it too')
        send(21, 5); check(until(lambda: maps() == {ident(): (1, 21)}), 'CC 21 on channel 1 is memorized', maps()); check(db() == was, 'in map mode the fader stands still', db())
        time.sleep(0.5); out = (shots or d) + '/map_mode.png'; shot = picture(out)
        (ca, ta), (cb, tb), (_, pb) = copper(shot, spots[A], 64, 300), copper(shot, spots[B], 64, 300), copper(plain, spots[B], 64, 300)
        check(tb[0] - tb[2] > pb[0] - pb[2] + 15, 'picture: a mappable fader is highlighted', (tb, pb)); check(ca > cb + 0.01, 'picture: the chosen one has the outline', (ca, cb))
        on, off = copper(shot, bt, 30, 14)[0], copper(plain, bt, 30, 14)[0]; check(on > 0.4 and off < 0.02, 'picture: the button is copper when on, not when off', (on, off))
        post(do='mode', on=False); check(midi()['mode'] is False and midi()['selected'] is None, 'map mode off')
        for v in (0, 64, 127): check(moves(21, v, law(v)), f'CC 21 = {v}: {law(v):.2f} dB', db())
        check(still(22, 10), 'another CC moves nothing'); check(still(21, 10, ch=2), 'another channel moves nothing'); check(still(21, 40, B), 'another strip stands still')
        # MASTER: a stand-in on the bench, the Mac's volume is not touched
        call('/bench/master', {'settable': True}); r = post(do='map', control='master', channel=3, cc=7); check(r.get('ok') is True and maps().get('master') == (3, 7), 'POST map: MASTER on 3/7', r)
        for v in (0, 64): check(moves(7, v, law(v), 'master', 3), f'MASTER follows: {law(v):.2f} dB', db('master'))
        # a wrong call is refused and changes nothing
        had = midi(); bad = [post(), post(do='x'), post(do='mode'), post(do='mode', on='x'), post(do='map', control=A), post(do='map', control=A, channel=0, cc=1), post(do='map', control=A, channel=1, cc=128),
                             post(do='map', control='nobody', channel=1, cc=1), post(do='select', control=A), post(do='unmap', control=B), post(do='map', control=A, channel=True, cc=1)]
        check(all(r.get('ok') is False for r in bad) and maps() == {m['control']: (m['channel'], m['cc']) for m in had['mappings']}, 'wrong calls are refused', bad)
        # a restart
        bench.stop(clean=False); bench.start(d); time.sleep(1)
        check(maps() == {ident(): (1, 21), 'master': (3, 7)} and midi()['mode'] is False, 'after a restart the mappings are there', midi()); until(lambda: NAME in midi()['sources'])
        for v in (127, 0): check(moves(21, v, law(v)), f'and work: CC 21 = {v}', db())
        # Delete on a mapped fader in map mode
        post(do='mode', on=True); post(do='select', control=A); call('/bench/key', {'code': 51}); check(until(lambda: maps() == {'master': (3, 7)}), 'Delete unmaps the chosen fader', maps())
        post(do='mode', on=False); check(still(21, 90), 'unmapped: CC 21 moves nothing')
        post(do='map', control=A, channel=1, cc=21); check(post(do='unmap', control=A).get('ok') is True and maps() == {'master': (3, 7)}, 'POST unmap'); check(post(do='clear').get('ok') is True and maps() == {}, 'POST clear')
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
