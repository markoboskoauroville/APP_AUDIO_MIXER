#!/usr/bin/env python3
"""v65 (AAM-M1): what the right-click menu does to the strip under the pointer. On the bench (tools/bench.py), its strips carry a sine.
Right clicks are real events in the app's own queue; the menu is read, or an entry (or "Output/<device>") chosen, instead of opened.
MASTER on the bench is a stand-in with a volume and a mute of its own (POST /bench/master): the Mac's sound is never touched.
  test_menu.py <AAM.app> [picture folder]      exit 0 = green.  v64 is red."""
import os, sys, time, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
A, B, ID = 'Google Chrome', 'djay Pro', 'bench.0'
MUTE, UNMUTE, RESET, OFF, ON, POST, COL, OUT = 'Mute', 'Unmute', 'Reset fader to 0 dB', 'Bypass rack', 'Enable rack', 'Rack after the fader (POST)', 'Colour…', 'Output'
GENERAL = ['-', 'Show hidden strips', 'Settings…']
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
def on(name, part=0.6):
    s = next((s for s in call('/ui')['front'] if s['name'] == name), {'x': 0, 'y': 0, 'w': 0, 'h': 0}); return s['x'] + s['w'] / 2, s['y'] + s['h'] * part
def right(name, part=0.6, **k):
    x, y = on(name, part); call('/bench/right', {'x': x, 'y': y, **k}); time.sleep(0.4); u = call('/ui')
    return u.get('menu') or [], u.get('menu_more') or {}
def app(n=A): return next((a for a in call('/apps')['apps'] if a['name'] == n), {})
def master(): return call('/status')['master']
def rack(n): return master()['rack'] if n == 'master' else app(n)
def own(n): return [f['bypass'] for f in rack(n)['fx']]
def fill(n): return [s['fill'] for s in call('/ui')['slots'] if s['app'] == ('MASTER' if n == 'master' else n)]
def meter(n=A):
    time.sleep(0.9); top = 0
    for _ in range(8): top = max([top] + app(n)['meter']); time.sleep(0.05)
    return top
