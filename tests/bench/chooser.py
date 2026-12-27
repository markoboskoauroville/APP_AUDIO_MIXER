#!/usr/bin/env python3
"""v58: the search box of the plug-in chooser, typed into the running app (app/Bench.swift: invented strips, a quiet sine, port 8870).
  chooser.py <AAM.app>    on the GitHub runner only (CI=true): it starts the app itself, with Apple's own effects
On a Mac: tools/test_v58.py, the same checks on a bench copy. No plug-in but Apple's is ever loaded."""
import sys, os, time, signal, subprocess
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sidechain
from sidechain import call, fx, strip, until, check, bad, APP
ANCHOR, TYPED = 'AULowpass', 'hip'                       # hip: three characters inside AUHipass
DOWN, UP, ENTER, ESC, BACK = ('\uf701', 125), ('\uf700', 126), ('\r', 36), ('\x1b', 53), ('\x7f', 51)
def box(): return call('/ui').get('chooser') or {}
def key(k): call('/bench/key', {'win': 'pop', 'chars': k[0], 'code': k[1]}); time.sleep(0.15)
def write(t):
    for c in t: key((c, 49 if c == ' ' else 0))
def rack(app): return strip()['fx'] if app == APP else call('/status')['master']['rack']['fx']
def clear(app):
    """an empty rack, and the UNDO button gone too: it stands for 8 s between the slots and the In button, and a click on it brings the plug-in back"""
    had = bool(rack(app))
    while rack(app): fx('remove', app=app, index=0)
    if had: time.sleep(8.5)
def want(t):
    """what must be left, counted here and not by the app: name or maker holds every word"""
    return [e['name'] for e in call('/effects')['effects'] if all(w in e['name'].lower() or w in e['maker'].lower() for w in t.lower().split())]

def plus(app, x0, x1):
    """the empty slot of a strip: it stands right over the slot of the one plug-in in the rack (found by the slot's own mouse area)"""
    x = (x0 + x1) // 2
    def slot(): return next((y for y in range(180, 330, 3) if any(ANCHOR in t for t in call('/bench/menu', {'x': x, 'y': y}).get('items') or [])), None)
    for d in (-11, -14, -8, -11):
        until(lambda: (lambda a: time.sleep(0.3) or (a is not None and a == slot()))(slot()), 5)      # the strip has come to rest (the runner lays it out late)
        y = slot()
        if y is None: continue
        r = call('/bench/click', {'x': x, 'y': y + d})
        if until(lambda: box(), 1.5): return x, y + d
        print('info  no chooser after a click at', x, y + d, r, call('/bench/windows'))
    return None

def folders(name, shot):
    """the arrows go to Apple's folder, Enter opens it, Enter again closes it; the box stays empty"""
    own = [e['name'] for e in call('/effects')['effects'] if e['maker'] == 'Apple']
    for _ in range(200):
        key(DOWN)
        if box()['marked'] == 'Apple': break
    key(ENTER); o = [f for f in box()['folders'] if f['open']]
    check([(f['maker'], f['plugins'], f['count']) for f in o] == [('Apple', own, len(own))] and box()['rows'] == [], f"{name}: Enter on Apple opens it, exactly its {len(own)} plug-ins", o)
    key(DOWN); check(box()['marked'] == own[0], f'{name}: arrow down goes into the folder', box()['marked'])
    if shot: time.sleep(0.5); shot('folders')
    key(UP); key(ENTER); check(not any(f['open'] for f in box()['folders']) and box()['marked'] == 'Apple', f'{name}: Enter again closes it', box())

