#!/usr/bin/env python3
"""AAM-A1: walks docs/API_COVERAGE.md on the bench (tools/bench.py). See coverage.sh.
  coverage.py <AAM.app>     every row: its route called, the state read back through GET
  coverage.py --list        only the controls and the rows, no app started
  coverage.py <AAM.app> --rows a,b   the gate of one step (v74): green when these rows and every row that has a route are green; the other rows
                            without a route are only named. It never calls a route of FRONT (they can take the front window on the bench too)."""
import glob, os, plistlib, re, shutil, subprocess, sys, tempfile, time
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'); sys.path.insert(0, ROOT + '/tools')
import bench
CONTROL = re.compile(r'''\bButton(\(| \{)|\bMenu \{|Toggle\(|TextField\("|Picker\("|Stepper\(|[tT]apGesture|DragGesture|KeyMenuItem\(|NSMenuItem\(title|func (mouseDown|mouseDragged|mouseUp|rightMouseDown|scrollWheel)|#selector\(NSResponder|onSubmit|onExitCommand|case (126|125|53):|StripeIcon\(|HeadIcon\(|LightButton\(name|RightClick \{|Swatch\(c|[^.]button\("|button\(s\.|  end\("|performDrag|sendAction|clickCount|styleMask|\("(Remove|Show mixer)|\.on(Drag|Drop)\b|dropDestination|draggable\(|NSDraggingSource|Slider\(''')
A, B, ID, IN, OUT = 'Google Chrome', 'djay Pro', 'bench.0', 'BlackHole 2ch', 'BlackHole 16ch'
fails, called = [], []
def controls():
    for f in sorted(glob.glob(ROOT + '/app/*.swift')):
        if os.path.basename(f) == 'Bench.swift': continue
        for n, l in enumerate(open(f), 1):
            if CONTROL.search(l) and not l.lstrip().startswith('//'): yield os.path.basename(f), n, l.strip()
def rows():
    for l in open(ROOT + '/docs/API_COVERAGE.md'):
        c = [x.strip() for x in l.strip().strip('|').split('|')]
        if l.startswith('| ') and len(c) == 5 and c[0] != 'id': yield dict(zip(('id', 'function', 'where', 'route', 'tested'), c))
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def until(f, s=6):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def get(p): called.append('GET ' + p); return bench.call(p)
def post(p, **b): called.append('POST ' + p); return bench.call(p, b)
def app(n=A): return next(a for a in get('/apps')['apps'] if a['name'] == n)
def fx(): return app()['fx']
def names(): return [f['name'] for f in fx()]
def do(what, i=0, **k): return post('/fx', app=A, index=i, do=what, **k)
def st(): return get('/status')
def ui(): return get('/ui')
def both(put, seen, values):
    """each value put, then read back; True when all came back"""
    for v in values:
        put(v)
        if not until(lambda: seen() == v, 3): return False
    return True
def refused(r): return 'not on the bench' in str(r.get('error'))
def rate(key, dev, at):
    was = at(); other = 96000 if was != 96000 else 48000
    try: return both(lambda v: post('/rate', **{key: dev, 'rate': v}), at, (other, was))
    finally: post('/rate', **{key: dev, 'rate': was})
def dev(n, k): return next(d['rate'] for d in get('/rates')[k] if d['name'] == n)
def own_rate():                                  # the rate it has already, so nothing moves when his output is a BlackHole
    n = app()['rates']['plays_into']; r = post('/rate', app=ID, rate=dev(n, 'devices')); return refused(r) or ('BlackHole' in n and r.get('ok') is True)
def light(k):                                    # one file for every app and the real E16: only what stands there is written
    e = get('/e16'); post('/e16', **{x: e[x] for x in ('brightness', 'screen', 'leds_muted')}); return get('/e16')[k] == e[k]
def add():
    n = len(fx()); post('/fx', app=A, add='AULowpass'); return until(lambda: len(fx()) == n + 1) and 'AULowpass' in names()[-1]
