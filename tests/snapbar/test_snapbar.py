#!/usr/bin/env python3
"""v82 (AAM-SN1): the snapshot bar under the plug-in in EVERY plug-in window: its place and width, after a resize too; the camera, the list
and the pencil pressed on the bar itself change the one list the drawer and the API show, and the other way.
  test_snapbar.py <AAM.app> [picture folder]      exit 0 = green.  v81 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
import Quartz
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=10):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def rect(s): return [float(v) for v in re.findall(r'-?[\d.]+', s or '')]
def rack(app): return call('/status')['master']['rack']['fx'] if app == 'master' else next(a for a in call('/apps')['apps'] if a['name'] == app)['fx']
def do(app, what, i=0, **k): return call('/fx', {'app': app, 'index': i, 'do': what, **k})
def win(app, i=0): return next((w for w in call('/ui')['windows'] if w['app'].lower() == app.lower() and w['index'] == i), None)
def names(app): return rack(app)[0]['snapshots']
def press(name, w='plugin'): return call('/bench/press', {'win': w, 'name': name}).get('ok', False)
def under(app, what, i=0):
    """the bar under the view, both in the window's own points (from the lower left): the same width, touching it, at the window's bottom"""
    seen = {}
    def right():
        w = win(app, i) or {}; b, v, f = rect(w.get('snapshot_bar')), rect(w.get('view_in_window')), rect(w.get('frame'))
        seen.update(bar=b, view=v, frame=f)
        return len(b) == 4 and len(v) == 4 and abs(b[2] - v[2]) <= 1 and abs(b[0] - v[0]) <= 1 and b[1] == 0 and b[3] >= 28 and abs(b[1] + b[3] - v[1]) <= 1
    check(until(right, 5), f'{what}: the bar is under the plug-in, as wide as it', seen); return seen

def main(shots):
    A, B = 'Google Chrome', 'djay Pro'
    d = next((x for x in Quartz.CGGetActiveDisplayList(9, None, None)[1] if Quartz.CGDisplayIsBuiltin(x)), None)
    def home():
        """every window of the bench stands on the MacBook's own display, never on the one he works at"""
        if d is None: return
        r, pid = Quartz.CGDisplayBounds(d), int(open(bench.PIDF).read()); out = []
        for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
            b = w['kCGWindowBounds']
            if w['kCGWindowOwnerPID'] == pid and not (r.origin.x <= b['X'] and b['X'] + b['Width'] <= r.origin.x + r.size.width): out.append((w.get('kCGWindowName'), dict(b)))
        check(not out, "all the bench's windows are on the built-in display", out)
    home()
    three = ((A, 'Pro-Q 4'), ('master', 'Gullfoss'), (B, 'AUHipass'))
    for app, plug in three: call('/fx', {'app': app, 'add': plug})
    for app, plug in three:
        check(until(lambda: len(rack(app)) == 1, 30), f'{plug} loaded in {app}')
        do(app, 'window'); check(until(lambda: (win(app) or {}).get('loaded'), 20), f'{plug}: its window is open'); time.sleep(1)
        under(app, f'{app}, {plug}'); home()
        if app != A: do(app, 'close'); until(lambda: not win(app))
    # a plug-in that changes its own size: the bar goes with it
    do(A, 'close'); until(lambda: not win(A)); do(A, 'open'); time.sleep(1); do(A, 'window'); until(lambda: (win(A) or {}).get('loaded'), 20); time.sleep(1)
    for w, h in ((900, 500), (800, 480)):
        call('/bench/resize', {'index': 0, 'w': w, 'h': h}); until(lambda: rect(win(A)['view'])[2:] == [w, h], 5)
        s = under(A, f'resized to {w:.0f} x {h:.0f}'); check(s.get('view', [0] * 4)[2:] == [w, h], 'the plug-in has that size', s)
    f = rect(win(A)['frame']); do(A, 'place', x=f[0] + 25, y=f[1] + 5); under(A, 'moved')
    # the bar's own buttons: the same list as the drawer and the API
    check(names(A) == [], 'no snapshot yet', names(A))
    check(press('snapshot-take'), 'the bar has the camera'); check(until(lambda: names(A) == ['Snapshot 1'], 3), 'the camera takes Snapshot 1', names(A))
    do(A, 'snapshot'); check(until(lambda: names(A) == ['Snapshot 1', 'Snapshot 2'], 3), 'one taken outside is in the same list', names(A))
    check(until(lambda: (win(A) or {}).get('snapshots') == names(A) and win(A).get('snapshot') == 'Snapshot 2', 3), 'the bar shows the same list and the same name', win(A))
    check(press('snapshot-list'), 'the bar has the list'); time.sleep(1)
    for t in ('Rename Snapshot 1', 'Put the present settings into Snapshot 1', 'Delete Snapshot 1'):
        check(any(b['title'] == t for b in call('/ui')['buttons']['gear']), f'the list offers: {t}', [b['title'] for b in call('/ui')['buttons']['gear']])
    if shots:
        n = next((w['kCGWindowNumber'] for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionAll, 0) if w['kCGWindowOwnerPID'] == int(open(bench.PIDF).read()) and w.get('kCGWindowName') == win(A)['title']), None)
        subprocess.run(['screencapture', '-x', '-o', '-l', str(n), shots + '/window_bench.png']); bench.shot(shots + '/list_bench.png', True)
    check(press('Rename Snapshot 1', 'pop'), 'the pencil'); time.sleep(0.8)
    call('/bench/key', {'win': 'pop', 'chars': 'a', 'code': 0, 'cmd': True}); time.sleep(0.2)
    for c in 'Warm': call('/bench/key', {'win': 'pop', 'chars': c, 'code': 0}); time.sleep(0.05)
    call('/bench/key', {'win': 'pop', 'chars': '\r', 'code': 36})
    check(until(lambda: any('Warm' in n for n in names(A)) and 'Snapshot 1' not in names(A), 3), 'renamed in the bar\'s list', names(A))
    new = next((n for n in names(A) if 'Warm' in n), 'Warm')
    check(press(new, 'pop') or press(f'Recall {new}', 'pop'), 'a click on its name', [b['title'] for b in call('/ui')['buttons']['gear']])
    check(until(lambda: rack(A)[0]['snapshot'] == new and win(A)['snapshot'] == new, 3), 'recalled from the bar', rack(A)[0]['snapshot'])
    do(A, 'close'); until(lambda: not win(A)); do(A, 'open'); time.sleep(1)
    check(sorted(names(A)) == sorted([new, 'Snapshot 2']) and rack(A)[0]['snapshot'] == new, 'back in the drawer: the same list, the same name', rack(A)[0])

if __name__ == '__main__':
    # Pro-Q 4 remembers the size it was last given, in every program: his size is put back at the end
    Q = 'com.fabfilter.Pro-Q.4'; his = {k: subprocess.run(['defaults', 'read', Q, k], capture_output=True, text=True).stdout.strip() for k in ('InterfaceWidth', 'InterfaceHeight')}
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(shots)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
        for k, v in his.items():
            if v: subprocess.run(['defaults', 'write', Q, k, '-int', v])
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
