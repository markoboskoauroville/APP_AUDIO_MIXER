#!/usr/bin/env python3
"""AAM-MM5 (v99): see run.sh. Every fader mapping has Min and Max, typed in the list, and Invert Range (right click on the row), as in Live:
Min -20 Max 0: CC 0 gives -20 dB, 127 gives 0; inverted the other way. A button's row has neither. Kept over a restart; gone with the mapping.
  test_mm5.py <AAM.app> [picture folder]      v98 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, db, ident, button, picture, law, A, NAME
WIDE = 500                                                        # MidiList.width; Max and Min are its last two columns, 66 each (v102)
def entry(c): return next((m for m in midi().get('mappings', []) if m['control'] == c), {})
def rng(c): e = entry(c); return (e.get('min'), e.get('max'))
def near(a, b): return None not in a and all(abs(x - y) < 0.05 for x, y in zip(a, b))
def between(lo, hi, v):
    """the fader's travel between Min and Max, 0 ... 127, in dB"""
    def pos(d):
        a, b = 0.0, 127.0
        for _ in range(40):
            m = (a + b) / 2; a, b = (m, b) if law(m) < d else (a, m)
        return a
    return law(pos(lo) + v / 127 * (pos(hi) - pos(lo)))
def field(c, which):
    b = button('midi-row.' + c); return {'x': WIDE - (33 if which == 'max' else 99), 'y': b['y']}
def key(chars, code=0): call('/bench/key', {'chars': chars, 'code': code}); time.sleep(0.04)
def type_in(c, which, text, end=('\r', 36)):
    call('/bench/click', field(c, which)); time.sleep(0.4)
    for ch in text: key(ch)
    if end: key(*end)
    time.sleep(0.4)
def menu(c, pick):
    b = button('midi-row.' + c); call('/bench/right', {'x': b['x'], 'y': b['y'], 'pick': pick}); time.sleep(0.4); return call('/ui').get('menu', [])
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(st, a, b): src.stdin.write(f'{st} {a} {b}\n'); src.stdin.flush(); src.stdout.readline()
    def gives(v, want, what, n=A): send(0xB0, 21, v); ok = until(lambda: abs(db(n) - want) < 0.05); check(ok, what, (db(n), want))
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1300, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        f = ident(); mu = f + '.mute'
        post(do='map', control=A, channel=1, cc=21); post(do='map', control=A + '.mute', channel=1, note=60)
        check(rng(f) == (-60, 12), 'a new fader mapping: its whole way, -inf to +12', rng(f))
        check(entry(mu) != {} and 'min' not in entry(mu) and 'max' not in entry(mu), 'a button has no Min and Max', entry(mu))
        post(do='mode', on=True); until(lambda: button('midi-row.' + f)); time.sleep(0.5)
        check(bool(button('midi-sort.min') and button('midi-sort.max')), 'the list has the columns Min and Max')
        type_in(f, 'min', '-20'); check(near(rng(f), (-20, 12)), 'Min -20 typed in the list', rng(f))
        type_in(f, 'max', '0'); check(near(rng(f), (-20, 0)), 'Max 0 typed in the list', rng(f))
        type_in(f, 'max', 'abc'); check(near(rng(f), (-20, 0)), 'no number: nothing changes', rng(f))
        type_in(f, 'max', '6', end=('\x1b', 53)); check(near(rng(f), (-20, 0)), 'Escape: nothing changes', rng(f))
        type_in(f, 'max', '99'); check(near(rng(f), (-20, 12)), 'above the fader: its top', rng(f))
        type_in(f, 'max', '0,0 dB'); check(near(rng(f), (-20, 0)), 'a comma and dB are read', rng(f))
        post(do='rows', controls=[f]); type_in(f, 'min', '', end=None); key('\x7f', 51); time.sleep(0.3)
        check(entry(f) != {}, 'Delete in a field edits the number, it removes no mapping', midi()['mappings']); key('\x1b', 53); time.sleep(0.3)
        check(near(rng(f), (-20, 0)), 'and Escape leaves Min as it was', rng(f))
        time.sleep(0.4); picture((shots or d) + '/range.png')
        post(do='mode', on=False); time.sleep(0.3)
        gives(0, -20, 'Min -20 Max 0: CC 0 gives -20 dB'); gives(127, 0, 'CC 127 gives 0 dB'); gives(64, between(-20, 0, 64), 'CC 64 lies between, on the fader\'s own way')
        # Invert Range, by the right click on the row
        post(do='mode', on=True); until(lambda: button('midi-row.' + f)); time.sleep(0.5)
        had = menu(f, 'Invert Range'); check('Invert Range' in had and 'Delete Mapping' in had, 'right click on the row: Invert Range, Delete Mapping', had)
        check(until(lambda: near(rng(f), (0, -20))), 'Invert Range swaps them', rng(f))
        had = menu(mu, ''); check('Invert Range' not in had and 'Delete Mapping' in had, 'a button\'s row has no Invert Range', had)
        post(do='mode', on=False); time.sleep(0.3)
        gives(0, 0, 'inverted: CC 0 gives 0 dB'); gives(127, -20, 'inverted: CC 127 gives -20 dB')
        # the API
        r = post(do='range', control=A, min='-inf', max=-6); check(r.get('ok') is True and near(rng(f), (-60, -6)), 'POST range', rng(f))
        r = post(do='range', control=f, max=3); check(r.get('ok') is True and near(rng(f), (-60, 3)), 'POST range, one of the two', rng(f))
        r = post(do='invert', control=A); check(r.get('ok') is True and near(rng(f), (3, -60)), 'POST invert', rng(f))
        was = midi()['mappings']
        bad = [post(do='range', control=A), post(do='range', control=A, min='x'), post(do='range', control=A, min=True), post(do='range', control=A, max=13), post(do='range', control=A, min=-61),
               post(do='range', control=A + '.mute', min=-6), post(do='invert', control=A + '.mute'), post(do='range', control='master', min=-6), post(do='invert', control='nobody')]
        check(all(r.get('ok') is False for r in bad) and midi()['mappings'] == was, 'wrong calls are refused', [r.get('ok') for r in bad])
        # kept over a restart
        r = post(do='range', control=A, min=-20, max=0); check(near(rng(f), (-20, 0)), 'set before the restart', (r, rng(f))); bench.stop(clean=False); bench.start(d); time.sleep(1)
        check(until(lambda: near(rng(f), (-20, 0))), 'kept over a restart', rng(f))
        # gone with the mapping
        post(do='unmap', control=A); post(do='map', control=A, channel=1, cc=21); check(rng(f) == (-60, 12), 'unmapped and mapped again: the whole way', rng(f))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