def order(what, i):
    was = names(); do(what, i); now = names(); do('down' if what == 'up' else 'up', 1 - i); return was[0] != was[1] and now == was[::-1] and names() == was
def undo():
    n = names(); do('remove', 0); gone = names(); post('/fx', app=A, do='undo'); return gone == n[1:] and until(lambda: names() == n)
def windows(want): return until(lambda: len(ui()['windows']) == want)
def snap():
    n = len(fx()[0]['snapshots']); do('snapshot'); return until(lambda: len(fx()[0]['snapshots']) == n + 1 and fx()[0]['snapshot'] in fx()[0]['snapshots'])
def recall():
    a = fx()[0]['snapshot']; do('snapshot'); b = fx()[0]['snapshot']; do('recall', name=a); return a and b != a and until(lambda: fx()[0]['snapshot'] == a)
def key():
    post('/fx', app=A, add='AUDynamicsProcessor'); time.sleep(1)
    i = next((k for k, f in enumerate(fx()) if f['sidechain_able']), None)
    if i is None:                                # no plug-in with a sidechain among Apple's: take the first installed one that has it
        for n in ('Pro-C 2', 'Pro-Q 4', 'soothe3', 'Pro-Q 3'):
            if any(e['name'] == n or n in e['name'] for e in get('/effects')['effects']):
                post('/fx', app=A, add=n); time.sleep(3); i = next((k for k, f in enumerate(fx()) if f['sidechain_able']), None)
                if i is not None: break
    if i is None: return False
    do('sidechain', i, **{'from': B}); on = fx()[i]['sidechain']; do('sidechain', i, **{'from': 'none'}); return on == B and fx()[i]['sidechain'] is None
def knob():
    a = app()['db']; post('/e16/inject', bytes=[0xB0, 5, 2], test=True); return until(lambda: app()['db'] > a + 0.4)
def fit():
    post('/ui', mixer_width=400); a = ui()['wish']; post('/ui', fit_strips=True); return a == 400 and until(lambda: ui()['wish'] not in (0, 400))
def duck(): post('/duck', db=-24, seconds=30); a = st()['duck_db']; post('/unduck'); return a == -24 and st()['duck_db'] == 0
def reset(): post('/set', app=A, db=-9, mute=True); post('/reset'); a = app(); return a['db'] == 0 and a['mute'] is False
def colour(): post('/colour', app=ID, rgb=[1, 2, 3]); return app()['colour'] == [1, 2, 3]
def plain(): colour(); post('/colour', app=ID, default=True); return app()['colour_custom'] is False
def out():
    d = [o['name'] for o in get('/outputs')['outputs']]; return bool(d) and both(lambda v: post('/set', app=ID, out=v), lambda: app()['out'], (d[0], 'default'))
def yes(k, f, seen): return lambda: both(lambda v: post(f, **k(v)), seen, (True, False))
def no(p, **b): return post(p, **b).get('ok') is False
def kept(k): return subprocess.run(['defaults', 'read', bench.ID, k], capture_output=True, text=True).stdout.strip()
def shows(k): return next((x['value'] for x in ui()['buttons']['menus'] if x['id'] == k), None)          # what the control in the header says
def depth():
    def one(v): return post('/duck/depth', db=v).get('ok') is True and until(lambda: st()['duck_depth'] == v and shows('duck-depth') == f'{v} dB', 4) and float(kept('duckDepth') or 0) == v
    ok = all([one(v) for v in (-60, -3, -24)]); bad = all([no('/duck/depth', db=v) for v in (-61, 0, 12, -30.5, 'x', True)]) and no('/duck/depth') and st()['duck_depth'] == -24
    post('/duck', seconds=30); used = st()['duck_db'] == -24; post('/unduck'); return ok and bad and used
def skin():
    def one(v): return post('/skin', name=v).get('ok') is True and until(lambda: st()['skin'] == v.upper() and shows('skin') == v.upper(), 4) and kept('skin') == v.upper()
    return all([one(v) for v in ('PLATES', 'FOUNDRY', 'heaven', 'COPPER')]) and no('/skin', name='NEON') and no('/skin', name=3) and no('/skin') and st()['skin'] == 'COPPER'
