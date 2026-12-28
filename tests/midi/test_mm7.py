#!/usr/bin/env python3
"""AAM-MM7 (v101): see run.sh. Plug-in parameters: in map mode the parameter moved last in the plug-in's own interface is the chosen one, the next knob
takes it; CC 0 / 127 = its min / max; kept over a restart; the list's Name is readable whole.   test_mm7.py <AAM.app> [picture folder]   v100 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, db, ident, button, picture, A, NAME
def rack(): return next(a for a in call('/apps')['apps'] if a['name'] == A)['fx']
def params(i=0): return {p['name']: p for p in call(f'/fx/params?app={A}&index={i}').get('params', [])}
def value(n, i=0): return params(i)[n]['value']
def maps(): return {m['control']: (m['channel'], m.get('cc')) for m in midi().get('mappings', [])}
def dot():
    """AUHipass draws a dot: along = cutoff, up = resonance. Its place at the default 6.9 kHz, 0 dB, seen in a picture of the card."""
    c = next(c for c in call('/ui')['cards'] if c['name'] == 'AUHipass'); x, y, w, h = [float(v) for v in re.findall(r'-?[\d.]+', c['in_window'])]
    return x + 405, 760 - y - h + 158.5
def drag(x, y, dx, dy): call('/bench/drag', {'x': x, 'y': y, 'to_x': x + dx, 'to_y': y + dy})
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(cc, v, ch=1): src.stdin.write(f'{0xB0 + ch - 1} {cc} {v}\n'); src.stdin.flush(); src.stdout.readline()
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        a = ident(); call('/fx', {'app': a, 'add': 'AUHipass'}); until(lambda: len(rack()) == 1, 20); call('/ui', {'panel': A}); time.sleep(2)
        P = params(); check(len(P) == 2, 'GET /fx/params lists the two parameters', P)
        if len(P) != 2: P = {'cutoff frequency': {'control': a + '.fx.0.0', 'min': 10, 'max': 22050}, 'resonance': {'control': a + '.fx.0.1'}}
        cut, res = [next(p for n, p in P.items() if w in n.lower()) for w in ('cutoff', 'resonance')]
        cn = next(n for n in P if 'cutoff' in n.lower()); rn = next(n for n in P if 'resonance' in n.lower())
        # not in map mode: a move in the plug-in chooses nothing
        x, y = dot(); drag(x, y, -40, 0); time.sleep(0.6); check(midi()['selected'] is None, 'map mode off: a move chooses nothing')
        # his way: map mode, a move in the plug-in's interface, a turn
        post(do='mode', on=True); time.sleep(1.2); check(midi()['selected'] is None, 'map mode on: nothing is chosen by itself', midi()['selected'])
        x, y = dot(); drag(x - 40, y, -40, 0)
        ok = until(lambda: midi()['selected'] == cut['control']); check(ok, 'the moved cutoff is the chosen control', midi()['selected'])
        if not ok: return
        drag(x - 80, y, 0, -30); check(until(lambda: midi()['selected'] == res['control']), 'then the resonance, moved last', midi()['selected'])
        send(41, 3); check(until(lambda: maps().get(res['control']) == (1, 41)), 'CC 41 is memorized for it', maps())
        drag(x - 80, y - 30, 30, 0); check(until(lambda: midi()['selected'] == cut['control']), 'the cutoff again', midi()['selected'])
        was = value(cn); send(40, 9); check(until(lambda: maps().get(cut['control']) == (1, 40)), 'CC 40 is memorized for the cutoff', maps()); check(value(cn) == was, 'and it stands still in map mode', value(cn))
        check('AUHipass' in midi()['status'] and cn in midi()['status'], 'the line names plug-in and parameter', midi()['status'])
        got = {m['control']: (m['path'], m['what']) for m in midi()['mappings']}; check(got[cut['control']] == (A + ' | AUHipass', cn), 'the list names them', got)
        # the Name column: whole. Until v100 it ended 326 pt into the list; since v102 it ends at 368, beside Min and Max
        post(do='map', control='duckdepth', channel=1, cc=43); time.sleep(0.6); out = (shots or d) + '/params_map.png'; im, k, top = picture(out)
        row = button('midi-row.' + cut['control']); box = [int(v * k) for v in (328, row['y'] - 8 + top, 366, row['y'] + 8 + top)] if row else [0, 0, 1, 1]
        check(sum(min(p) > 150 for p in im.crop(box).getdata()) > 60, 'picture: the parameter name is whole', box)
        post(do='mode', on=False); time.sleep(0.3)
        for cc, n, p in ((40, cn, params()[cn]), (41, rn, params()[rn])):
            for v, w in ((0, p['min']), (127, p['max'])): send(cc, v); check(until(lambda: abs(value(n) - w) < 0.01), f'CC {cc} = {v}: {n} {w:g}', value(n))
        send(40, 64); lo, hi = params()[cn]['min'], params()[cn]['max']; mid = value(cn) if until(lambda: value(cn) < hi) else 0
        check(lo * 5 < mid < (lo + hi) / 4, 'the middle of the knob is the middle of its logarithmic way', mid)
        check(maps() == dict(maps(), **{cut['control']: (1, 40), res['control']: (1, 41)}) and midi()['selected'] is None, 'the knob chooses nothing out of map mode')
        send(41, 0); send(40, 127); time.sleep(0.6); picture((shots or d) + '/params_knob.png')
        # a moved plug-in takes its knob along; another plug-in at its old place is not touched
        call('/fx', {'app': a, 'add': 'AULowpass'}); until(lambda: len(rack()) == 2, 20); time.sleep(1)
        call('/fx', {'app': a, 'index': 0, 'do': 'down'}); names = [r['name'] for r in rack()]
        i = next(i for i, n in enumerate(names) if 'AUHipass' in n); check(i == 1, 'the plug-in is moved', names)
        o = params(0); send(40, 0); check(until(lambda: abs(value(cn, i) - lo) < 0.01), 'its knob still moves it', value(cn, i)); check(params(0) == o, 'and not the one at its old place')
        call('/fx', {'app': a, 'index': 1, 'do': 'up'}); until(lambda: 'AUHipass' in rack()[0]['name'])
        # refusals, restart, unmap
        had = maps(); bad = [post(do='map', control=A + '.fx.0.999', channel=1, cc=1), post(do='map', control=A + '.fx.0.0', channel=1, note=1), post(do='map', control=A + '.fx.7.0', channel=1, cc=1), post(do='range', control=cut['control'], min=-6)]
        check(all(r.get('ok') is False for r in bad) and maps() == had, 'wrong calls are refused', bad)
        check(all(call(p).get('ok') is False for p in ('/fx/params', f'/fx/params?app={A}', f'/fx/params?app={A}&index=9', '/fx/params?app=Nobody&index=0')), 'and wrong questions')
        send(40, 64); time.sleep(2.5); was = value(cn); check(lo < was < hi, 'a value of the knob to keep', was); bench.stop(clean=False); bench.start(d); until(lambda: len(rack()) == 2, 30)
        check(maps() == had, 'after a restart the mappings are there', maps()); check(abs(value(cn) - was) < 0.01, 'and the value', value(cn)); until(lambda: NAME in midi()['sources']); time.sleep(2)
        send(40, 127); check(until(lambda: abs(value(cn) - hi) < 0.01), 'and the knob moves it', value(cn))
        check(post(do='unmap', control=cut['control']).get('ok') is True, 'POST unmap'); send(40, 0); time.sleep(0.4); check(abs(value(cn) - hi) < 0.01, 'unmapped: nothing moves', value(cn))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
