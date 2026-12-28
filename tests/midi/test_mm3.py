#!/usr/bin/env python3
"""AAM-MM3 (v97): see run.sh. The rack's In, its PRE/POST and a plug-in's own switch are mapped to a note or a CC button: each press flips once,
the release does nothing; MASTER's rack too; kept over a restart; the controls are highlighted in map mode.   test_mm3.py <AAM.app> [picture folder]   v96 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, click, picture, copper, A, NAME
FX = ('AUHipass', 'AULowpass')
def app(n=A): return call('/status')['master']['rack'] if n == 'master' else next(a for a in call('/apps')['apps'] if a['name'] == n)
def rack_in(n=A): r = app(n); return not r['bypass' if n == 'master' else 'rack_bypass']
def place(n=A): return app(n)['fader' if n == 'master' else 'rack_fader']
def on(i, n=A): return not app(n)['fx'][i]['bypass']
def maps(): return {m['control']: (m['channel'], 'note' if 'note' in m else 'cc', m.get('note', m.get('cc'))) for m in midi().get('mappings', [])}
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(st, a, b): src.stdin.write(f'{st} {a} {b}\n'); src.stdin.flush(); src.stdout.readline()
    def flips(msg, read):
        was = read(); send(*msg); ok = until(lambda: read() != was, 3); time.sleep(0.2); return ok and read() != was
    def still(msg, read): was = read(); send(*msg); time.sleep(0.5); return read() == was
    def presses(on_, off_, read, what):
        ok = [flips(on_, read), still(off_, read), flips(on_, read), still(off_, read)]
        check(all(ok), what + ': flips once per press, the release does nothing', ok)
    def note(n, ch=0): return (0x90 + ch, n, 100), (0x80 + ch, n, 0)
    def cc(n, ch=0): return (0xB0 + ch, n, 127), (0xB0 + ch, n, 0)
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        a = ident()
        for n, key in ((A, a), ('master', 'master')):
            for k, u in enumerate(FX): call('/fx', {'app': key, 'add': u}); until(lambda: len(app(n)['fx']) == k + 1, 20)
        call('/ui', {'panel': A}); call('/ui', {'mixer_width': 1210}); time.sleep(1.5)         # v99: the list takes 440 pt left of the strips; his strip stays in view
        for i in range(2):
            if app()['fx'][i]['open']: call('/fx', {'app': a, 'index': i, 'do': 'toggle'})
        time.sleep(1)
        rk, pl, f0, f1, mr, mp, mf = a + '.rack', a + '.place', a + '.fx.0', a + '.fx.1', 'master.rack', 'master.place', 'master.fx.0'
        # his way: the button, a click on the control, a press
        plain = picture(d + '/off.png')
        post(do='mode', on=True); until(lambda: button('midi-map.' + rk))
        spots = {n: button('midi-map.' + n) for n in (rk, pl, f0, f1, mr, mp, mf)}; spots['card'] = button('midi-card.' + f0)
        check(all(spots.values()), 'In, PRE/POST, the slots and the drawer card are highlighted (MASTER too)', [n for n, b in spots.items() if not b])
        if not all(spots.values()): return
        was = (rack_in(), place(), on(0)); click(spots[rk]); check(until(lambda: midi()['selected'] == rk), 'a click chooses In', midi()['selected']); check((rack_in(), place(), on(0)) == was, 'and does not switch it')
        send(0x90, 60, 100); check(until(lambda: maps() == {rk: (1, 'note', 60)}), 'note 60 is memorized for In', maps()); send(0x80, 60, 0); check(rack_in() == was[0], 'in map mode nothing is switched')
        click(spots[pl]); check(until(lambda: midi()['selected'] == pl), 'a click chooses PRE/POST', midi()['selected']); check(place() == was[1], 'and does not move the rack')
        send(0xB0, 20, 127); check(until(lambda: maps().get(pl) == (1, 'cc', 20)), 'CC 20 for PRE/POST', maps()); send(0xB0, 20, 0)
        click(spots[f0]); check(until(lambda: midi()['selected'] == f0), 'a click on the slot chooses the plug-in', midi()['selected']); check(on(0) == was[2], 'and does not switch it')
        send(0x90, 62, 100); check(until(lambda: maps().get(f0) == (1, 'note', 62)), 'note 62 for the first plug-in', maps()); send(0x80, 62, 0)
        click(spots['card']); check(until(lambda: midi()['selected'] == f0), 'the card\'s power icon chooses the same', midi()['selected']); check(on(0) == was[2], 'and does not switch it')
        r = [post(do='map', control=A + '.fx.1', channel=2, cc=21), post(do='map', control='master.rack', channel=3, note=40), post(do='map', control='master.place', channel=3, cc=41), post(do='map', control='master.fx.0', channel=3, note=42)]
        check(all(x.get('ok') is True for x in r), 'POST map: by the strip\'s name and for MASTER', r)
        had = maps(); bad = [post(do='map', control=A + '.fx', channel=1, note=5), post(do='map', control=A + '.fx.x', channel=1, note=5), post(do='map', control='nobody.rack', channel=1, note=1), post(do='map', control=A, channel=1, note=5)]
        check(all(x.get('ok') is False for x in bad) and maps() == had, 'wrong calls are refused', bad)
        time.sleep(0.5); calm = picture(d + '/calm.png'); post(do='select', control=f1); time.sleep(0.5); out = (shots or d) + '/rack_map.png'; shot = picture(out)
        (ca, ta) = copper(shot, spots[f1], 80, 22); (cb, _) = copper(calm, spots[f1], 80, 22); check(ca > cb + 0.05, 'picture: the chosen slot has the outline', (ca, cb))
        for n in (rk, pl, f0):
            (_, t), (_, p) = copper(shot, spots[n], 24, 12), copper(plain, spots[n], 24, 12); check(sum(abs(x - y) for x, y in zip(t, p)) > 8, 'picture: tinted ' + n.rsplit('.', 2)[-1], (t, p))
        post(do='mode', on=False)
        def run(tag):
            presses(*note(60), rack_in, tag + 'In by a note'); presses(*cc(20), place, tag + 'PRE/POST by a CC')
            presses(*note(62), lambda: on(0), tag + 'plug-in 1 by a note'); presses(*cc(21, 1), lambda: on(1), tag + 'plug-in 2 by a CC')
            presses(*note(40, 2), lambda: rack_in('master'), tag + 'MASTER In'); presses(*cc(41, 2), lambda: place('master'), tag + 'MASTER PRE/POST'); presses(*note(42, 2), lambda: on(0, 'master'), tag + 'MASTER plug-in')
        run('')
        check(rack_in() and on(0) and on(1) and place() == was[1], 'everything is back as it was', (rack_in(), on(0), on(1), place()))
        check(still((0x90, 61, 100), rack_in) and still((0x91, 60, 100), rack_in) and still((0xB0, 60, 127), rack_in), 'another note, channel or a CC of the same number: nothing')
        send(0x80, 61, 0); send(0x81, 60, 0)
        # In out: a press on a plug-in's note is a click on it (v87): the rack comes in with that one alone
        send(0x90, 60, 100); until(lambda: not rack_in()); send(0x80, 60, 0); send(0x90, 62, 100)
        check(until(lambda: rack_in() and on(0) and not on(1), 3), 'with the rack out, a plug-in press brings it in with that one alone', (rack_in(), on(0), on(1))); send(0x80, 62, 0)
        post(do='map', control=a + '.fx.7', channel=4, note=1); check(still((0x93, 1, 100), lambda: (on(0), on(1))), 'a slot with no plug-in: nothing'); send(0x83, 1, 0); post(do='unmap', control=a + '.fx.7')
        had = maps(); bench.stop(clean=False); bench.start(d); until(lambda: len(app()['fx']) == 2 and len(app('master')['fx']) == 2, 30)
        check(maps() == had and len(had) == 7, 'after a restart the mappings are there', maps()); until(lambda: NAME in midi()['sources'])
        time.sleep(2); run('after a restart, ')
        check(post(do='unmap', control=rk).get('ok') is True and rk not in maps(), 'POST unmap'); check(still((0x90, 60, 100), rack_in), 'unmapped: the note switches nothing')
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