def update():                                    # the look for a newer version is real (GitHub); the bench never installs one
    was = st()['update']['looked']; post('/update')
    def there(): u = st()['update']; return u['state'] in ('newest', 'found') and u['latest'] > 0 and u['looked'] > was and (u['state'] == 'found' or u['text'] == 'newest version')
    u = until(there, 90); s = st(); return u and (s['update']['latest'] > s['version']) == (s['update']['state'] == 'found')
def snapfile(n):
    f = glob.glob(os.path.expanduser('~/Library/Application Support/Application Audio Mixer BENCH/Presets/AULowpass*/') + glob.escape(n) + '.plist'); return f[0] if f else None
def state(n): return plistlib.load(open(snapfile(n), 'rb'))
def snap_rename():
    a, b = fx()[0]['snapshots'][:2]; do('recall', name=a); f = lambda **k: do('snapshot_rename', **k).get('ok') is False
    bad = f(name='nobody', to='X') and f(name=a, to=b) and f(name=a, to='  ') and f(name=a) and f(to='X') and fx()[0]['snapshots'][:2] == [a, b]
    ok = do('snapshot_rename', name=a, to='Vocal').get('ok') is True and until(lambda: 'Vocal' in fx()[0]['snapshots'] and a not in fx()[0]['snapshots'] and fx()[0]['snapshot'] == 'Vocal')
    return bad and ok and bool(snapfile('Vocal')) and not snapfile(a)
def snap_update():                               # the file gets other settings from outside; the update writes the plug-in's present ones, the undo brings the others back
    now = state('Vocal'); other = dict(now, name='Other settings'); plistlib.dump(other, open(snapfile('Vocal'), 'wb'), fmt=plistlib.FMT_BINARY)
    n = fx()[0]['snapshots']; bad = do('snapshot_update', name='nobody').get('ok') is False and do('snapshot_update').get('ok') is False and fx()[0]['snapshots'] == n and not snapfile('nobody')
    ok = do('snapshot_update', name='Vocal').get('ok') is True and state('Vocal') == now and fx()[0]['snapshot_undo'] == 'Vocal updated'
    return bad and ok and do('snapshot_undo').get('ok') is True and state('Vocal') == other and do('snapshot_update', name='Vocal').get('ok') is True and state('Vocal') == now
def snap_delete():
    n = fx()[0]['snapshots']; bad = do('snapshot_delete', name='nobody').get('ok') is False and do('snapshot_delete').get('ok') is False and fx()[0]['snapshots'] == n
    return bad and do('snapshot_delete', name='Vocal').get('ok') is True and 'Vocal' not in fx()[0]['snapshots'] and fx()[0]['snapshot'] == '' and not snapfile('Vocal')
def snap_undo():                                 # of the delete before it; the undo of an update stands in snap_update
    ok = fx()[0]['snapshot_undo'] == 'Vocal deleted' and do('snapshot_undo').get('ok') is True and 'Vocal' in fx()[0]['snapshots'] and fx()[0]['snapshot'] == 'Vocal' and bool(snapfile('Vocal'))
    return ok and fx()[0]['snapshot_undo'] == '' and do('snapshot_undo').get('ok') is False and do('snapshot_undo', 99).get('ok') is False
def quit_():
    """the BENCH copy ends by itself with exit code 0 and what was set just before stands after the next start; never called anywhere else"""
    post('/duck/depth', db=-42); post('/skin', name='PLATES'); had = names(); pid = int(open(bench.PIDF).read())
    if '--bench' not in subprocess.run(['ps', '-o', 'command=', '-p', str(pid)], capture_output=True, text=True).stdout: return False
    post('/set', app=A, db=-17); key = f'db.{app()["id"]}'; r = post('/quit'); code, t = None, time.time()
    while code is None and time.time() - t < 15:
        got, how = os.waitpid(pid, os.WNOHANG)
        if got: code = os.waitstatus_to_exitcode(how)
        time.sleep(0.05)
    if code is None: return False
    saved = kept(key); bench.start(FOLDER[0]); time.sleep(1); s = st()
    return r.get('ok') is True and code == 0 and float(saved or 0) == -17 and s['duck_depth'] == -42 and s['skin'] == 'PLATES' and until(lambda: names() == had)
