#!/usr/bin/env python3
"""AAM-MM9 (v104): see run.sh. Live's relative kinds, chosen per mapping: an endless encoder's message moves the control by steps from where it
stands. The values are Live's own table (Ableton Reference Manual 8, "Mapping to Relative MIDI Controllers"):
  Signed Bit up 001-064, down 065-127 | Signed Bit 2 the other way | Bin Offset up 065-127, down 063-001 | 2's Comp. up 001-064, down 127-065
  test_mm9.py <AAM.app> [picture folder]      v103 is red."""
import os, sys, time, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, picture, copper, law, db, A, NAME
def pos(d): return next(v / 100 for v in range(0, 12701) if law(v / 100) >= d - 1e-6)     # where the knob would stand for a level
#        kind         +1  -1  +3  -3  other ways of nothing
KINDS = {'signed':    (1, 65, 3, 67, [0]), 'signed2': (65, 1, 67, 3, [0]), 'binoffset': (65, 63, 67, 61, [64]), 'twos': (1, 127, 3, 125, [0])}
def entry(c): return next((m for m in midi().get('mappings', []) if m['control'] == c), {})
def depth(): return call('/status')['duck_depth']
def params(): return {p['name']: p for p in call(f'/fx/params?app={A}&index=0').get('params', [])}
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(cc, v): src.stdin.write(f'{0xB0} {cc} {v}\n'); src.stdin.flush(); src.stdout.readline()
    def level(x): call('/set', {'app': A, 'db': x}); until(lambda: abs(db() - x) < 0.05); time.sleep(0.2)
    def gives(cc, v, want, what, read=db):
        send(cc, v); ok = until(lambda: abs(read() - want) < 0.06); check(ok, what, (read(), round(want, 2)))
    def still(cc, v, what, read=db):
        was = read(); send(cc, v); time.sleep(0.5); check(read() == was, what, (was, read()))
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/ui', {'drawer': True}); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        fader = ident(); post(do='map', control=fader, channel=1, cc=21)
        check(entry(fader).get('kind') == 'absolute', 'GET /midi: a mapping has a kind, Absolute at first', entry(fader))
        if 'kind' not in entry(fader): return                      # v103 ends here, red
        for cc, (kind, (up, down, up3, down3, nothing)) in enumerate(KINDS.items(), 30):
            r = post(do='map', control=fader, channel=1, cc=cc, kind=kind); level(-12); t = pos(db())
            check(r.get('ok') is True and entry(fader).get('kind') == kind, f'{kind}: mapped with its kind', r)
            gives(cc, up, law(t + 1), f'{kind}: {up} is one step up'); gives(cc, down, law(t), f'{kind}: {down} is one step down')
            gives(cc, up3, law(t + 3), f'{kind}: {up3} is three steps up'); gives(cc, down3, law(t), f'{kind}: {down3} is three steps down')
            for v in nothing: still(cc, v, f'{kind}: {v} moves nothing')
        level(12); still(33, 1, 'at the top it stays'); level(-60); still(33, 127, 'at the bottom it stays')
        # takeover is for absolute knobs only; a moved control is taken on from where it stands
        post(do='takeover', mode='pickup'); level(-24); gives(33, 1, law(pos(-24) + 1), 'Pick-up does not hold an encoder back'); post(do='takeover', mode='none')
        # Min and Max: a step is 1/127 of the way between them, Min above Max turns it round
        post(do='range', control=fader, min=-24, max=0); level(-12); a, b = pos(-24), pos(0)
        gives(33, 1, law(pos(-12) + (b - a) / 127), 'with Min and Max the step is 1/127 of their way')
        post(do='invert', control=fader); level(-12); gives(33, 1, law(pos(-12) - (b - a) / 127), 'turned round: up goes down')
        post(do='range', control=fader, min=-60, max=12)
        # the kind alone, and what stays
        r = post(do='kind', control=fader, kind='binoffset'); check(r.get('ok') is True and entry(fader).get('kind') == 'binoffset', 'POST kind changes it', r)
        post(do='map', control=fader, channel=1, cc=33); check(entry(fader).get('kind') == 'binoffset', 'mapped again to the same knob: the kind stays', entry(fader))
        post(do='map', control=fader, channel=1, cc=34); check(entry(fader).get('kind') == 'absolute', 'another knob: Absolute again', entry(fader))
        level(0); gives(34, 10, law(10), 'and Absolute goes to the knob')
        # duck depth: one step, one decibel
        post(do='map', control='duckdepth', channel=1, cc=40, kind='twos'); call('/duck/depth', {'db': -30})
        gives(40, 1, -29, 'duck depth: one step up is 1 dB', depth); gives(40, 127, -30, 'and down', depth)
        # a plug-in parameter, and a switch-like one has whole steps
        a = ident(); call('/fx', {'app': a, 'add': 'AUHipass'}); until(lambda: params(), 20); time.sleep(1)
        rn = next(n for n in params() if 'resonance' in n.lower()); P = params()[rn]; lo, hi = P['min'], P['max']
        post(do='map', control=P['control'], channel=1, cc=41, kind='signed'); res = lambda: params()[rn]['value']; was = res(); s = (hi - lo) / 127
        gives(41, 1, was + s, 'a plug-in parameter: one step up', res); gives(41, 65, was, 'and down', res)
        # refused
        post(do='map', control=fader + '.mute', channel=1, cc=50)
        bad = [post(do='kind', control=fader, kind='sideways'), post(do='kind', control=fader), post(do='kind', control=fader + '.mute', kind='twos'),
               post(do='map', control=fader + '.mute', channel=1, cc=50, kind='twos'), post(do='map', control=fader, note=5, channel=1, kind='twos'),
               post(do='map', control=fader, channel=1, cc=34, kind=2)]
        check(all(x.get('ok') is False for x in bad) and entry(fader).get('kind') == 'absolute' and 'kind' not in entry(fader + '.mute'), 'wrong kinds are refused, a button has none', bad)
        # the list's choice: for the chosen control
        post(do='mode', on=True); post(do='select', control=fader); until(lambda: button('midi-kind.twos')); time.sleep(0.5)
        b = button('midi-kind.twos'); check(bool(b), 'a kind choice in the list')
        if b:
            call('/bench/click', {'x': b['x'], 'y': b['y']}); check(until(lambda: entry(fader).get('kind') == 'twos'), "a click chooses 2's Comp.", entry(fader))
            time.sleep(0.5); shot = picture((shots or d) + '/relative.png')
            on, off = copper(shot, button('midi-kind.twos'), 40, 14)[0], copper(shot, button('midi-kind.signed'), 40, 14)[0]
            check(on > 0.4 and off < 0.05, 'the chosen kind is copper, the others are not', (round(on, 2), round(off, 2)))
        post(do='mode', on=False)
        time.sleep(1); bench.stop(clean=False); bench.start(d); check(until(lambda: entry(fader).get('kind') == 'twos'), 'kept over a restart', entry(fader))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
