#!/usr/bin/env python3
"""AAM-MM6 (v100): see run.sh. The controls with no Live twin map too: RESET, Test duck, duck depth (a CC knob) and a plug-in's snapshots
(<strip>.fx.<n>.snapshot takes one, .snapshot.<name> recalls it). One press does what the button does.   test_mm6.py <AAM.app> [picture folder]   v99 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, db, ident, button, click, picture, A, NAME
def fx(): return next(a for a in call('/apps')['apps'] if a['name'] == A)['fx']
def snaps(): return fx()[0]['snapshots']
def current(): return fx()[0]['snapshot']
def duck(): return call('/status')['duck_db']
def depth(): return call('/status')['duck_depth']
def popped(i): return next((b for b in call('/ui')['buttons']['gear'] if b['id'] == i), None)      # the popover that is open, the gear or another
def maps(): return {m['control']: (m['channel'], 'note' if 'note' in m else 'cc', m.get('note', m.get('cc'))) for m in midi().get('mappings', [])}
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(st, a, b): src.stdin.write(f'{st} {a} {b}\n'); src.stdin.flush(); src.stdout.readline()
    def press(n, ch=0): send(0x90 + ch, n, 100); time.sleep(0.15); send(0x80 + ch, n, 0); time.sleep(0.15)
    def choose(spot, control, note=None, cc=None, win=None):
        call('/bench/click', dict({'x': spot['x'], 'y': spot['y']}, **({'win': win} if win else {})))
        ok = until(lambda: midi()['selected'] == control); check(ok, 'a click chooses ' + control.rsplit('|', 1)[-1], midi()['selected'])
        if note is not None: send(0x90, note, 100); send(0x80, note, 0); want = (1, 'note', note)
        else: send(0xB0, cc, 127); send(0xB0, cc, 0); want = (1, 'cc', cc)
        check(until(lambda: maps().get(control) == want), f'{control}: learned', maps())
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        a = ident(); call('/fx', {'app': a, 'add': 'AUHipass'}); until(lambda: len(fx()) == 1, 20)
        call('/ui', {'panel': A}); call('/ui', {'mixer_width': 1210}); time.sleep(1.5)
        if fx()[0]['open']: call('/fx', {'app': a, 'index': 0, 'do': 'toggle'})
        time.sleep(0.5)
        take, one, two = a + '.fx.0.snapshot', a + '.fx.0.snapshot.Snapshot 1', a + '.fx.0.snapshot.Snapshot 2'
        # his way: map mode, a click, a press
        post(do='mode', on=True); until(lambda: button('midi-map.reset'))
        spots = {'reset': button('midi-map.reset'), 'duckdepth': button('midi-map.duckdepth'), take: button('midi-snap.' + take)}
        check(all(spots.values()), 'RESET, DUCK DEPTH and the camera are highlighted', [n for n, b in spots.items() if not b])
        if not all(spots.values()): return
        call('/set', {'app': A, 'db': -10})
        choose(spots['reset'], 'reset', note=60); check(db() == -10, 'and RESET is not done in map mode', db())
        was = depth(); choose(spots['duckdepth'], 'duckdepth', cc=30); check(depth() == was, 'the depth stands still in map mode', depth())
        choose(spots[take], take, note=62); check(snaps() == [], 'and no snapshot is taken', snaps())
        call('/window', {'settings': True}); check(until(lambda: popped('test-duck')), 'the gear has Test duck')
        choose(popped('test-duck'), 'duck', note=64, win='pop'); check(duck() == 0, 'and no duck in map mode', duck())
        call('/window', {'settings': False}); time.sleep(0.5)
        post(do='mode', on=False); time.sleep(0.3)
        press(60); check(until(lambda: db() == 0), 'the note for RESET: the fader is back at 0 dB', db())
        press(64); check(until(lambda: duck() < 0), 'the note for Test duck: ducked', duck()); press(64); check(until(lambda: duck() == 0), 'once more: not ducked', duck())
        send(0xB0, 30, 0); check(until(lambda: depth() == -60), 'CC 0: depth -60 dB', depth()); send(0xB0, 30, 127); check(until(lambda: depth() == -3), 'CC 127: depth -3 dB', depth())
        press(62); check(until(lambda: snaps() == ['Snapshot 1']), 'the note for the camera takes Snapshot 1', snaps()); press(62); check(until(lambda: snaps() == ['Snapshot 1', 'Snapshot 2']), 'once more: Snapshot 2', snaps())
        # recall: a row of the list
        post(do='mode', on=True); time.sleep(0.5); call('/bench/press', {'name': 'snapshot-list'})
        check(until(lambda: popped('midi-snap.' + one)), 'the rows of the snapshot list are highlighted', [b['id'] for b in call('/ui')['buttons']['gear']])
        if popped('midi-snap.' + one):
            choose(popped('midi-snap.' + one), one, note=65, win='pop'); check(current() == 'Snapshot 2', 'and nothing is recalled', current())
            time.sleep(0.4); shot = (shots or d) + '/snapshot_rows.png'; bench.shot(shot, pop=True)
        call('/bench/key', {'chars': '\x1b', 'code': 53, 'win': 'pop'}); time.sleep(0.5)
        time.sleep(0.5); picture((shots or d) + '/buttons_map.png')
        post(do='mode', on=False); time.sleep(0.3)
        press(65); check(until(lambda: current() == 'Snapshot 1'), 'the note for the row recalls Snapshot 1', current()); press(65); check(current() == 'Snapshot 1', 'again: still Snapshot 1', current())
        # the API, the list, a rename, a restart
        r = post(do='map', control=A + '.fx.0.snapshot.Snapshot 2', channel=2, note=66); check(r.get('ok') is True and two in maps(), 'POST map: a recall by the strip\'s name', r)
        had = maps(); bad = [post(do='map', control=A + '.fx.0.snapshot.Nothing', channel=1, note=1), post(do='map', control='duckdepth', channel=1, note=1), post(do='range', control='duckdepth', min=-6),
                             post(do='range', control='reset', min=-6), post(do='invert', control=take)]
        check(all(x.get('ok') is False for x in bad) and maps() == had, 'wrong calls are refused', [x.get('ok') for x in bad])
        got = {m['control']: (m['path'], m['what'], 'min' in m) for m in midi()['mappings']}
        check(got.get('reset') == ('AAM | Mixer', 'RESET', False) and got.get('duck', ('', ''))[1] == 'Test duck' and got.get('duckdepth', ('', ''))[1] == 'Duck depth' and got.get(one, ('', ''))[1] == 'Snapshot 1' and got.get(take, ('', ''))[1] == 'Camera',
              'the list names them, without Min and Max', got)
        r = call('/fx', {'app': a, 'index': 0, 'do': 'snapshot_rename', 'name': 'Snapshot 1', 'to': 'Vocal'}); vocal = a + '.fx.0.snapshot.Vocal'
        check(r.get('ok') is True and until(lambda: vocal in maps() and one not in maps()), 'a renamed snapshot keeps its mapping', (r.get('ok'), list(maps())))
        had = maps(); bench.stop(clean=False); bench.start(d); until(lambda: len(fx()) == 1, 30)
        check(maps() == had and len(had) == 6, 'after a restart the mappings are there', maps()); until(lambda: NAME in midi()['sources']); time.sleep(2)
        press(66, 1); check(until(lambda: current() == 'Snapshot 2'), 'after a restart a recall works', current()); press(65); check(until(lambda: current() == 'Vocal'), 'and the renamed one', current())
        call('/set', {'app': A, 'db': -10}); press(60); check(until(lambda: db() == 0), 'and RESET', db())
        check(post(do='unmap', control='reset').get('ok') is True and 'reset' not in maps(), 'POST unmap')
        call('/set', {'app': A, 'db': -10}); press(60); time.sleep(0.4); check(db() == -10, 'unmapped: the note does nothing', db())
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
