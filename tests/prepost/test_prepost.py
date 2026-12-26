#!/usr/bin/env python3
"""v68 (AAM-P1): one toggle beside In puts the whole chain before or after the fader. On the bench: a 440 Hz sine through the app's own
Mixer.renderFX. AUDynamicsProcessor is the level-dependent unit, AULowpass the one that is not. The expected numbers are measured first,
with the fader at 0 dB and the sine itself at the two levels.  test_prepost.py <AAM.app> [picture folder]      exit 0 = green.  v67 is red."""
import os, sys, time, math, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
A, B = 'Google Chrome', 'djay Pro'
IDS = {A: 'bench.0', B: 'bench.1', 'MASTER': 'master'}
PRE, POST = 'Rack before the fader (PRE)', 'Rack after the fader (POST)'      # the menu names what a click does
G = 10 ** (-12 / 20)
ORANGE = [0xD2, 0x69, 0x1E]                            # v72 (AAM-B2): PRE and POST in dark orange
fails = []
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
def fader(n): r = rack(n); return r['fader'] if n == 'MASTER' else r['rack_fader']
def drawn(n): return next(r for r in call('/ui')['racks'] if r['app'] == n)
def button(n, k='rack-place.'): return next((b for b in call('/ui')['buttons']['front'] if b['id'] == k + IDS[n]), None)
def click(n, k='rack-place.'):
    b = button(n, k); call('/bench/click', {'x': b['x'], 'y': b['y']}); time.sleep(0.5)
def menu(n, **k):
    s = next(s for s in call('/ui')['front'] if s['name'] == n)
    call('/bench/right', {'x': s['x'] + s['w'] / 2, 'y': s['y'] + s['h'] * 0.6, **k}); time.sleep(0.4); u = call('/ui'); return u['menu'], u['menu_more'].get('off', [])
def feed(n, level): call('/bench/feed', {'app': IDS[n], 'sound': 'on', 'level': level})
def db(x): return 20 * math.log10(max(x, 1e-9))
def heard(n, wait=1.2):
    """what the first plug-in was given and what left the strip, both as peaks, over 0.5 s"""
    time.sleep(wait); call('/bench/audio', {'reset': True}); time.sleep(0.5); a = call('/bench/audio')['strips'][IDS[n]]; return a['seen'], a['out']
def put(n, where): return call('/rack', {'app': IDS[n], 'fader': where})
def near(a, b, tol=0.1): return abs(db(a) - db(b)) <= tol
def ratio(a, b):
    L = lambda c: sum(w * (v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4) for w, v in zip((0.2126, 0.7152, 0.0722), c))
    a, b = sorted((L(a), L(b))); return (b + 0.05) / (a + 0.05)