def default(): return next(o['name'] for o in call('/outputs')['outputs'] if o['default'])
def mac(): return subprocess.run(['osascript', '-e', 'get volume settings'], capture_output=True, text=True).stdout
def main(d, shots):
    call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1); mac0, dev0 = mac(), default()
    for a in (A, 'master'):
        for k, n in enumerate(('AUHipass', 'AULowpass')): call('/fx', {'app': a, 'add': n}); until(lambda: len(rack(a)['fx']) == k + 1)
        call('/fx', {'app': a, 'index': 1, 'do': 'bypass'})
    time.sleep(0.5)
    strip = lambda n, mute=MUTE, r=OFF: [f'Hide "{n}"', mute, RESET, r, POST, COL, OUT]
    for part, where in ((0.03, 'icon'), (0.6, 'fader'), (0.95, 'name')):
        got, more = right(A, part); check(got == strip(A) + GENERAL, f'the menu on the strip, {where}', got)
    check(OFF in right(B)[1].get('off', []), 'an empty rack: Bypass rack is grey', right(B))
    check(OFF not in right(A)[1].get('off', [OFF]), 'a rack with plug-ins: it is not', right(A))

    # mute
    right(A, pick=MUTE); check(app()['mute'] is True and app(B)['mute'] is False, 'Mute: this strip, only this one')
    check(right(A)[0] == strip(A, UNMUTE) + GENERAL, 'then it says Unmute', right(A)[0])
    right(A, pick=UNMUTE); check(app()['mute'] is False, 'Unmute')
    call('/set', {'app': ID, 'mute': True}); check(app()['mute'] is True, 'mute by the API'); call('/set', {'app': ID, 'mute': False}); check(app()['mute'] is False, 'and back')
    # fader
    call('/set', {'app': A, 'db': -20, 'mute': True}); call('/set', {'app': B, 'db': -7})
    right(A, pick=RESET); check(app()['db'] == 0 and app(B)['db'] == -7, 'Reset fader: 0 dB, the other strip stays', (app()['db'], app(B)['db']))
    check(app()['mute'] is True, 'Reset fader does not un-mute'); call('/set', {'app': A, 'mute': False})
    call('/set', {'app': A, 'db': -20}); call('/set', {'app': A, 'db': 0}); check(app()['db'] == 0, 'reset by the API')

    # rack: the high pass takes the 440 Hz sine away, so the meter says whether the rack is in
    wet = meter(); shown = fill(A); right(A, pick=OFF); dry = meter()
    check(app().get('rack_bypass') is True and dry > wet + 0.1, 'Bypass rack: the sound goes past it', (wet, dry, app().get('rack_bypass')))
    check(own(A) == [False, True], 'the plug-ins keep their own bypass', own(A))
    check(fill(A)[0] != shown[0] and fill(A)[1] == shown[1] and fill(A)[0] != fill(A)[1], 'the slot that is on is drawn empty, the one switched off stays grey', fill(A))      # v85
    check(right(A)[0] == strip(A, r=ON) + GENERAL, 'then it says Enable rack', right(A)[0])
    check(app(B).get('rack_bypass') is False and rack('master').get('bypass') is False, 'no other rack is touched')
    right(A, pick=ON); again = meter()
    check(app().get('rack_bypass') is False and abs(again - wet) < 0.05 and own(A) == [False, True] and fill(A) == shown, 'Enable rack: as it was', (wet, again, own(A)))
    r = call('/rack', {'app': ID, 'bypass': True}); check(r.get('ok') is True and app().get('rack_bypass') is True and meter() > wet + 0.1, 'by the API, by strip id', r)
    call('/fx', {'app': A, 'add': 'AUHipass'}); until(lambda: len(own(A)) == 3); check(len(own(A)) == 3 and meter() > wet + 0.1, 'a plug-in added to a bypassed rack is not heard')
    call('/fx', {'app': A, 'index': 2, 'do': 'remove'}); call('/rack', {'app': ID, 'bypass': False}); call('/fx', {'app': A, 'do': 'undo'}); time.sleep(0.5)
    call('/fx', {'app': A, 'index': 0, 'do': 'bypass'}); check(meter() < wet + 0.1, 'one taken out meanwhile comes back heard'); call('/fx', {'app': A, 'index': 0, 'do': 'bypass'})
    check('error' in call('/rack', {'app': 'nobody', 'bypass': True}) and 'error' in call('/rack', {'app': A}), 'a wrong call is refused')
    call('/rack', {'app': ID, 'bypass': True}); bench.stop(clean=False); bench.start(d); call('/bench/size', {'w': 900, 'h': 700}); until(lambda: len(own(A)) == 3)
    check(app().get('rack_bypass') is True and own(A) == [False, True, False] and meter() > wet + 0.1, 'kept over a restart, own states too', (app().get('rack_bypass'), own(A)))
    call('/rack', {'app': ID, 'bypass': False}); check(meter() < wet + 0.05, 'and the rack comes back')

    # colour: the picker the name had, from anywhere on the strip
    right(A, 0.03, pick=COL); time.sleep(0.6); check(call('/bench/windows')['pop'] > 0, 'Colour… opens the colours, also away from the name'); shots and bench.shot(shots + '/colour.png', True)
    call('/bench/key', {'win': 'pop', 'chars': '\x1b', 'code': 53}); time.sleep(0.8)
    call('/colour', {'app': ID, 'rgb': [1, 2, 3]}); check(app()['colour'] == [1, 2, 3], 'colour by the API'); call('/colour', {'app': ID, 'default': True}); check(app()['colour_custom'] is False, 'and back')

    # output
    devs = [o['name'] for o in call('/outputs')['outputs']]; dflt = f'Default ({default()})'
    got = right(A)[1].get('output'); check(got == ['* ' + dflt, '-'] + devs, 'Output: the default ticked, then every device', got)
    d1 = devs[0]; right(A, pick=OUT + '/' + d1); check(app()['out'] == d1 and app()['plays_to'] == d1 and app(B)['out'] == 'default', 'a device chosen: this strip plays there', app()['out'])
    got = right(A)[1].get('output'); check(got == [dflt, '-', '* ' + d1] + devs[1:], 'and it is ticked', got)
    right(A, pick=OUT + '/' + dflt); check(app()['out'] == 'default', 'back to the default')
    call('/set', {'app': ID, 'out': d1}); check(app()['out'] == d1, 'output by the API'); call('/set', {'app': ID, 'out': 'default'}); check(app()['out'] == 'default', 'and back')

    # MASTER
    call('/bench/master', {'settable': False, 'can_mute': False}); got, more = right('MASTER')
    check(got == [OFF, POST, COL, OUT] + GENERAL, 'MASTER on a device without volume and mute', got)
    call('/bench/master', {'settable': True, 'can_mute': True}); got, more = right('MASTER')
    check(got == [MUTE, RESET, OFF, POST, COL, OUT] + GENERAL, 'MASTER with both', got)
    check(more.get('output') == [('* ' if n == default() else '') + n for n in devs], "its outputs: the Mac's own ticked", more.get('output'))
    right('MASTER', pick=MUTE); check(master()['mute'] is True and right('MASTER')[0][0] == UNMUTE, 'MASTER muted'); right('MASTER', pick=UNMUTE); check(master()['mute'] is False, 'and back')
    call('/master', {'mute': True}); check(master()['mute'] is True, 'by the API'); call('/master', {'mute': False}); check(master()['mute'] is False, 'and back')
    call('/master', {'db': -12}); check(abs(master()['db'] + 12) < 0.1, 'MASTER at -12 dB', master()['db']); right('MASTER', pick=RESET); check(abs(master()['db']) < 0.01, 'reset to 0 dB', master()['db'])
    shown = fill('master'); right('MASTER', pick=OFF); check(rack('master').get('bypass') is True and own('master') == [False, True] and fill('master') != shown and not app()['rack_bypass'], "MASTER's rack bypassed", rack('master'))
    right('MASTER', pick=ON); check(rack('master').get('bypass') is False and own('master') == [False, True] and fill('master') == shown, 'and back')
    call('/rack', {'app': 'master', 'bypass': True}); check(rack('master').get('bypass') is True, 'by the API'); call('/rack', {'app': 'master', 'bypass': False}); check(rack('master').get('bypass') is False, 'and back')
    other = next((n for n in devs if n != default()), None)
    if other:
        right('MASTER', pick=OUT + '/' + other); got = call('/bench/master').get('asked_output')
        check(got == other, "MASTER's output: the same action as the header's menu (the bench only notes it)", got)
    check(mac() == mac0 and default() == dev0, "the Mac's volume, mute and output were never touched", (mac0, mac(), dev0, default()))
if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    try:
        bench.prepare(sys.argv[1], d)
        subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(d, shots)
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print(f'{len(fails)} failed'); sys.exit(1 if fails else 0)
