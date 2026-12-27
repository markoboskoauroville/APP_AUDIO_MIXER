#!/usr/bin/env python3
"""v69 (AAM-W2): open, close, open: the interface of a plug-in is there each time, in its floating window and in the side rack. What counts
is a picture by window id: the share of pixels of the plug-in's area that differ from its most frequent colour (an empty window: about 0).
  test_reopen.py <AAM.app> [picture folder]      exit 0 = green.  v68 is red.
  ROUNDS=3 ONLY="Pro-Q" test_reopen.py ...       fewer rounds for all, one plug-in
  test_reopen.py installed [picture folder]      the INSTALLED mixer, on MASTER's rack, which must be empty; nobody at the Mac; all left as it was"""
import os, sys, time, shutil, tempfile, subprocess, re
import numpy as np, Quartz
from PIL import Image
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
APP, OTHER, FULL = 'Google Chrome', 'djay Pro', 0.03          # measured on v68: Pro-Q 4 0.067, Clarity 0.09, an empty room 0.000
PLUGS = [('Clarity Vx Pro (s)', 10), ('Clarity Vx Pro (m)', 10), ('Pro-Q 4', 3), ('Gullfoss', 3), ('soothe3', 3)]
LIVE = len(sys.argv) > 1 and sys.argv[1] == 'installed'
if LIVE: APP, bench.URL = 'master', 'http://127.0.0.1:8855'
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=8):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def fx(): return call('/status')['master']['rack']['fx'] if LIVE else next(a for a in call('/apps')['apps'] if a['name'] == APP)['fx']
def do(what, **k): return call('/fx', {'app': APP, 'index': 0, 'do': what, **k})
def rect(s): return [float(v) for v in re.findall(r'-?[\d.]+', s)] if s else []
def number(pid, title):
    """the window id of the window with this title"""
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionAll, 0):
        if w['kCGWindowOwnerPID'] == pid and w.get('kCGWindowName') == title and w.get('kCGWindowIsOnscreen'): return w['kCGWindowNumber']
def picture(n, out):
    if os.path.exists(out): os.remove(out)
    subprocess.run(['screencapture', '-x', '-o', '-l', str(n), out], capture_output=True)
    return Image.open(out).convert('RGB') if os.path.exists(out) else None
def share(im):
    if min(im.size) < 8: return 0.0
    a = np.asarray(im)[::2, ::2].astype(int)
    q = (a[..., 0] >> 3 << 10 | a[..., 1] >> 3 << 5 | a[..., 2] >> 3).ravel()
    bg = np.bincount(q).argmax(); c = np.array([bg >> 10, bg >> 5 & 31, bg & 31]) * 8 + 4
    return float((np.abs(a - c).max(axis=2) > 12).mean())
def window(pid, out):
    w = next((w for w in call('/ui')['windows']), None)
    n = w and number(pid, w['title']); im = n and picture(n, out)
    if not im: return 0.0
    f = rect(w['frame']); k = im.width / f[2]
    return share(im.crop((0, int(28 * k), im.width, im.height - int((rect(w.get('snapshot_bar')) or [0] * 4)[3] * k))))      # v82: without the snapshot bar
def rack(pid, out):
    u = call('/ui'); c = next(iter(u['cards']), None)
    if not c or not c['open'] or c['pane_hidden']: return 0.0
    im = picture(number(pid, 'AAM') if LIVE else call('/bench/windows')['main'], out)
    if not im: return 0.0
    W, H = rect(u['window']); k = im.width / W; top = im.height / k - H          # the title line, if there is one
    x, y, w, h = rect(c['in_window']); y0 = H - (y + h) + c['stripe'] + top; y1 = min(H + top, H - y + top)
    return share(im.crop((int(x * k) + 8, int(y0 * k) + 4, int((x + w) * k) - 8, int(y1 * k) - 8)))
def seen(look, pid, out, s=6):
    """the share once the interface has drawn itself; the last one if it never does"""
    t = time.time()
    while True:
        v = look(pid, out)
        if v > FULL or time.time() - t > s: return round(v, 3)
        time.sleep(0.3)