def strips(shot):
    call('/ui', {'drawer': False}); call('/bench/size', {'w': 520, 'h': 690}); time.sleep(1)
    for name, app, x0, x1 in (('strip', APP, 140, 262), ('MASTER', 'master', 8, 124)):
        clear(app); fx(app=app, add=ANCHOR); until(lambda: len(rack(app)) == 1)
        at = plus(app, x0, x1)
        check(at is not None, f'{name}: a click on the empty slot opens the chooser', box())
        if not at: continue
        time.sleep(0.6); whole = box()['folders']; every = call('/effects')['effects']
        check([f['maker'] for f in whole] == sorted({e['maker'] for e in every}, key=str.lower) and not any(f['open'] or f['plugins'] for f in whole) and box()['rows'] == [] and box()['marked'] == '',
              f'{name}: an empty box shows one closed folder per maker, no plug-in, none marked', box())
        key(ENTER); check(len(rack(app)) == 1 and box(), f'{name}: Enter in an empty box adds nothing', rack(app))
        for k in range(1, len(TYPED) + 1):
            write(TYPED[k - 1]); b = box()
            check(b.get('typed') == TYPED[:k] and b['rows'] == want(TYPED[:k]) and b['folders'] == [], f'{name}: "{TYPED[:k]}" typed without a click in the box, the list is the {len(want(TYPED[:k]))} that hold it', b)
        check(b['marked'] == b['rows'][0] if b.get('rows') else False, f'{name}: the first one is marked', b)
        if shot and app == APP: shot('matches')
        key(ESC); check(box().get('typed') == '' and box()['folders'] == whole and box()['rows'] == [], f'{name}: Esc clears the box, the folders are back', box())
        folders(name, shot if app == APP else None)
        write('PASS au'); check(box()['rows'] == want('pass au') and len(box()['rows']) > 1, f'{name}: two words in the other order, capitals', box())
        r = box()['rows']; key(DOWN); check(box()['marked'] == r[1], f'{name}: arrow down marks the second', box()['marked'])
        key(UP); key(UP); check(box()['marked'] == r[0], f'{name}: arrow up goes back and stops at the first', box()['marked'])
        write('zzz'); check(box()['rows'] == [] and box()['says'] == 'nothing matches', f'{name}: no match: the line "nothing matches"', box())
        key(ENTER); check(len(rack(app)) == 1, f'{name}: Enter with no match adds nothing', rack(app))
        key(ESC); key(ESC); check(until(lambda: not box(), 3), f'{name}: Esc in an empty box closes it', box())
        time.sleep(0.6); call('/bench/click', {'x': at[0], 'y': at[1]}); until(box, 3); time.sleep(0.6)
        write(TYPED); target = box().get('marked'); key(ENTER)
        check(until(lambda: len(rack(app)) == 2, 5) and TYPED in rack(app)[1]['name'].lower() and rack(app)[1]['name'].endswith(target), f'{name}: Enter adds the marked plug-in ({target}) at the end', rack(app))
        check(until(lambda: not box(), 3), f'{name}: and the chooser is closed', box())
        check(any(w['app'] in (app, 'MASTER') and w['index'] == 1 for w in call('/ui')['windows']), f'{name}: its window opened, as from the menu before', call('/ui')['windows'])
        if app == APP:
            a = strip()['rack']; time.sleep(1); c = strip()['rack']
            check(c['ok'] - a['ok'] > 50 and c['bad'] == 0, 'strip: the sound runs through the chain of two, no error', (a, c))
            free = c['peak_out']; fx('bypass', index=1); time.sleep(1)
            check(strip()['fx'][1]['bypass'] is True and strip()['rack']['peak_out'] > max(0.01, 2 * free), 'strip: the added high-pass takes the 440 Hz sine down (bypassed, it is back)', (free, strip()['rack']['peak_out']))
        while rack(app): fx('remove', app=app, index=0)

def side():
    """the big + of the plugin side: the same chooser"""
    fx(add=ANCHOR); until(lambda: len(strip()['fx']) == 1)
    call('/bench/size', {'w': 1100, 'h': 690}); call('/ui', {'drawer': True}); fx('open', index=0); time.sleep(1.5)
    u = call('/ui'); x = u['mixer_width'] + (1100 - u['mixer_width']) / 2
    for y in range(50, 80, 6):
        call('/bench/click', {'x': x, 'y': y})
        if until(box, 1): break
    check(bool(box()), 'plugin side: a click on + opens the same chooser', u['mixer_width'])
    if not box(): return
    app = box()['app']; n = len(strip(app)['fx']) if app != 'MASTER' else 0
    time.sleep(0.6); write(TYPED); check(box()['rows'] == want(TYPED), 'plugin side: the same list', box())
    key(ENTER); check(app == 'MASTER' or until(lambda: len(strip(app)['fx']) == n + 1, 5), 'plugin side: Enter adds it', app)
    check(until(lambda: not box(), 3), 'plugin side: closed', box())

def run(start, stop, shot=None):
    try:
        start()
        if 'chooser' not in call('/ui'): check(False, 'this app has a chooser with a search box')
        else: strips(shot); side()
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: stop()
    print('GREEN' if not bad else f'RED: {len(bad)} failed'); return 1 if bad else 0

if __name__ == '__main__':
    if len(sys.argv) < 2 or os.environ.get('CI') != 'true': raise SystemExit(__doc__)
    p = [None]
    def start():
        p[0] = subprocess.Popen([os.path.join(sys.argv[1], 'Contents/MacOS/AppAudioMixer'), '--bench'])
        for _ in range(80):
            try: call('/ui'); time.sleep(1); return
            except Exception: time.sleep(0.5)
            if p[0].poll() is not None: raise SystemExit(f'the app ended by itself: {p[0].returncode}')
    def stop():
        if p[0] and p[0].poll() is None: p[0].send_signal(signal.SIGTERM); p[0].wait(10)
        elif p[0]: check(False, 'the app lived', p[0].returncode)
    sys.exit(run(start, stop))
