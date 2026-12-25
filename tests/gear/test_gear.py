#!/usr/bin/env python3
"""v61: "Close other audio processing…" and "Test duck" are not in the front window; both are under the gear and work.
On the bench (tools/bench.py). Reads the drawn view: GET /ui buttons (the accessibility tree of the window and of the popover).
  test_gear.py <AAM.app> [picture folder]      exit 0 = green.  v60 is red."""
import os, sys, time, shutil, tempfile
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
TITLES = ['Close other audio processing…', 'Test duck']
fails = []
def check(ok, what, seen=None):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'))
    if not ok: fails.append(what)
def buttons(where): return (call('/ui').get('buttons') or {}).get(where) or []
def find(where, name): return next((b for b in buttons(where) if name in (b['title'], b['id'])), None)
def press(where, name):
    b = find(where, name)
    if b: call('/bench/press', {'name': name, **({'win': 'pop'} if where == 'gear' else {})}); time.sleep(1)
    return b
def main(shots):
    for w in (520, 900, 1500):                       # the three header layouts
        call('/bench/size', {'w': w, 'h': 700}); time.sleep(1)
        front = [b['title'] for b in buttons('front')]
        check(find('front', 'settings') is not None, f'{w} pt: the front view is read (the gear is in it)', front)
        check(not [t for t in TITLES if t in front], f'{w} pt: neither button in the front window', front)
    call('/bench/size', {'w': 900, 'h': 700}); time.sleep(1)
    if shots: bench.shot(os.path.join(shots, 'front.png'))
    press('front', 'settings')
    gear = [b['title'] for b in buttons('gear')]
    for t in TITLES: check(t in gear, f'under the gear: {t}', gear)
    if shots and gear: bench.shot(os.path.join(shots, 'gear.png'), True)
    if press('gear', 'Test duck'):
        check(call('/status')['duck_db'] < 0, 'Test duck ducks', call('/status')['duck_db'])
        time.sleep(5.5); check(call('/status')['duck_db'] == 0, 'and ends after 5 s', call('/status')['duck_db'])
    if not find('gear', TITLES[0]): press('front', 'settings')
    if press('gear', TITLES[0]):
        check('processing' in str(call('/ui').get('open_windows', '')).lower(), 'the list window opens', call('/ui').get('open_windows'))
if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    try:
        bench.prepare(sys.argv[1], d); bench.start(d); time.sleep(1.5); main(shots)
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print(f'{len(fails)} failed'); sys.exit(1 if fails else 0)
