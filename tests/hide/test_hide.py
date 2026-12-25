#!/usr/bin/env python3
"""v64 (AAM-H1): hide a strip with the right mouse button. On the bench (tools/bench.py), its invented strips carry a sine.
Right clicks are real events in the app's own queue (POST /bench/right); the menu is read, or an entry chosen, instead of opened.
What is drawn comes from the views in the window (GET /ui front), not from the model.
  test_hide.py <AAM.app> [picture folder]      exit 0 = green.  v63 is red."""
import os, sys, time, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
A, B = 'Google Chrome', 'djay Pro'
SHOW, UNSHOW, SET = 'Show hidden strips', 'Hide hidden strips', 'Settings…'
hide, unhide = (lambda n: f'Hide "{n}"'), (lambda n: f'Unhide "{n}"')
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'))
    if not ok: fails.append(what)
def drawn(): return {s['name']: s for s in call('/ui').get('front') or []}
def names(): return [n for n in drawn() if n != 'MASTER']
def app(n): return next((a for a in call('/apps')['apps'] if a['name'] == n), {})
def master():
    top = 0
    for _ in range(10): top = max([top] + call('/status')['master']['meter']); time.sleep(0.05)
    return top
def right(x, y, **k):
    call('/bench/right', {'x': x, 'y': y, **k}); time.sleep(0.6); return call('/ui').get('menu')
def on(name, part=0.5):
    s = drawn().get(name) or {'x': 0, 'y': 0, 'w': 0, 'h': 0}
    return s['x'] + s['w'] / 2, s['y'] + s['h'] * part
def restart(d): bench.stop(clean=False); bench.start(d); time.sleep(1.5); call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1)
def main(d, shots):
    snap = lambda n, pop=False: shots and bench.shot(os.path.join(shots, n + '.png'), pop)
    call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1)
    check(sorted(names()) == sorted([A, B]), 'both strips are drawn', names())
    general = ['-', SHOW, SET]
    more = ['Mute', 'Reset fader to 0 dB', 'Bypass rack', 'Rack after the fader (POST)', 'Colour…', 'Output']      # v65, tests/menu; on the bench MASTER has no mute and no level
    for part, where in ((0.03, 'icon'), (0.3, 'rack'), (0.6, 'fader')):
        got = right(*on(A, part)); check(got == [hide(A)] + more + general, f'the menu on the strip, {where}', got)
    x, y = on(A); got = right(x - 30, y); check(got == [hide(A)] + more + general, 'the menu on the strip, meter', got)
    got = right(*on(A, 0.95)); check(got == [hide(A)] + more + general, 'the menu on the name', got)
    got = right(*on('MASTER')); check(got == more[2:] + general, 'the menu on MASTER', got)
    got = right(*on('MASTER', 0.93)); check(got == more[2:] + general, 'the menu on the name of MASTER', got)
    got = right(880, 650); check(got == [SHOW, SET], 'the menu on the empty area', got)

    w = drawn()[B]['x']; right(*on(A), pick=hide(A))
    check(names() == [B], 'hidden by the right click: not drawn', names())
    check(drawn().get(B, {}).get('x', 999) < w, 'no empty place is left', (w, drawn().get(B)))
    check(app(A).get('hidden') is True and app(B).get('hidden') is False, '/apps says which is hidden', (app(A).get('hidden'), app(B).get('hidden')))
    call('/hidden', {'app': B, 'hide': True}); time.sleep(0.6)
    check(names() == [], 'the other hidden by the API: no strip is drawn', names())
    check(master() > 0.3, 'hidden is not muted: MASTER meter with only hidden strips', master())
    check(app(A).get('mute') is False and app(A).get('db') == 0 and max(app(A)['meter']) > 0.3, 'its level, mute and meter are as before', app(A).get('meter'))
    check(sorted(call('/hidden').get('hidden', [])) == ['bench.0', 'bench.1'], 'GET /hidden lists the ids', call('/hidden'))
    call('/hidden', {'app': 'bench.1', 'hide': False}); time.sleep(0.6)
    check(names() == [B], 'shown again by the API', names()); snap('front_hidden')

    restart(d)
    check(names() == [B], 'still hidden after a restart', names())
    right(880, 650, pick=SHOW); f = drawn()
    check(f.get(A, {}).get('hidden') is True and f.get(B, {}).get('hidden') is False, 'Show: drawn, and marked hidden', f)
    check(call('/status').get('hidden', {}).get('shown') is True, '/status says they are shown', call('/status').get('hidden')); snap('front_shown')
    got = right(*on(A)); check(got == [unhide(A), 'Mute', 'Reset fader to 0 dB', 'Bypass rack', 'Rack after the fader (POST)', 'Colour…', 'Output', '-', UNSHOW, SET], 'the menu on a hidden strip', got)
    restart(d)
    check(names() == [B], 'the mixer starts with hidden strips not shown', names())
    call('/hidden', {'show': True}); time.sleep(0.6); check(A in names(), 'shown by the API', names())
    right(*on('MASTER'), pick=UNSHOW); check(names() == [B], 'Hide hidden strips: gone, the list is kept', names())
    call('/hidden', {'show': True}); time.sleep(0.6); right(*on(A), pick=unhide(A)); call('/hidden', {'show': False}); time.sleep(0.6)
    check(sorted(names()) == sorted([A, B]) and call('/hidden').get('hidden') == [], 'Unhide: back for good', names())
    for w in (520, 900, 1500):                       # the three header layouts
        call('/bench/size', {'w': w, 'h': 700}); time.sleep(1); right(*on(A, 0.6), pick=SET); time.sleep(0.6)
        gear = [b['title'] for b in call('/ui')['buttons']['gear']]
        check('Test duck' in gear, f'{w} pt: Settings… opens what the gear opens', gear)
        if w == 900: snap('settings', True)
        call('/bench/press', {'name': 'settings'}); time.sleep(0.8)
        check(not call('/ui')['buttons']['gear'], f'{w} pt: and the gear closes it', call('/ui')['buttons']['gear'])
if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    try:
        bench.prepare(sys.argv[1], d)
        subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1.5); main(d, shots)
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print(f'{len(fails)} failed'); sys.exit(1 if fails else 0)