def one(name, rounds, pid, shots, d):
    keep = lambda k: os.path.join(shots or d, re.sub(r'\W+', '_', name).strip('_') + f'_{k}.png')
    call('/ui', {'drawer': False}); call('/fx', {'app': APP, 'add': name})
    if not until(lambda: len(fx()) == 1, 30): return check(False, f'{name}: loaded', fx())
    first = {}
    def plug():
        """the size of the interface that is shown: in its window, else in its card"""
        u = call('/ui'); w = next((rect(w['view'])[2:] for w in u['windows']), None)
        return w or next((rect(c['view'])[2:] for c in u['cards']), None)
    def closed_then(open_, look, close, what):
        got, size = [], []
        for r in range(rounds):
            open_(); size.append(None); got.append(seen(look, pid, keep(f'{what}_{"first" if r == 0 else "last"}'), 20 if r == 0 else 6)); size[-1] = plug(); close(); time.sleep(0.4)
        first.setdefault('size', size[0]); same = [z == first['size'] for z in size]
        check(all(same) and bool(size[0]) and min(size[0]) >= 300, f'{name}: {what}: its own interface each time, {first["size"]}', size)      # not a line of text in its place
        check(min(got) > FULL, f'{name}: {what}, {rounds} openings, share of drawn pixels {got}', f'EMPTY at {[k + 1 for k, v in enumerate(got) if v <= FULL]}')
    # the card closed, so that a closed window's interface has no other place: his case (opened from the slot of the strip)
    if fx()[0]['open']: do('toggle')
    closed_then(lambda: do('window'), window, lambda: do('close'), 'window')
    call('/ui', {'drawer': True}); time.sleep(0.6)
    def open_rack():
        do('open') if not fx()[0]['open'] else None
    closed_then(open_rack, rack, lambda: do('toggle'), 'rack')
    # window and rack in turn: the interface goes from one to the other and back
    def swap(): do('open'); do('window')
    closed_then(swap, window, lambda: do('close'), 'window from the rack')
    check(seen(rack, pid, keep('rack_back')) > FULL, f'{name}: back in the rack after its window closed')
    # the card leaves the window with the side rack, or for another app's rack, and comes back
    def leave_drawer(): call('/ui', {'drawer': False}); time.sleep(0.6); call('/ui', {'drawer': True})
    def leave_app(): call('/fx', {'app': OTHER, 'index': 0, 'do': 'open'}); time.sleep(0.6); do('open')
    for how, f in (('the side rack was closed', leave_drawer), ("another app's rack was shown", leave_app))[:1 if LIVE else 2]:
        f(); time.sleep(0.6); v = seen(rack, pid, keep('rack_after')); check(v > FULL and plug() == first['size'], f'{name}: in the rack after {how}', v)
    do('remove'); time.sleep(0.6); call('/fx', {'app': APP, 'do': 'undo'}); time.sleep(0.6)
    v = seen(rack, pid, keep('rack_undo')); check(v > FULL and plug() == first['size'], f'{name}: in the rack after remove and undo', v)
    # quick swaps, rack to window to rack: v69 made the new interface before the old one was gone, and soothe3 took the app with it (5 to 8 swaps)
    try:
        for g in [0, .02, .1, .3, .7, 1.2] * 3:
            for w in ('open', 'window', 'close'): do(w); time.sleep(g)
        v = seen(rack, pid, keep('rack_quick')); check(v > FULL and plug() == first['size'], f'{name}: 18 quick swaps, alive and drawn', v)
    except Exception as e: check(False, f'{name}: 18 quick swaps', 'THE APP DIED ' + repr(e)); raise
    do('remove'); call('/ui', {'drawer': False}); until(lambda: not fx())

def main(shots, d):
    pid = int(open(bench.PIDF).read()); call('/bench/size', {'w': 1500, 'h': 950}); call('/fx', {'app': OTHER, 'add': 'AUHipass'}); time.sleep(1)
    for n, r in PLUGS:
        if os.environ.get('ONLY', '') in n: one(n, int(os.environ.get('ROUNDS', r)), pid, shots, d)

def idle():
    return Quartz.CGEventSourceSecondsSinceLastEventType(Quartz.kCGEventSourceStateHIDSystemState, Quartz.kCGAnyInputEventType)
def state():
    """what is his: the strips, MASTER, the side rack, the settings file (but not the clock-like ones)"""
    m, u = call('/status')['master'], call('/ui')
    s = {a['id']: [a[k] for k in ('db', 'mute', 'colour', 'rack_bypass', 'rack_fader')] + [a['fx']] for a in call('/apps')['apps']}
    p = subprocess.run(['defaults', 'export', 'community.auroville.appaudiomixer', '-'], capture_output=True).stdout
    return {'strips': s, 'master': [m[k] for k in ('db', 'mute', 'device', 'volume')] + [m['rack'][k] for k in ('bypass', 'fader', 'fx')],
            'ui': [u[k] for k in ('drawer', 'app', 'mixer_width', 'wish', 'windows')], 'settings': __import__('plistlib').loads(p)}
def installed(shots, d):
    if idle() < 120 or fx(): return check(False, 'nobody at the Mac and an empty rack on MASTER', (round(idle()), fx()))
    pid = int(subprocess.run(['pgrep', '-x', 'AppAudioMixer'], capture_output=True, text=True).stdout.split()[0])
    was, t = state(), time.time(); print('installed: v', call('/status')['version'], flush=True)
    try:
        for n, r in PLUGS:
            if os.environ.get('ONLY', '') in n:
                if idle() < time.time() - t: return check(False, 'he came back to the Mac: stopped')
                one(n, int(os.environ.get('ROUNDS', r)), pid, shots, d)
    finally:
        while fx(): do('remove'); time.sleep(0.3)
        call('/ui', {'drawer': was['ui'][0]}); time.sleep(9)                 # past the eight seconds of Undo
        now = state()
        for k in was: check(was[k] == now[k], f'his {k}: as before', [(x, was[k].get(x), now[k].get(x)) for x in {**was[k], **now[k]} if was[k].get(x) != now[k].get(x)] if isinstance(was[k], dict) else (was[k], now[k]))

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        if LIVE: installed(shots, d)
        else:
            bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
            bench.start(d); time.sleep(1); main(shots, d)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: LIVE or bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
