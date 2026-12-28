#!/usr/bin/env python3
"""v67 (AB1): one button, In, at the foot of every rack (MASTER too) takes the whole chain out and in. On the bench (tools/bench.py), its
strips carry a 440 Hz sine; the high pass takes it away, so the meter says whether the chain is in. Clicks are real events in the app's own queue.
  test_inout.py <AAM.app> [picture folder]      exit 0 = green.  v66 is red."""
import os, sys, time, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
A, B = 'Google Chrome', 'djay Pro'
IDS = {A: 'bench.0', B: 'bench.1', 'MASTER': 'master'}
OFF, ON = 'Bypass rack', 'Enable rack'
AMBER, WHITE, TEXT = [0xA9, 0x84, 0x03], [255, 255, 255], [0xF3, 0xEE, 0xDB]      # v72 (AAM-B2): his picture of In
ORANGE, DARK = [0xD2, 0x69, 0x1E], [26, 26, 26]                                    # v88 (AAM-I2): the empty face, as Low / Mid / High not chosen
DRY = (60 - 20) / 60                   # the bench's sine has the peak 0.1 = -20 dB; the meter goes from -60 dB (0) to 0 dB (1)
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
def off(n): r = rack(n); return r['bypass'] if n == 'MASTER' else r['rack_bypass']
def own(n): return [f['bypass'] for f in rack(n)['fx']]
def level(n):
    """the meter of a strip; MASTER's own rack carries no sound on the bench, so there the units are asked (drawn grey)"""
    time.sleep(0.9); return max(max(rack(n)['meter']) for _ in range(8))
def slots(n): return [s['fill'] for s in call('/ui')['slots'] if s['app'] == n]
def drawn(n): return next(r for r in call('/ui')['racks'] if r['app'] == n)
def lamp(n): return [round(255 * v) for v in (drawn(n).get('in') or {}).get('fill', [])]
def rgb(n, k): return [round(255 * v) for v in (drawn(n).get('in') or {}).get(k, [])]
def empty(n, how):
    """v88: a rack with no effect: In is an outline with the empty face, and has nothing to switch"""
    time.sleep(0.4); i = drawn(n).get('in') or {}
    check(not rack(n)['fx'] and i.get('solid') is False and i.get('works') is False and lamp(n) == ORANGE and rgb(n, 'ink') == ORANGE and rgb(n, 'ground') == DARK,
          f'{n}, {how}: In is an empty outline', (off(n), i))
def add(n, unit='AULowpass'):
    call('/fx', {'app': 'master' if n == 'MASTER' else n, 'add': unit}); until(lambda: len(rack(n)['fx']) == 1); time.sleep(0.4)
def clear(n):
    while rack(n)['fx']: call('/fx', {'app': 'master' if n == 'MASTER' else n, 'index': 0, 'do': 'remove'}); time.sleep(0.2)
def place(n):
    """In on the middle of its strip, the arrow left of it, PRE right of it, as the window has them"""
    s = next(s for s in call('/ui')['front'] if s['name'] == n); b = button(n); r = drawn(n)
    i, p, a = r.get('in') or {}, r.get('place') or {}, r.get('arrow') or {}
    off_by = b[0]['x'] - s['x'] - s['w'] / 2 if b else None
    check(off_by is not None and abs(off_by) <= 1, f"{n}, {len(r['slots']) - 1} plug-ins: In stands in the horizontal centre of the strip", off_by)
    check(bool(i) and bool(p) and bool(a) and a['x'] + a['w'] <= i['x'] and i['x'] + i['w'] <= p['x'], f"{n}, {len(r['slots']) - 1} plug-ins: the arrow left, then In, then PRE", (a, i, p))
def buttons(): return call('/ui')['buttons']['front']
def button(n): return [b for b in buttons() if b['id'] == 'rack-in.' + IDS[n]]
def click(n):
    b = button(n)
    if b: call('/bench/click', {'x': b[0]['x'], 'y': b[0]['y']}); time.sleep(0.5)
def menu(n, **k):
    s = next(s for s in call('/ui')['front'] if s['name'] == n)
    call('/bench/right', {'x': s['x'] + s['w'] / 2, 'y': s['y'] + s['h'] * 0.6, **k}); time.sleep(0.4); u = call('/ui'); return u['menu'], u['menu_more'].get('off', [])
