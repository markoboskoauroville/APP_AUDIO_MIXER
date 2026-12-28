#!/usr/bin/env python3
"""AAM-MM7b (v102): see run.sh. A plug-in parameter's mapping has Min and Max as a fader's, in the parameter's own unit: typed in the list, inverted by
the right click, CC 0 = Min, 127 = Max, 64 the middle of its logarithmic way; kept over a restart, gone with the mapping.
  test_mm7b.py <AAM.app> [picture folder]      v101 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, picture, A, NAME
WIDE, CELL = 500, 66                                              # MidiList.width; Max and Min are its last two columns
def rack(): return next(a for a in call('/apps')['apps'] if a['name'] == A)['fx']
def params(i=0): return {p['name']: p for p in call(f'/fx/params?app={A}&index={i}').get('params', [])}
def entry(c): return next((m for m in midi().get('mappings', []) if m['control'] == c), {})
def rng(c): e = entry(c); return (e.get('min'), e.get('max'))
def near(a, b): return None not in a and all(abs(x - y) < 0.05 for x, y in zip(a, b))
def key(chars, code=0): call('/bench/key', {'chars': chars, 'code': code}); time.sleep(0.04)
def type_in(c, which, text, end=('\r', 36)):
    call('/bench/click', {'x': WIDE - CELL * (0.5 if which == 'max' else 1.5), 'y': button('midi-row.' + c)['y']}); time.sleep(0.4)
    for ch in text: key(ch)
    key(*end); time.sleep(0.4)
def menu(c, pick):
    b = button('midi-row.' + c); call('/bench/right', {'x': b['x'], 'y': b['y'], 'pick': pick}); time.sleep(0.4); return call('/ui').get('menu', [])
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(cc, v): src.stdin.write(f'{0xB0} {cc} {v}\n'); src.stdin.flush(); src.stdout.readline()
    def gives(cc, v, n, want, what): send(cc, v); ok = until(lambda: abs(params()[n]['value'] - want) <= max(0.01, abs(want) * 0.002)); check(ok, what, (params()[n]['value'], want))
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        a = ident(); call('/fx', {'app': a, 'add': 'AUHipass'}); until(lambda: len(rack()) == 1, 20); call('/ui', {'panel': A}); time.sleep(2)
        P = params(); cn = next(n for n in P if 'cutoff' in n.lower()); rn = next(n for n in P if 'resonance' in n.lower())
        cut, res = P[cn]['control'], P[rn]['control']; lo, hi = P[cn]['min'], P[cn]['max']
        check(P[cn].get('unit') == 'Hz' and P[rn].get('unit') == 'dB', 'GET /fx/params tells the units', (P[cn].get('unit'), P[rn].get('unit')))
        post(do='map', control=cut, channel=1, cc=40); post(do='map', control=res, channel=1, cc=41); post(do='map', control='duckdepth', channel=1, cc=43)
        check(near(rng(cut), (lo, hi)) and near(rng(res), (P[rn]['min'], P[rn]['max'])), 'a new mapping: the parameter\'s whole way', (rng(cut), rng(res)))
        check('min' not in entry('duckdepth'), 'duck depth has none (as since v100)', entry('duckdepth'))
        if None in rng(cut): return                                # v101 ends here, red
        check(entry(cut).get('unit') == 'Hz', 'the mapping tells its unit', entry(cut))
        # typed in the list
        post(do='mode', on=True); until(lambda: button('midi-row.' + cut)); time.sleep(0.5)
        type_in(cut, 'min', '200'); check(near(rng(cut), (200, hi)), 'Min 200 typed in the list', rng(cut))
        type_in(cut, 'max', '2 kHz'); check(near(rng(cut), (200, 2000)), 'Max 2 kHz typed in the list', rng(cut))
        type_in(cut, 'max', 'abc'); check(near(rng(cut), (200, 2000)), 'no number: nothing changes', rng(cut))
        type_in(cut, 'max', '900', end=('\x1b', 53)); check(near(rng(cut), (200, 2000)), 'Escape: nothing changes', rng(cut))
        type_in(cut, 'min', '1'); check(near(rng(cut), (lo, 2000)), 'below the parameter: its lowest', rng(cut))
        type_in(cut, 'min', '200 Hz'); type_in(res, 'min', '-6,5 dB'); check(near(rng(cut), (200, 2000)) and near(rng(res), (-6.5, P[rn]['max'])), 'a comma and the unit are read', (rng(cut), rng(res)))
        time.sleep(0.4); out = (shots or d) + '/params_minmax.png'; im, k, top = picture(out); y = button('midi-row.' + cut)['y']
        for w, x in (('Min', WIDE - 2 * CELL), ('Max', WIDE - CELL)):
            lit = sum(min(p) > 150 for p in im.crop([int(v * k) for v in (x + 6, y - 8 + top, x + CELL, y + 8 + top)]).getdata()); check(lit > 60, f'picture: {w} is filled', lit)
        post(do='mode', on=False); time.sleep(0.3)
        mid = 200 * (2000 / 200) ** (64 / 127)
        gives(40, 0, cn, 200, 'CC 0 gives Min'); gives(40, 127, cn, 2000, 'CC 127 gives Max'); gives(40, 64, cn, mid, 'CC 64: the middle of its logarithmic way')
        gives(41, 0, rn, -6.5, 'the resonance: CC 0 gives its Min')
        # inverted
        post(do='mode', on=True); until(lambda: button('midi-row.' + cut)); time.sleep(0.5)
        had = menu(cut, 'Invert Range'); check('Invert Range' in had, 'right click on the row: Invert Range', had); check(until(lambda: near(rng(cut), (2000, 200))), 'Invert Range swaps them', rng(cut))
        post(do='mode', on=False); time.sleep(0.3)
        gives(40, 0, cn, 2000, 'inverted: CC 0 gives 2000 Hz'); gives(40, 127, cn, 200, 'inverted: CC 127 gives 200 Hz'); gives(40, 64, cn, 2000 * (200 / 2000) ** (64 / 127), 'inverted: CC 64 between them')
        # the API
        was = midi()['mappings']
        bad = [post(do='range', control=cut), post(do='range', control=cut, min='x'), post(do='range', control=cut, min=True), post(do='range', control=cut, min='-inf'), post(do='range', control=cut, min=lo - 1),
               post(do='range', control=cut, max=hi + 1), post(do='range', control=cut, min=300, max=hi * 2), post(do='range', control='duckdepth', min=-20), post(do='invert', control='duckdepth')]
        check(all(r.get('ok') is False for r in bad) and midi()['mappings'] == was, 'wrong values are refused, nothing changes', [r.get('ok') for r in bad])
        check('Hz' in bad[4].get('error', ''), 'and the refusal names the range in the unit', bad[4])
        r = post(do='range', control=A + '.fx.0.' + cut.rsplit('.', 1)[1], min=500, max=5000); check(r.get('ok') is True and near(rng(cut), (500, 5000)), 'POST range', rng(cut))
        post(do='invert', control=cut); check(near(rng(cut), (5000, 500)), 'POST invert', rng(cut))
        # kept over a restart
        time.sleep(2); bench.stop(clean=False); bench.start(d); until(lambda: len(rack()) == 1, 30); until(lambda: NAME in midi()['sources']); time.sleep(2)
        check(until(lambda: near(rng(cut), (5000, 500)) and near(rng(res), (-6.5, P[rn]['max']))), 'kept over a restart', (rng(cut), rng(res)))
        gives(40, 0, cn, 5000, 'after it CC 0 gives Min'); gives(40, 127, cn, 500, 'and CC 127 gives Max')
        # gone with the mapping
        post(do='unmap', control=cut); post(do='map', control=cut, channel=1, cc=40); check(near(rng(cut), (lo, hi)), 'unmapped and mapped again: the whole way', rng(cut))
        # another plug-in at its place, mapped anew: not the old one's numbers
        post(do='range', control=cut, min=300, max=400); call('/fx', {'app': a, 'index': 0, 'do': 'remove'}); until(lambda: len(rack()) == 0); call('/fx', {'app': a, 'add': 'AULowpass'}); until(lambda: len(rack()) == 1, 20); time.sleep(1)
        q = next(p for p in params().values() if p['control'] == cut); post(do='map', control=cut, channel=1, cc=40); check(near(rng(cut), (q['min'], q['max'])), 'another plug-in at its place starts with its whole way', rng(cut))
        n = next(n for n, p in params().items() if p['control'] == cut); gives(40, 0, n, q['min'], 'and the knob moves the new one')
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