FOLDER = []
FRONT = {'proc-window'}                          # can take the front window from whoever sits at the Mac: only in a full run
EXCEPTION = 'uninstall'                          # S2, 26.12.2026: any program could remove the app, so it gets no route; the only row that may say NONE
# the order matters: a rack is filled before it is worked on
CHECKS = {
    'win-hide': lambda: (post('/window', shown=False), until(lambda: st()['window']['shown'] is False))[1],
    'win-show': lambda: (post('/window', shown=True), until(lambda: st()['window']['shown'] is True))[1],
    'top': yes(lambda v: {'top': v}, '/window', lambda: st()['window']['top']), 'reset': reset,
    'latency': lambda: both(lambda v: post('/latency', mode=v), lambda: get('/latency')['mode'], ('low', 'high', 'mid')), 'duck-test': duck, 'duck-depth': depth, 'skin': skin, 'update': update,
    'in-rate': lambda: rate('input', IN, lambda: dev(IN, 'inputs')), 'out-rate': lambda: rate('device', OUT, lambda: dev(OUT, 'devices')),
    'in-device': lambda: refused(post('/input', device=IN)), 'out-device': lambda: refused(post('/output', device=OUT)), 'takeover': lambda: refused(post('/takeover')),
    'strip-in-rate': own_rate,
    'drawer': yes(lambda v: {'drawer': v}, '/ui', lambda: ui()['drawer']), 'split': lambda: both(lambda v: post('/ui', mixer_width=v), lambda: ui()['wish'], (420, 500)), 'split-fit': fit,
    'proc-window': lambda: (post('/processing/window'), until(lambda: 'Other audio processing' in ui()['open_windows']))[1],
    'fader': lambda: both(lambda v: post('/set', app=A, db=v), lambda: app()['db'], (-20, 6)), 'fader-zero': lambda: both(lambda v: post('/set', app=A, db=v), lambda: app()['db'], (-20, 0)),
    'mute': yes(lambda v: {'app': A, 'mute': v}, '/set', lambda: app()['mute']), 'strip-out': out, 'colour': colour, 'colour-default': plain,
    'hide': yes(lambda v: {'app': ID, 'hide': v}, '/hidden', lambda: ID in get('/hidden')['hidden']), 'show-hidden': yes(lambda v: {'show': v}, '/hidden', lambda: get('/hidden')['shown']),
    'm-fader': lambda: both(lambda v: post('/master', db=v), lambda: round(st()['master']['db'], 1), (-12, 0)), 'm-mute': yes(lambda v: {'mute': v}, '/master', lambda: st()['master']['mute']),
    'fx-find': lambda: any('AULowpass' in e['name'] for e in get('/effects')['effects']), 'fx-add': add,
    'fx-window': lambda: (do('window'), windows(1))[1], 'fx-window-close': lambda: (do('close'), windows(0))[1],
    'fx-bypass': lambda: both(lambda v: do('bypass'), lambda: fx()[0]['bypass'], (True, False)),
    'rack-in': yes(lambda v: {'app': ID, 'bypass': v}, '/rack', lambda: app()['rack_bypass']), 'rack-place': lambda: both(lambda v: post('/rack', app=ID, fader=v), lambda: app()['rack_fader'], ('post', 'pre')),
    'fx-toggle': lambda: (lambda a: both(lambda v: do('toggle'), lambda: fx()[0]['open'], (not a, a)))(fx()[0]['open']),
    'snap-take': snap, 'snap-recall': recall, 'snap-rename': snap_rename, 'snap-update': snap_update, 'snap-delete': snap_delete, 'snap-undo': snap_undo,
    'fx-second': lambda: (post('/fx', app=A, add='AUHipass'), until(lambda: len(fx()) == 2))[1],
    'fx-up': lambda: order('up', 1), 'fx-down': lambda: order('down', 0), 'fx-undo': undo,
    'fx-remove': lambda: (lambda n: (do('remove', 1), until(lambda: names() == n[:1]))[1])(names()), 'fx-sidechain': key,
    'e16-light': lambda: light('brightness'), 'e16-leds': lambda: light('leds_muted'), 'e16-screen': lambda: light('screen'), 'e16-knobs': knob, 'quit': quit_}