def same(n, out, how):
    """state, lamp and menu entry say the same"""
    m = menu(n)[0]
    check(off(n) is out and lamp(n) == (WHITE if out else AMBER) and (drawn(n)['in']['solid'] is not out) and rgb(n, 'ink') == (WHITE if out else TEXT) and (ON if out else OFF) in m and (OFF if out else ON) not in m,
          f'{n}, {how}: chain {"out, a white outline" if out else "in, filled amber"}, the menu says {ON if out else OFF}', (off(n), lamp(n), drawn(n)['in'], m))

def main(d, shots):
    call('/ui', {'drawer': False}); call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1)
    for n in (A, B, 'MASTER'):
        b = button(n); check(len(b) == 1 and b[0]['title'] == 'In', f'{n}: one button In is drawn', b)
        r = drawn(n); i, a = r.get('in') or {}, r.get('arrow') or {}
        check(a.get('points') == 'up' and a.get('w', 0) > 0, f'{n}: the arrow up is drawn', a)
        place(n)
        check(bool(i) and bool(a) and a['x'] + a['w'] <= i['x'] and abs(i['y'] + i['h'] / 2 - a['y'] - a['h'] / 2) < 1.5, f'{n}: beside In, in its row', (i, a))
        check(bool(a) and r['place']['x'] + r['place']['w'] - a['x'] <= r['slots'][0]['w'], f'{n}: the row fits the strip (PRE/POST stands in it since v68)', (i, a, r['slots'][0]))
        check(bool(i) and i['y'] > r['slots'][0]['y'], f'{n}: under the slots', (i, r['slots'][0]))
    check(not [b for b in buttons() if b['id'] == 'strip-plugin-add' or b['title'] in ('+ FX', 'Add a plug-in')], '+ FX is gone')

    # v88 (AAM-I2), Marko 26.12.2026: "when there are no effects, should be empty ... without fill"
    for n in (A, B, 'MASTER'): empty(n, 'at the start')
    if shots: bench.shot(shots + '/empty.png')
    click(B); check(off(B) is False and OFF in menu(B)[1], 'an empty rack: the click does nothing, the menu entry is grey', (off(B), menu(B)))
    empty(B, 'after a click')

    # the empty slot still adds
    e = [b for b in buttons() if b['id'] == 'strip-empty-slot']; e.sort(key=lambda b: b['x'])
    check(len(e) == 3, 'every rack has its empty slot', e); n0 = len(rack(A)['fx'])
    x = next(s for s in call('/ui')['front'] if s['name'] == A); s = next(b for b in e if x['x'] < b['x'] < x['x'] + x['w'])
    call('/bench/click', {'x': s['x'], 'y': s['y']}); check(until(lambda: call('/ui').get('chooser')), 'a click on it opens the chooser'); time.sleep(0.6)
    for c in 'hip': call('/bench/key', {'win': 'pop', 'chars': c, 'code': 0}); time.sleep(0.15)
    call('/bench/key', {'win': 'pop', 'chars': '\r', 'code': 36})
    check(until(lambda: len(rack(A)['fx']) == n0 + 1), 'and Enter adds the plug-in', rack(A)['fx'])
    call('/fx', {'app': A, 'index': 0, 'do': 'close'})
    call('/fx', {'app': A, 'add': 'AULowpass'}); until(lambda: len(own(A)) == 2)
    for k, u in enumerate(('AUHipass', 'AULowpass')): call('/fx', {'app': 'master', 'add': u}); until(lambda: len(own('MASTER')) == k + 1)
    for a in (A, 'master'): call('/fx', {'app': a, 'index': 1, 'do': 'bypass'})
    time.sleep(1); wet, lit = level(A), {n: slots(n) for n in (A, 'MASTER')}
    if shots: bench.shot(shots + '/in.png')

    for n in (A, B, 'MASTER'): place(n)
    for units in (1, 3, 6):                                   # v72: the row does not move with the length of the chain
        while len(rack(A)['fx']) < units:
            k = len(rack(A)['fx']); call('/fx', {'app': A, 'add': 'AULowpass'}); until(lambda: len(rack(A)['fx']) == k + 1)
        while len(rack(A)['fx']) > units:
            k = len(rack(A)['fx']); call('/fx', {'app': A, 'index': k - 1, 'do': 'remove'}); until(lambda: len(rack(A)['fx']) == k - 1)
        time.sleep(0.6); place(A)
        if shots: bench.shot(f'{shots}/units{units}.png')
    for k in range(len(rack(A)['fx']) - 1, 1, -1): call('/fx', {'app': A, 'index': k, 'do': 'remove'}); time.sleep(0.3)
    call('/fx', {'app': A, 'index': 0, 'do': 'remove'}); time.sleep(0.3); call('/fx', {'app': A, 'index': 0, 'do': 'remove'}); time.sleep(0.3)
    for k, u in enumerate(('AUHipass', 'AULowpass')): call('/fx', {'app': A, 'add': u}); until(lambda: len(own(A)) == k + 1)
    call('/fx', {'app': A, 'index': 1, 'do': 'bypass'}); time.sleep(1)
    check(level(A) == wet or abs(level(A) - wet) < 0.005, 'the rack of the sound test is as before', (wet, level(A)))

    # three ways, one state
    ways = {'a click': lambda n, out: click(n), 'POST /rack': lambda n, out: call('/rack', {'app': IDS[n], 'bypass': out}), 'the menu': lambda n, out: menu(n, pick=ON if not out else OFF)}
    for n, other in ((A, 'MASTER'), ('MASTER', A)):
        same(n, False, 'at the start')
        for how, do in ways.items():
            for out in (True, False):
                do(n, out); time.sleep(0.3); same(n, out, how)
                if n == A: v = level(A); check(abs(v - (DRY if out else wet)) < 0.005, f'{A}, {how}: the meter {"shows the sine as it came in, -20 dB" if out else "is the processed one again"}', (wet, v))
                check(own(n) == [False, True], f'{n}, {how}: the plug-ins keep their own bypass', own(n))
                f = slots(n); check(f == [lit[n][1]] * 2 if out else f == lit[n], f'{n}, {how}: the slots {"are all grey" if out else "as before"}', f)       # v87: a rack that is out shows every plug-in off
                check(off(other) is False and off(B) is False, f'{n}, {how}: no other rack moves')
                if shots and how == 'a click' and out and n == 'MASTER': click(A); bench.shot(shots + '/out.png'); click(A)
    # out by one way, in by another
    click(A); menu(A, pick=ON); same(A, False, 'out by the click, in by the menu'); call('/rack', {'app': IDS[A], 'bypass': True}); time.sleep(0.3); click(A); same(A, False, 'out by the API, in by the click')
    # v88: the last effect removed = empty again; the first one in = the rack is in by itself, also after out-then-emptied
    for n in (A, 'MASTER'):
        clear(n); empty(n, 'the last effect removed')
        add(n); same(n, False, 'the first effect added')
        click(n); same(n, True, 'out'); clear(n); empty(n, 'out, then emptied'); check(off(n) is False, f'{n}: an emptied rack is not out', off(n))
        add(n); same(n, False, 'out, emptied, the first effect added')
        click(n); call('/fx', {'app': 'master' if n == 'MASTER' else n, 'index': 0, 'do': 'remove'}); time.sleep(0.4); empty(n, 'out, the only effect removed')
        call('/fx', {'app': 'master' if n == 'MASTER' else n, 'do': 'undo'}); until(lambda: len(rack(n)['fx']) == 1); time.sleep(0.4); same(n, False, 'and Undo brings it back')
        clear(n); call('/rack', {'app': IDS[n], 'bypass': True}); empty(n, 'POST /rack out on an empty rack'); add(n); same(n, False, 'then the first effect added')
    # a rack left out WITH effects stays out over a restart
    click(A); same(A, True, 'out before the restart'); bench.stop(clean=False); bench.start(d); until(lambda: len(rack(A)['fx']) == 1); time.sleep(1); same(A, True, 'after the restart'); click(A); same(A, False, 'then a click')

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(d, shots)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
