#!/usr/bin/env python3
"""AAM-MM10 (v105): see run.sh. The OXI E16 in the MIDI map: while the mixer holds it, a mapped turn or push does its mapping and nothing else, an
unmapped one keeps its fixed job; held by another app it does nothing. The bench never opens the real E16: every message is POST /e16/inject.
  test_mm10.py <AAM.app> [picture folder]      v104 is red."""
import os, sys, time, json, shutil, tempfile, subprocess
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, picture, copper, law, db, A, B, NAME
def pos(d): return next(v / 100 for v in range(0, 12701) if law(v / 100) >= d - 1e-6)
def turn(knob, step): return call('/e16/inject', {'bytes': [0xB0, knob, step % 128]})
def push(knob, up=True):
    call('/e16/inject', {'bytes': [0x90, knob - 1, 127]})
    if up: call('/e16/inject', {'bytes': [0x80, knob - 1, 0]})
def shift(on): call('/e16/inject', {'bytes': [0x90 if on else 0x80, 16, 127 if on else 0]})
def entry(c): return next((m for m in midi().get('mappings', []) if m['control'] == c), {})
def key(c): e = entry(c); return e.get('e16'), e.get('push')
def muted(n): return next(a for a in call('/apps')['apps'] if a['name'] == n)['mute']
def depth(): return call('/status')['duck_depth']
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def level(n, x): call('/set', {'app': n, 'db': x}); until(lambda: abs(db(n) - x) < 0.05); time.sleep(0.2)
    def goes(n, want, what): check(until(lambda: abs(db(n) - want) < 0.06), what, (db(n), round(want, 2)))
    def still(act, what, read):
        was = read(); act(); time.sleep(0.5); check(read() == was, what, (was, read()))
    both = lambda: (db(A), db(B), muted(A), muted(B))
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        apps = [a['name'] for a in call('/apps')['apps']]; ka, kb = apps.index(A) + 5, apps.index(B) + 5; fa, fb = ident(A), ident(B)
        # the fixed job, as ever: this also proves that the inject route is alive
        level(A, -12); level(B, -12); turn(ka, 2); goes(A, -11, 'unmapped: a turn moves its own strip by 0.5 dB a click'); check(abs(db(B) + 12) < 0.05, 'and no other', db(B))
        r = post(do='map', control=fb, e16=ka)
        check(r.get('ok') is True and key(fb) == (ka, False), 'POST map takes an E16 knob', r)
        if key(fb) != (ka, False): return                          # v104 ends here, red
        # a mapping wins over the fixed job
        level(A, -12); level(B, -12); t = pos(-12)
        turn(ka, 2); goes(B, law(t + 2), 'mapped: the turn moves the mapped fader two steps'); turn(ka, -2); goes(B, law(t), 'and back'); check(abs(db(A) + 12) < 0.05, "the knob's own strip stands still", db(A))
        shift(True); turn(ka, 5); goes(B, law(t + 1), 'with Shift held a step is a fifth'); shift(False)
        level(B, -12); turn(kb, 2); goes(B, -11, 'a knob without a mapping keeps its job')
        level(A, -12); push(ka); goes(A, 0, 'the push of a knob whose turn is mapped keeps its job')
        post(do='map', control=fb + '.mute', e16=ka, push=True); check(key(fb + '.mute') == (ka, True), 'a push maps to a button', entry(fb + '.mute'))
        level(A, -12); push(ka, up=False); check(until(lambda: muted(B)), 'a push flips the mapped mute'); time.sleep(0.4)
        call('/e16/inject', {'bytes': [0x80, ka - 1, 0]}); time.sleep(0.4); check(muted(B) and abs(db(A) + 12) < 0.05, 'the release does nothing, its own strip stands still', both())
        push(ka); check(until(lambda: not muted(B)), 'the next push flips it back')
        post(do='map', control='duckdepth', e16=2); call('/duck/depth', {'db': -30}); turn(2, 1); check(until(lambda: depth() == -29), 'knob 2, dark until now, moves the duck depth 1 dB', depth())
        # Min and Max hold for it too
        post(do='range', control=fb, min=0, max=-24); level(B, -12); a, b = pos(0), pos(-24); turn(ka, 1); goes(B, law(pos(-12) + (b - a) / 127), 'turned round by Min and Max'); post(do='range', control=fb, min=-60, max=12)
        # another controller with the same numbers is another knob
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard')
        def cc(n, v): src.stdin.write(f'{0xB0} {n} {v}\n'); src.stdin.flush(); src.stdout.readline()
        still(lambda: cc(ka, 100), "another controller's CC with the knob's number moves nothing", both)
        # the E16 shows what a mapped knob does
        level(B, 0); e = call('/e16'); free = call('/e16')['labels'][kb - 1]
        check(e['labels'][ka - 1] == free and abs(e['rings'][ka - 1]['amount'] - pos(0) / 127) < 0.01, 'its label and ring are the mapped control', (e['labels'], e['rings'][ka - 1]))
        check(e['labels'][1] != '' and e['rings'][1]['amount'] > 0, 'knob 2 shows the duck depth', (e['labels'][1], e['rings'][1]))
        # map mode: the next turn or push is learnt, nothing moves
        post(do='mode', on=True); still(lambda: (turn(kb, 3), push(kb)), 'map mode, nothing chosen: nothing moves', both)
        post(do='select', control=fa); still(lambda: push(12), 'a fader takes no push', lambda: (both(), key(fa)))
        still(lambda: turn(12, 1), 'learning moves nothing', both); check(key(fa) == (12, False), 'the turned knob is memorized for the chosen fader', entry(fa))
        post(do='select', control=fa + '.mute'); still(lambda: turn(13, 1), 'a button takes no turn', lambda: key(fa + '.mute')); push(13); check(until(lambda: key(fa + '.mute') == (13, True)), 'the push is memorized for the chosen mute', entry(fa + '.mute'))
        until(lambda: button('midi-row.' + fa)); time.sleep(0.6); picture((shots or d) + '/e16_map.png')
        rows = [button('midi-row.' + x) for x in (fa, fa + '.mute', fb, fb + '.mute', 'duckdepth')]; check(all(rows), 'the list has the E16 rows', rows)
        # held by another app: nothing, mapped or not, and nothing is learnt
        own = call('/bench/owner')['file']; assert 'BENCH' in own
        json.dump({'owner': 'Somebody Else (Mantra)', 'pid': os.getpid(), 'since': ''}, open(own, 'w'))
        check(until(lambda: 'Somebody Else' in call('/e16')['state']), 'another app holds the E16', call('/e16')['state'])
        still(lambda: turn(14, 1), 'held elsewhere: nothing is learnt', lambda: midi()['mappings']); post(do='mode', on=False)
        level(A, -12); level(B, -12); still(lambda: (turn(ka, 3), push(ka), turn(kb, 3), push(kb)), 'held elsewhere: neither mapped nor unmapped knobs do anything', both)
        os.remove(own); check(until(lambda: call('/e16')['state'] == ''), 'the E16 is back', call('/e16')['state']); check(call('/e16')['connected'] is False, 'the bench never opened the real E16')
        turn(ka, 2); goes(B, law(pos(-12) + 2), 'and the mapping works again')
        # refused
        was = midi()['mappings']
        bad = [post(do='map', control=fb, e16=0), post(do='map', control=fb, e16=17), post(do='map', control=fb, e16='x'), post(do='map', control=fb, e16=3, push=True), post(do='map', control=fb + '.mute', e16=3),
               post(do='map', control=fb, e16=3, cc=4), post(do='map', control=fb, e16=3, channel=1), post(do='map', control=fb + '.mute', e16=3, push=1), post(do='map', control=fb, channel=1, cc=3, push=True),
               post(do='map', control=fb, e16=3, kind='twos'), post(do='kind', control=fb, kind='twos')]
        check(all(x.get('ok') is False for x in bad) and midi()['mappings'] == was, 'wrong ones are refused, nothing changes', [i for i, x in enumerate(bad) if x.get('ok') is not False])
        # kept, and taken away
        time.sleep(1); bench.stop(clean=False); bench.start(d); check(until(lambda: midi().get('mappings') == was), 'kept over a restart', midi().get('mappings'))
        post(do='unmap', control=fb); level(A, -12); level(B, -12); turn(ka, 2); goes(A, -11, 'unmapped: the knob has its own job again'); check(abs(db(B) + 12) < 0.05, 'and the other fader stands still', db(B))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