HELP = {'fx-second'}                              # a step of the walk, no row
def paper(table):
    known = {}
    for l in open(ROOT + '/tests/api/controls.tsv'):
        if not l.startswith('#'): f, ids, t = l.rstrip('\n').split('\t', 2); known[(f, t)] = ids.split()
    ids, found = [r['id'] for r in table], list(controls()); here = {(f, t) for f, _, t in found}
    new = [f'{f}:{n} {t[:90]}' for f, n, t in found if (f, t) not in known]; check(not new, f'every control of app/ ({len(found)}) is in controls.tsv', new)
    old = [k for k in known if k not in here]; check(not old, 'controls.tsv names no control that is gone', old)
    wrong = {i for v in known.values() for i in v if not i.startswith('-') and i not in ids}; check(not wrong, 'every control belongs to a row of the table', wrong)
    check(len(set(ids)) == len(ids), 'no row stands twice'); lost = set(CHECKS) - set(ids) - HELP; check(not lost, 'no check without a row', lost)
def missing(r): return 'MISSING' in r['route']
def walk(table, only):
    by = {r['id']: r for r in table}; post('/bench/size', w=1400, h=800); post('/bench/master', settable=True, can_mute=True); time.sleep(1)
    for i, f in CHECKS.items():
        if only and (i in FRONT or (i in by and missing(by[i]) and i not in only)): print(f'--    {i}: not in this gate'); continue
        called.clear(); why = ''
        try: ok = bool(f())
        except Exception as e: ok, why = False, repr(e)
        want = re.findall(r'(?:GET|POST) /[a-z0-9/]+', by[i]['route'].split('MISSING')[0]) if i in by else []
        if i in by and missing(by[i]): ok, why = False, why or 'the table has no route for it'
        check(ok and all(w in called for w in want), f'{i}: {by[i]["function"] + ", " + by[i]["route"] if i in by else "one more plug-in"}', why or f'called {sorted(set(called))}')
    for r in table:
        if r['id'] == EXCEPTION: check(r['route'].startswith('NONE'), f'{EXCEPTION}: no route, by decision', r['route'])
        elif r['id'] not in CHECKS and only and missing(r) and r['id'] not in only: print(f'--    {r["id"]}: not in this gate')
        elif r['id'] not in CHECKS: check(False, f'{r["id"]}: {r["function"]}', 'no route: ' + r['route'] if missing(r) else 'a route, but no check')
if __name__ == '__main__':
    table = list(rows()); only = sys.argv[sys.argv.index('--rows') + 1].split(',') if '--rows' in sys.argv else []; paper(table)
    odd = [i for i in only if i not in [r['id'] for r in table]]; check(not odd, 'the rows of the gate stand in the table', odd) if only else None
    if sys.argv[1] != '--list':
        d = tempfile.mkdtemp()
        try:
            bench.prepare(sys.argv[1], d); bench.start(d); time.sleep(1)
            r = get('/rates'); used = [x['name'] for x in r['devices'] + r['inputs'] if x['name'] in (IN, OUT) and x['also_used_by']]
            if used: print('in use now, not run:', used); sys.exit(2)
            FOLDER.append(d); walk(table, only)
        finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    none = [r['id'] for r in table if missing(r)]
    print(f'{len(table)} functions, {len(none)} without a route: ' + ', '.join(none)); print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
