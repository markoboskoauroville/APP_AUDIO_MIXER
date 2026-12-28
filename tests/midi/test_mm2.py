#!/usr/bin/env python3
"""AAM-MM2 (v96): see run.sh. A strip's mute and MASTER's are mapped to a note or a CC button; each press flips once (note on; CC above 0 after 0),
the release does nothing; kept over a restart; the tile is highlighted in map mode.   test_mm2.py <AAM.app> [picture folder]   v95 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, click, picture, copper, A, B, NAME
ROOT = HERE + '/../..'
def muted(n=A): return call('/status')['master']['mute'] if n == 'master' else next(a for a in call('/apps')['apps'] if a['name'] == n)['mute']
def maps(): return {m['control']: (m['channel'], 'note' if 'note' in m else 'cc', m.get('note', m.get('cc'))) for m in midi().get('mappings', [])}
def main(app, shots):
    d = tempfile.mkdtemp(); src = None
    def send(st, a, b): src.stdin.write(f'{st} {a} {b}\n'); src.stdin.flush(); src.stdout.readline()
    def flips(msg, n):
        was = muted(n); send(*msg); ok = until(lambda: muted(n) != was, 3); time.sleep(0.2); return ok and muted(n) != was
    def still(msg, n): was = muted(n); send(*msg); time.sleep(0.5); return muted(n) == was
    def presses(on, off, n, what):
        ok = [flips(on, n), still(off, n), flips(on, n), still(off, n)]
        check(all(ok), what + ': flips once per press, the release does nothing', ok)
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(app, d); bench.start(d); call('/bench/size', {'w': 1300, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        call('/bench/master', {'settable': True, 'can_mute': True}); call('/set', {'app': A, 'mute': False}); call('/master', {'mute': False})
        am, bm, mm = ident() + '.mute', ident(B) + '.mute', 'master.mute'
        # his way: the button, a click on the name tile, a press
        plain = picture(d + '/off.png')
        post(do='mode', on=True); until(lambda: button('midi-map.' + am))
        spots = {n: button('midi-map.' + n) for n in (am, bm, mm)}; check(all(spots.values()), 'name tiles of the strips and MASTER are highlighted', spots)
        if not all(spots.values()): return
        was = muted(); click(spots[am]); check(until(lambda: midi()['selected'] == am), 'a click chooses the tile', midi()['selected']); check(muted() == was, 'and does not mute', muted())
        send(0x90, 60, 100); check(until(lambda: maps() == {am: (1, 'note', 60)}), 'note 60 on channel 1 is memorized', maps()); send(0x80, 60, 0); check(muted() == was, 'in map mode nothing is muted')
        post(do='select', control=mm); send(0xB1, 20, 127); check(until(lambda: maps().get(mm) == (2, 'cc', 20)), 'CC 20 on channel 2 for MASTER mute', maps()); send(0xB1, 20, 0)
        post(do='select', control=bm)
        time.sleep(0.5); out = (shots or d) + '/mute_map.png'; shot = picture(out)
        (ca, ta), (_, tb) = copper(shot, spots[bm], 72, 32), copper(shot, spots[am], 66, 28); (cb, _), (_, pa) = copper(plain, spots[bm], 72, 32), copper(plain, spots[am], 66, 28)
        check(ca > cb + 0.01, 'picture: the chosen tile has the outline', (ca, cb)); check(abs(tb[0] - pa[0]) + abs(tb[1] - pa[1]) + abs(tb[2] - pa[2]) > 8, 'picture: a mapped tile is tinted', (tb, pa))
        post(do='mode', on=False)
        presses((0x90, 60, 100), (0x80, 60, 0), A, 'note'); presses((0x90, 60, 1), (0x90, 60, 0), A, 'note with a velocity 0 release')
        presses((0xB1, 20, 127), (0xB1, 20, 0), 'master', 'CC button on MASTER')
        check(flips((0xB1, 20, 127), 'master'), 'CC: a press'); check(still((0xB1, 20, 100), 'master'), 'CC: another value above 0 without a 0 is no press'); send(0xB1, 20, 0)
        check(still((0x90, 61, 100), A) and still((0x91, 60, 100), A) and still((0xB0, 60, 127), A), 'another note, channel or a CC of the same number: nothing')
        check(still((0x90, 60, 100), B), 'another strip stands still'); send(0x80, 60, 0)
        r = post(do='map', control=B + '.mute', channel=3, note=40); check(r.get('ok') is True and maps().get(bm) == (3, 'note', 40), 'POST map: a mute to a note by the strip\'s name', r)
        had = maps(); bad = [post(do='map', control=A, channel=1, note=5), post(do='map', control=am, channel=1, note=128), post(do='map', control=am, channel=1, note=1, cc=1), post(do='map', control='nobody.mute', channel=1, note=1)]
        check(all(r.get('ok') is False for r in bad) and maps() == had, 'wrong calls are refused (a fader takes a cc)', bad)
        bench.stop(clean=False); bench.start(d); time.sleep(1); call('/bench/master', {'settable': True, 'can_mute': True})
        check(maps() == {am: (1, 'note', 60), bm: (3, 'note', 40), mm: (2, 'cc', 20)}, 'after a restart the mappings are there', maps()); until(lambda: NAME in midi()['sources'])
        presses((0x90, 60, 100), (0x80, 60, 0), A, 'after a restart, note'); presses((0xB1, 20, 127), (0xB1, 20, 0), 'master', 'after a restart, CC')
        check(post(do='unmap', control=am).get('ok') is True and am not in maps(), 'POST unmap'); check(still((0x90, 60, 100), A), 'unmapped: the note mutes nothing')
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