def main(d, shots):
    call('/ui', {'drawer': False}); call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1)
    for n in (A, B, 'MASTER'):
        r = drawn(n); i, p, a = r.get('in') or {}, r.get('place') or {}, r.get('arrow') or {}
        check(button(n) is not None and button(n)['title'] == 'PRE' and fader(n) == 'pre', f'{n}: a button PRE is drawn, the chain is before the fader', button(n))
        check(bool(p) and a['x'] + a['w'] <= i['x'] and i['x'] + i['w'] <= p['x'] and p['y'] == i['y'] and p['x'] + p['w'] - a['x'] <= r['slots'][0]['w'], f'{n}: the arrow, In, PRE: one row, inside the strip', (i, p, a, r['slots'][0]))
        for k, b, solid, works in (('In', i, True, False), ('PRE', p, False, True)):          # v72: In looks as his picture also on an empty rack; v80: PRE takes a click on an empty rack
            check(b.get('works') is works and b.get('solid') is solid and ratio(b['ink'], b['ground']) >= (2.9 if k == 'In' else 4.5), f'{n}: empty rack: {k} is {"filled" if solid else "an outline"} and plainly readable', b)
        check([round(255 * v) for v in p.get('fill', [])] == ORANGE, f'{n}: PRE is dark orange', p.get('fill'))
    # v80 (AAM-P2): the button switches with an empty rack too, stays an outline, and its menu entry is live
    for n in (B, 'MASTER'):
        check(POST not in menu(n)[1], f'{n}: empty rack: the menu entry is not grey', menu(n))
        if shots and n == B: bench.shot(shots + '/empty_pre.png')
        for w in ('post', 'pre'):
            click(n); p = drawn(n)['place']
            check(fader(n) == w and button(n)['title'] == w.upper() and p['solid'] is False and p['works'] is True, f'{n}: empty rack: a click gives {w.upper()}, outline', (fader(n), button(n), p))
            if shots and n == B and w == 'post': bench.shot(shots + '/empty_post.png')

    # the unit's own answer at the two levels: fader at 0 dB, the sine at -20 and at -32 dB
    call('/fx', {'app': A, 'add': 'AUDynamicsProcessor'}); check(until(lambda: len(rack(A)['fx']) == 1), 'AUDynamicsProcessor is in the rack')
    call('/fx', {'app': A, 'index': 0, 'do': 'close'}); X = 0.1
    s, full = heard(A); feed(A, X * G); s2, low = heard(A); feed(A, X)
    want_pre, want_post = full * G, low
    print(f'      the unit alone: {db(X):.2f} dB in -> {db(full):.2f} out, {db(X * G):.2f} in -> {db(low):.2f} out; wanted: PRE {db(want_pre):.2f}, POST {db(want_post):.2f} dB')
    check(abs(db(want_pre) - db(want_post)) > 1, 'the unit depends on the level: PRE and POST must differ by more than 1 dB', (want_pre, want_post))
    call('/set', {'app': A, 'db': -12})
    s, o = heard(A); check(near(s, X) and near(o, want_pre), f'PRE at -12 dB: the unit sees {db(s):.2f} dB, out {db(o):.2f} dB', (s, o, want_pre)); pre = o
    put(A, 'post'); s, o = heard(A)
    check(near(s, X * G) and near(o, want_post), f'POST at -12 dB: the unit sees {db(s):.2f} dB, out {db(o):.2f} dB', (s, o, want_post))
    print(f'      POST minus PRE: {db(o) - db(pre):.2f} dB, expected {db(want_post) - db(want_pre):.2f}')
    call('/set', {'app': A, 'mute': True}); s, o = heard(A); check(o == 0 and near(s, X * G), 'POST and muted: silence, the unit still runs', (s, o)); call('/set', {'app': A, 'mute': False})
    call('/set', {'app': A, 'db': -60}); s, o = heard(A); check(s == 0, 'POST, the fader down: the unit gets silence', (s, o)); call('/set', {'app': A, 'db': -12})

    # a unit that is not level-dependent: both the same; the switch makes no step larger than the sine's own
    call('/fx', {'app': A, 'index': 0, 'do': 'remove'}); call('/fx', {'app': A, 'add': 'AULowpass'}); until(lambda: [f['name'] for f in rack(A)['fx']] == ['AULowpass'])
    call('/fx', {'app': A, 'index': 0, 'do': 'close'}); put(A, 'pre'); s, o1 = heard(A); own = call('/bench/audio')['strips'][IDS[A]]['step']
    put(A, 'post'); s, o2 = heard(A); check(near(o1, o2, 0.02) and near(s, X * G), f'a plain unit: PRE {db(o1):.3f} and POST {db(o2):.3f} dB', (o1, o2))
    call('/bench/audio', {'reset': True})
    for k in range(10): put(A, 'pre' if k % 2 == 0 else 'post'); time.sleep(0.15)
    a = call('/bench/audio')['strips'][IDS[A]]
    check(a['step'] <= own * 1.05 and near(a['out'], o1, 0.1), f'ten switches: largest step between two samples {a["step"]:.6f}, the sine alone {own:.6f}; loudest {db(a["out"]):.2f} dB', a)
    put(A, 'pre'); call('/set', {'app': A, 'db': 0})

    # three ways, one state, on a strip and on MASTER
    call('/fx', {'app': 'master', 'add': 'AULowpass'}); until(lambda: len(rack('MASTER')['fx']) == 1); time.sleep(0.5)
    ways = {'a click': lambda n, w: click(n), 'POST /rack': put, 'the menu': lambda n, w: menu(n, pick=POST if w == 'post' else PRE)}
    for n, other in ((A, 'MASTER'), ('MASTER', A)):
        for how, do in ways.items():
            for w in ('post', 'pre'):
                do(n, w); time.sleep(0.3); p = drawn(n)['place']; m = menu(n)[0]
                check([round(255 * v) for v in p['fill']] == ORANGE and fader(n) == w and button(n)['title'] == w.upper() and p['solid'] is False and p['works'] is True and (PRE if w == 'post' else POST) in m and (POST if w == 'post' else PRE) not in m, f'{n}, {how}: {w.upper()} in the state, on the button and in the menu', (fader(n), button(n), p, m))
                check(fader(other) == 'pre' and fader(B) == 'pre', f'{n}, {how}: no other rack moves')
                if shots and how == 'a click' and w == 'post' and n == 'MASTER': click(A); bench.shot(shots + '/post.png'); click(A)
    if shots: bench.shot(shots + '/pre.png')
    r = call('/rack', {'app': IDS[A], 'fader': 'post', 'bypass': True}); check(r.get('rack_fader') == 'post' and r.get('rack_bypass') is True, 'one call sets In and PRE/POST', r); call('/rack', {'app': IDS[A], 'bypass': False})
    check(fader(A) == 'post', 'a call without fader leaves it'); check('error' in call('/rack', {'app': A, 'fader': 'side'}) and 'error' in call('/rack', {'app': A}), 'a wrong call is refused')
    click(B); check(fader(B) == 'post' and not rack(B)['fx'], 'POST set on an empty rack', fader(B))
    call('/set', {'app': B, 'db': -12}); feed(B, X); call('/fx', {'app': B, 'add': 'AULowpass'}); until(lambda: len(rack(B)['fx']) == 1); call('/fx', {'app': B, 'index': 0, 'do': 'close'})
    s, o = heard(B); check(near(s, X * G) and drawn(B)['place']['solid'] is False, f'a plug-in added later stands after the fader: it sees {db(s):.2f} dB', (s, o))
    call('/fx', {'app': B, 'index': 0, 'do': 'remove'}); call('/set', {'app': B, 'db': 0}); click(B); check(fader(B) == 'pre', 'and back to PRE')
    put('MASTER', 'post'); bench.stop(clean=False); bench.start(d); until(lambda: len(rack(A)['fx']) == 1 and len(rack('MASTER')['fx']) == 1)
    check((fader(A), fader(B), fader('MASTER')) == ('post', 'pre', 'post'), 'kept over a restart, each strip its own', (fader(A), fader(B), fader('MASTER')))
    call('/set', {'app': A, 'db': -12}); s, o = heard(A); check(near(s, X * G), 'and the sound is POST after the restart', (s, o))
    call('/fx', {'app': A, 'index': 0, 'do': 'remove'}); call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1); click(A); check(fader(A) == 'pre', 'emptied while POST: a click brings it back to PRE', fader(A))

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(d, shots)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
