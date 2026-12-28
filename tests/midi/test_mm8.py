#!/usr/bin/env python3
"""AAM-MM8 (v103): see run.sh. Takeover mode of an absolute knob, one choice for all mappings, as in Live: None (the control goes to the knob at
once), Pick-up (nothing moves until the knob reaches or passes the control), Value Scaling (the control moves the knob's way, scaled, and both
meet). Chosen in the list or by POST /midi, kept over a restart; a control moved by something else has to be taken over again.
  test_mm8.py <AAM.app> [picture folder]      v102 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, picture, copper, law, db, A, NAME
def pos(d): return next(v / 100 for v in range(0, 12701) if law(v / 100) >= d - 1e-6)     # where the knob would stand for a level
def depth(): return call('/status')['duck_depth']
def params(): return {p['name']: p for p in call(f'/fx/params?app={A}&index=0').get('params', [])}
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(cc, v): src.stdin.write(f'{0xB0} {cc} {v}\n'); src.stdin.flush(); src.stdout.readline()
    def gives(cc, v, want, what, read=db):
        send(cc, v); ok = until(lambda: abs(read() - want) < 0.05); check(ok, what, (read(), round(want, 2)))
    def still(cc, v, what, read=db):
        was = read(); send(cc, v); time.sleep(0.5); check(read() == was, what, (was, read()))
    def level(x): call('/set', {'app': A, 'db': x}); until(lambda: abs(db() - x) < 0.05); time.sleep(0.2)
    def mode(m): post(do='takeover', mode=m); return midi().get('takeover')
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        check(midi().get('takeover') == 'none', 'GET /midi: takeover, None at first', midi().get('takeover'))
        if 'takeover' not in midi(): return                        # v102 ends here, red
        post(do='map', control=ident(), channel=1, cc=21)
        level(0); gives(21, 10, law(10), 'None: the fader goes to the knob at once')
        # Pick-up
        check(mode('pickup') == 'pickup', 'POST takeover pickup')
        level(0); still(21, 40, 'Pick-up: below the fader nothing moves'); still(21, 90, 'still below it: nothing')
        gives(21, 100, law(100), 'the knob passes the fader: it takes it'); gives(21, 50, law(50), 'and then the fader follows'); gives(21, 127, 12, 'up to +12')
        level(-24); still(21, 100, 'moved by something else: above it nothing moves'); gives(21, 20, law(20), 'from above it is taken too')
        level(0); still(21, 25, 'moved again: the knob has to reach it again')
        post(do='map', control=ident(), channel=1, cc=22); level(-12)
        still(22, 5, 'a knob heard for the first time, far away: nothing'); level(law(30.6)); gives(22, 30, law(30), 'the first message on the spot takes it')
        # Value Scaling
        check(mode('scaling') == 'scaling', 'POST takeover scaling'); post(do='map', control=ident(), channel=1, cc=23); level(0); t = pos(0)
        still(23, 20, 'Value Scaling: a knob heard for the first time moves nothing')
        t1 = t + 10 * (127 - t) / (127 - 20); gives(23, 30, law(t1), 'knob up 10: the fader up its share, no jump')
        t2 = t1 + 30 * (127 - t1) / (127 - 30); gives(23, 60, law(t2), 'knob up 30: its share again')
        gives(23, 127, 12, 'knob at its end: the fader at its end')
        level(-24); t = pos(-24); t1 = t - 27 * t / 127; gives(23, 100, law(t1), 'moved by something else: scaled again, downwards')
        t2 = t1 - 50 * t1 / 100; gives(23, 50, law(t2), 'further down')
        gives(23, 0, -60, 'knob at 0: the fader at silence'); gives(23, 64, law(64), 'they have met: the fader is where the knob is'); gives(23, 40, law(40), 'and follows')
        # duck depth: whole decibels, the small steps add up
        post(do='map', control='duckdepth', channel=1, cc=30); call('/duck/depth', {'db': -30}); mode('pickup')
        still(30, 10, 'Pick-up: duck depth waits', depth); gives(30, 80, round(-60 + 80 / 127 * 57), 'and is taken over', depth)
        mode('scaling'); call('/duck/depth', {'db': -51}); send(30, 80); time.sleep(0.3)
        for v in range(79, -1, -1): send(30, v)
        check(until(lambda: depth() == -60), 'Value Scaling: small steps add up to the end', depth())
        # a plug-in parameter
        a = ident(); call('/fx', {'app': a, 'add': 'AUHipass'}); until(lambda: params(), 20); time.sleep(1)
        rn = next(n for n in params() if 'resonance' in n.lower()); P = params()[rn]; lo, hi = P['min'], P['max']
        post(do='map', control=P['control'], channel=1, cc=41); res = lambda: params()[rn]['value']; mode('pickup')
        at = (res() - lo) / (hi - lo) * 127
        still(41, 0 if at > 3 else 127, 'Pick-up: a plug-in parameter waits', res)
        far = 127 if at > 3 else 0; gives(41, far, hi if far else lo, 'and is taken over', res)
        # refused
        was = midi()['takeover']; bad = [post(do='takeover'), post(do='takeover', mode='jump'), post(do='takeover', mode=1)]
        check(all(r.get('ok') is False for r in bad) and midi()['takeover'] == was, 'wrong modes are refused', bad)
        # the list's choice
        post(do='mode', on=True); until(lambda: button('midi-takeover.pickup')); time.sleep(0.5)
        b = button('midi-takeover.pickup'); check(bool(b), 'a takeover choice in the list')
        if b:
            call('/bench/click', {'x': b['x'], 'y': b['y']}); check(until(lambda: midi()['takeover'] == 'pickup'), 'a click chooses Pick-up', midi()['takeover'])
            time.sleep(0.5); shot = picture((shots or d) + '/takeover.png')
            on, off = copper(shot, button('midi-takeover.pickup'), 50, 14)[0], copper(shot, button('midi-takeover.none'), 40, 14)[0]
            check(on > 0.4 and off < 0.05, 'the chosen one is copper, the others are not', (round(on, 2), round(off, 2)))
        post(do='mode', on=False)
        time.sleep(1); bench.stop(clean=False); bench.start(d); check(until(lambda: midi().get('takeover') == 'pickup'), 'kept over a restart', midi().get('takeover'))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
