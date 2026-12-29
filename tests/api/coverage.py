#!/usr/bin/env python3
"""AAM-A1: walks docs/API_COVERAGE.md on the bench (tools/bench.py). See coverage.sh.
  coverage.py <AAM.app>     every row: its route called, the state read back through GET
  coverage.py --list        only the controls and the rows, no app started
  coverage.py <AAM.app> --rows a,b   the gate of one step (v74): green when these rows and every row that has a route are green; the other rows
                            without a route are only named. v75: after every row the bench must not be the active app: no route may take the front window from him."""
import glob, json, os, plistlib, re, shutil, subprocess, sys, tempfile, time, urllib.request
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'); sys.path.insert(0, ROOT + '/tools')
import bench
CONTROL = re.compile(r'''\bButton(\(| \{)|\bMenu \{|Toggle\(|TextField\("|Picker\("|Stepper\(|[tT]apGesture|DragGesture|KeyMenuItem\(|NSMenuItem\(title|func (mouseDown|mouseDragged|mouseUp|rightMouseDown|scrollWheel)|#selector\(NSResponder|onSubmit|onExitCommand|case (126|125|53):|StripeIcon\(|HeadIcon\(|LightButton\(name|RightClick \{|Swatch\(c|[^.]button\("|button\(s\.|(  |\{ )end\("|performDrag|sendAction|clickCount|styleMask|\("(Remove|Show mixer)|\.on(Drag|Drop)\b|dropDestination|draggable\(|NSDraggingSource|Slider\(''')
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
def get(p): called.append('GET ' + p.split('?')[0]); return bench.call(p)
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
def record():                                    # into a folder of the test, never his Music
    d = tempfile.mkdtemp(); post('/bench/record', folder=d)
    try: return both(lambda v: post('/record', app=A, on=v), lambda: app()['recording'], (True, False)) and get('/record')['last']['file'].startswith(d) and len(os.listdir(d)) == 1
    finally: shutil.rmtree(d, ignore_errors=True)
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
    a = fx()[0]['snapshot']; do('snapshot'); b = fx()[0]['snapshot']; rack = app()['fx']
    bad = all(do('recall', name=n).get('ok') is False for n in ('nobody', b.swapcase())); time.sleep(1); bad = bad and app()['fx'] == rack and not snapfile('nobody')
    do('recall', name=a); return bool(a) and b != a and bad and until(lambda: fx()[0]['snapshot'] == a)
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
def code(p, b):
    """the status code of a POST, as a program sees it"""
    called.append('POST ' + p)
    try:
        with urllib.request.urlopen(urllib.request.Request(bench.URL + p, data=json.dumps(b).encode(), headers={'Content-Type': 'application/json'}), timeout=20) as r: return r.status
    except urllib.error.HTTPError as e: return e.code
def refusals():
    """AAM-A5: a POST /fx that names a do and cannot do it is refused (400: word or field, 404: no such place) and both racks stay as they are"""
    def racks(): return fx(), st()['master']['rack']['fx']
    was, wrong = racks(), []
    def no_(want, **b):
        got = code('/fx', b)
        if got != want: wrong.append(f'{b} {got}, not {want}')
    words = ('window', 'close', 'place', 'open', 'toggle', 'bypass', 'remove', 'up', 'down', 'snapshot', 'recall', 'sidechain',
             'snapshot_rename', 'snapshot_update', 'snapshot_delete', 'snapshot_undo')
    for w in words:
        no_(404, app='master', index=7, do=w)                      # an empty rack
        no_(404, app=A, index=len(was[0]), do=w); no_(404, app=A, index=-1, do=w)
        no_(400, app=A, do=w)
    for i in ('0', True, None): no_(400, app=A, index=i, do='bypass')
    no_(404, app=A, index=0.5, do='bypass')
    for b in ({}, {'index': 0}, {'index': 7}): no_(400, app=A, do='nonsense', **b)
    no_(400, app=A, index=0, do=3); no_(400, app=A, index=0, do='recall'); no_(400, app=A, add=3); no_(400, app=A, add='AUHipass', index=0, do='bypass')
    time.sleep(1.5); same = racks() == was
    while len(fx()) > len(was[0]): do('remove', len(fx()) - 1)    # v76 added one
    for w in wrong[:12]: print('      ' + w)
    if wrong: print(f'      {len(wrong)} wrong answers; racks unchanged: {same}')
    return not wrong and same
def wrong_values():
    """AAM-A5: the other POST routes: a value of the wrong kind or out of range is refused and nothing moves"""
    def now(): u, m = ui(), st()['master']; return [(a['db'], a['mute'], a['out'], a['colour']) for a in get('/apps')['apps']], m['db'], m['mute'], st()['duck_db'], u['wish'], u['drawer'], get('/latency')['mode']
    was, wrong = now(), []
    def no_(p, want=400, **b):
        got = code(p, b)
        if got != want: wrong.append(f'{p} {b} {got}, not {want}')
        return got == want
    for b in ({'db': 'x'}, {'db': 999}, {'db': True}, {'mute': 'x'}, {'out': 3}): no_('/set', app=A, **b)
    no_('/set', 404, app=A, db=-9, out='nobody')
    for b in ({'db': 'x'}, {'db': 999}, {'db': True}, {'volume': 7}, {'mute': 'x'}): no_('/master', **b)
    no_('/latency', mode='mid', reset='x')
    for b in ({'db': 'x'}, {'db': 999}, {'db': True}, {'seconds': -5}, {'seconds': 'x'}, {'except': 'x'}, {'except_pids': 'x'}): no_('/duck', **b)
    no_('/colour', app=A, rgb=[999, 0, 0]); no_('/colour', app=A, rgb=[True, 0, 0])
    for b in ({'mixer_width': 'x'}, {'mixer_width': -50}, {'mixer_width': 99999}, {'drawer': 'x'}, {'fit_strips': 'x'}): no_('/ui', **b)
    no_('/e16/inject', bytes=[999, 999, 999], test=True)
    # the E16's light file is the real one: a number out of range goes out only after the route has shown that it refuses a text
    if all([no_('/e16', brightness='x'), no_('/e16', screen='x'), no_('/e16', leds_muted='x')]): no_('/e16', brightness=99); no_('/e16', screen=7); no_('/e16', brightness=-1)
    time.sleep(0.5); same = now() == was; post('/unduck')
    for w in wrong[:40]: print('      ' + w)
    if wrong or not same: print(f'      {len(wrong)} wrong answers; unchanged: {same}', '' if same else (was, now()))
    return not wrong and same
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
def frame(): return [float(x) for x in re.findall(r'-?[0-9.]+', st()['window']['frame'])]
def near(a, b): return len(a) == len(b) and all(abs(x - y) < 1.5 for x, y in zip(a, b))
def move():                                      # x, y = the lower left corner on the screens, as frame in GET /status says it
    f = frame(); a = [f[0] + 40, f[1] - 30]; ok = post('/window', x=a[0], y=a[1]).get('ok') is True and until(lambda: near(frame(), a + f[2:]), 4)
    saved = near([float(x) for x in re.findall(r'-?[0-9.]+', kept('windowFrame'))], a + f[2:])
    bad = no('/window', x=99999, y=99999) and no('/window', x='left', y=0) and no('/window', x=True, y=0) and no('/window', x=10) and near(frame(), a + f[2:])
    return ok and saved and bad and post('/window', x=f[0], y=f[1]).get('ok') is True and until(lambda: near(frame(), f), 4)
def size():                                      # the upper left corner stays, as when he pulls its lower right one
    f = frame(); top = f[1] + f[3]
    def one(w, h): return post('/window', w=w, h=h).get('ok') is True and until(lambda: near(frame(), [f[0], top - h, w, h]), 4) and near([float(x) for x in re.findall(r'-?[0-9.]+', kept('windowFrame'))], frame())
    ok = one(1200, 700) and one(1300, 760); now = frame()
    return ok and all([no('/window', w=100, h=100), no('/window', w=90000, h=700), no('/window', w='x', h=700), no('/window', w=1200)]) and near(frame(), now) and one(f[2], f[3])
def small():
    def one(v): return post('/window', minimized=v).get('ok') is True and until(lambda: st()['window']['minimized'] is v, 6)
    return one(True) and one(False) and st()['window']['shown'] is True and no('/window', minimized='x')
def gear():
    def one(v): return post('/window', settings=v).get('ok') is True and until(lambda: st()['window']['settings'] is v and any(b['id'] == 'uninstall' for b in ui()['buttons']['gear']) is v, 5)
    return one(True) and one(False) and no('/window', settings='x') and st()['window']['settings'] is False
def place():
    do('window'); w = lambda: ui()['windows'][0]
    if not windows(1) or not until(lambda: w()['loaded'], 8): return False
    at = lambda: [float(x) for x in re.findall(r'-?[0-9.]+', w()['frame'])]; time.sleep(1); f = at()
    ok = do('place', x=f[0] - 30, y=f[1] - 25).get('ok') is True and until(lambda: near(at(), [f[0] - 30, f[1] - 25] + f[2:]), 4); now = at()
    bad = all(do('place', **k).get('ok') is False for k in ({}, {'x': 99999, 'y': 99999}, {'x': 'a', 'y': 1}, {'x': 5}, {'minimized': 'x'})) and at() == now
    def one(v): return do('place', minimized=v).get('ok') is True and until(lambda: w()['minimized'] is v, 6)
    ok = ok and one(True) and one(False); do('close'); return ok and bad and windows(0) and do('place', x=f[0], y=f[1]).get('ok') is False
def listed(): return 'Other audio processing' in ui()['open_windows']
def list_open(): post('/processing/window'); return until(listed) and get('/processing')['window'] is True
def list_close():
    post('/processing/window', shown=False); a = until(lambda: not listed()) and get('/processing')['window'] is False
    post('/processing/window', shown=True); b = until(listed); return a and b and no('/processing/window', shown='x') and listed() and post('/processing/window', shown=False).get('ok') is True and until(lambda: not listed())
def proc_close():
    """two invented processors (this test's own programs, POST /bench/rivals): the ticked one ends, the other goes on"""
    d = FOLDER[0]; open(d + '/r.c', 'w').write('#include <unistd.h>\nint main(){sleep(120);return 0;}\n'); ps = []
    try:
        for n in ('aamrivalA', 'aamrivalB'): subprocess.run(['cc', '-o', f'{d}/{n}', d + '/r.c'], check=True); ps.append(subprocess.Popen([f'{d}/{n}']))
        bench.call('/bench/rivals', {'names': ['aamrivalA', 'aamrivalB']}); ids = lambda: [o['id'] for o in get('/processing')['others']]
        if ids() != ['daemon.aamrivalA', 'daemon.aamrivalB']: return False
        post('/processing/window'); tick = post('/processing/window', picked=['daemon.aamrivalB']).get('ok') is True and get('/processing')['picked'] == ['daemon.aamrivalB']
        bad = no('/processing/close') and no('/processing/close', ids=[]) and no('/processing/close', ids='daemon.aamrivalA') and no('/processing/close', ids=['daemon.aamrivalA', 'nobody']) and no('/processing/window', picked=['nobody'])
        time.sleep(0.5); bad = bad and ps[0].poll() is None and ps[1].poll() is None
        ok = post('/processing/close', ids=['daemon.aamrivalA']).get('did') == ['stopped aamrivalA'] and until(lambda: ps[0].poll() is not None, 5)
        return tick and bad and ok and until(lambda: ids() == ['daemon.aamrivalB'], 5) and ps[1].poll() is None and get('/processing')['done'] == ['stopped aamrivalA']
    finally:
        for q in ps: q.kill(); q.wait()
        bench.call('/bench/rivals', {'names': []}); post('/processing/window', shown=False)
def select():
    def one(q, i): return post('/select', app=q).get('ok') is True and ui()['selected'] == i
    ok = one(A, app()['id']) and one('master', 'master') and one(ID, ID); post('/set', app=A, db=-10)
    bad = no('/select', app='nobody at all') and no('/select') and no('/select', app=3) and ui()['selected'] == ID
    bench.call('/bench/key', {'code': 125}); moved = until(lambda: abs(app()['db'] + 10.5) < 0.01, 3)              # the arrow moves the fader that the route selected
    post('/hidden', app=B, hide=True); hid = no('/select', app=B); post('/hidden', app=B, hide=False)
    ok = ok and one('none', None); bench.call('/bench/key', {'code': 125}); time.sleep(0.5); return ok and bad and moved and hid and abs(app()['db'] + 10.5) < 0.01 and one(None, None)
def midi_map():                                  # v95: with the controller itself: tests/midi
    ok = post('/midi', do='map', control=A, channel=2, cc=30).get('ok') is True
    ok = ok and [(m['control'], m['channel'], m['cc']) for m in get('/midi')['mappings']] == [(ID, 2, 30)]
    ok = ok and post('/midi', do='map', control=A, e16=16).get('ok') is True and [(m['e16'], m['push']) for m in get('/midi')['mappings']] == [(16, False)]      # v105
    return ok and post('/midi', do='map', control=A, channel=2, cc=30).get('ok') is True
def midi_rows():                                 # v98: by hand, with Delete: tests/midi/test_mm4.py
    post('/midi', do='mode', on=True); post('/midi', do='map', control=A, channel=2, cc=30); ok = post('/midi', do='rows', controls=[ID]).get('ok') is True and get('/midi')['rows'] == [ID]
    post('/midi', do='mode', on=False); return ok and get('/midi')['rows'] == [] and no('/midi', do='rows', controls=[ID])
def midi_sort():
    ok = post('/midi', do='sort', by='path', up=False).get('ok') is True and get('/midi')['sort'] == {'by': 'path', 'up': False}
    return post('/midi', do='sort', by='control', up=True).get('ok') is True and ok
def midi_kind():                                 # v104: leaves no mapping behind, midi-unmap counts them
    post('/midi', do='map', control='duckdepth', channel=1, cc=60); seen = lambda: next(m['kind'] for m in get('/midi')['mappings'] if m['control'] == 'duckdepth')
    ok = both(lambda v: post('/midi', do='kind', control='duckdepth', kind=v), seen, ('twos', 'absolute')); post('/midi', do='unmap', control='duckdepth'); return ok
def midi_select():
    post('/midi', do='mode', on=True); ok = post('/midi', do='select', control=A).get('ok') is True and get('/midi')['selected'] == ID; post('/midi', do='mode', on=False)
    return ok and no('/midi', do='select', control=A)
def panel():
    def one(n): return post('/ui', panel=n).get('ok') is True and until(lambda: ui()['app'] == n and ui()['drawer'], 3)
    post('/ui', drawer=False); ok = one(B) and kept('panelStrip') == app(B)['id'] and one('MASTER')
    bad = no('/ui', panel='nobody at all') and no('/ui', panel=3) and ui()['app'] == 'MASTER'; return ok and bad and one(A)
def chooser(): return ui()['chooser']
def opened(): return bool(chooser()) or (post('/chooser', app=A).get('ok') is True and until(lambda: chooser().get('app') == A))
def find():                                      # v81: typed = the matches and no folder, an empty box = the folders and no row
    ok = opened() and post('/chooser', typed='lowpass').get('ok') is True and any('AULowpass' in r for r in chooser()['rows']) and chooser()['folders'] == [] and chooser()['shows'] == 'matches'
    bad = no('/chooser', app='nobody at all') and no('/chooser', app=3) and no('/chooser', typed=3) and no('/chooser') and no('/chooser', folder='Apple') and chooser()['typed'] == 'lowpass'
    post('/chooser', typed=''); back = chooser()['rows'] == [] and len(chooser()['folders']) > 0
    return ok and bad and back and post('/chooser', shown=False).get('ok') is True and until(lambda: not chooser()) and no('/chooser', typed='x')
def folder():
    own = [e['name'] for e in get('/effects')['effects'] if e['maker'] == 'Apple']
    def is_open(): return [(f['maker'], f['plugins']) for f in chooser()['folders'] if f['open']]
    ok = opened() and is_open() == [] and post('/chooser', folder='Apple').get('ok') is True and is_open() == [('Apple', own)] and len(own) > 1
    bad = no('/chooser', folder='nobody at all') and is_open() == [('Apple', own)]
    post('/chooser', folder=''); shut = is_open() == []; post('/chooser', shown=False)
    return ok and bad and shut and until(lambda: not chooser())
def scroll(key, word):
    if not until(lambda: ui()[word].get('bar') and ui()[word]['content'] > ui()[word]['view'] + 20, 5): print('      no bar:', ui()[word]); return False
    b = ui()[word]; end = b['content'] - b['view']
    def one(v): return post('/ui', **{key: v}).get('ok') is True and until(lambda: abs(ui()[word]['at'] - v) < 1, 3)
    ok = one(round(end / 2)) and one(end) and one(10)
    return ok and all([no('/ui', **{key: v}) for v in (-5, end + 50, 'x', True)]) and abs(ui()[word]['at'] - 10) < 1 and one(0)
def scroll_strips():
    was = ui()['wish']; post('/ui', drawer=True, mixer_width=420)
    try: return scroll('strips_at', 'strips')
    finally: post('/ui', mixer_width=was)
def scroll_rack():
    post('/ui', panel=A); opened = [i for i, f in enumerate(fx()) if not f['open']]
    for i in opened: do('toggle', i)
    f = frame(); post('/window', w=f[2], h=480)
    try: return scroll('rack_at', 'rack') and post('/ui', drawer=False).get('ok') is True and no('/ui', rack_at=0)
    finally: post('/ui', drawer=True); post('/window', w=f[2], h=f[3]); [do('toggle', i) for i in opened]
OWNER = os.path.expanduser('~/.config/mantra-e16-owner.json')
def claim():
    """the bench's own owner file; the real one, and the installed mixer's E16, are the same before and after"""
    def real(): return (open(OWNER, 'rb').read(), os.stat(OWNER).st_mtime_ns) if os.path.exists(OWNER) else None
    def his():
        try: e = json.load(urllib.request.urlopen('http://127.0.0.1:8855/e16', timeout=5)); return {k: e.get(k) for k in ('on', 'connected', 'state', 'brightness', 'leds_muted', 'screen', 'holder', 'mine')}
        except OSError: return None
    was, him = real(), his(); own = bench.call('/bench/owner')['file']
    if not own or os.path.realpath(own) == os.path.realpath(OWNER) or 'BENCH' not in own: return False
    os.makedirs(os.path.dirname(own), exist_ok=True); json.dump({'owner': 'Somebody Else (Mantra)', 'pid': os.getpid(), 'since': ''}, open(own, 'w'))
    held = until(lambda: get('/e16')['holder'] == 'Somebody Else (Mantra)' and get('/e16')['mine'] is False, 4)
    bad = no('/e16', claim=False) and no('/e16', claim='x') and get('/e16')['mine'] is False
    ok = post('/e16', claim=True).get('mine') is True and get('/e16')['mine'] is True and 'Audio Mixer' in json.load(open(own))['owner']; time.sleep(1.5)
    return held and bad and ok and get('/e16')['mine'] is True and real() == was and his() == him
LIGHT = os.path.expanduser('~/.config/mantra-e16-light.json')
def own_light():
    """v78: the bench's own light file; his real one keeps its bytes and its time. A different value is written only after the
    same value has proved that the real file is not written (a red run must not move his E16)"""
    def real(): return (open(LIGHT, 'rb').read(), os.stat(LIGHT).st_mtime_ns) if os.path.exists(LIGHT) else None
    was = real()
    if not light('brightness') or real() != was: return False                 # red before v78: the same value, his file written again
    own = bench.call('/bench/light').get('file')
    if not own or os.path.realpath(own) == os.path.realpath(LIGHT) or 'BENCH' not in own: return False
    had = get('/e16')['brightness']; new = 0.5 if abs(had - 0.5) > 0.1 else 0.3
    post('/e16', brightness=new); ok = abs(get('/e16')['brightness'] - new) < 1e-9 and abs(json.load(open(own))['brightness'] - new) < 1e-9
    post('/e16', brightness=had)
    return ok and abs(json.load(open(own))['brightness'] - had) < 1e-9 and real() == was
FOLDER = []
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
    'proc-window': list_open, 'proc-window-close': list_close, 'proc-close': proc_close,
    'win-move': move, 'win-size': size, 'win-min': small, 'gear': gear, 'select': select, 'midi-mode': yes(lambda v: {'do': 'mode', 'on': v}, '/midi', lambda: get('/midi')['mode']), 'midi-select': midi_select, 'midi-rows': midi_rows, 'midi-sort': midi_sort, 'midi-map': midi_map,
    'midi-range': lambda: (post('/midi', do='map', control=A, channel=1, cc=21), both(lambda v: post('/midi', do='range', control=A, min=v), lambda: next(m['min'] for m in get('/midi')['mappings'] if m['what'] == 'Volume'), (-20, -60)))[1],
    'midi-invert': lambda: (post('/midi', do='map', control=A, channel=1, cc=21), post('/midi', do='invert', control=A).get('ok') is True and next((m['min'], m['max']) for m in get('/midi')['mappings'] if m['what'] == 'Volume') == (12, -60))[1],
    'midi-takeover': yes(lambda v: {'do': 'takeover', 'mode': 'pickup' if v else 'none'}, '/midi', lambda: get('/midi')['takeover'] == 'pickup'),
    'midi-kind': midi_kind,
    'midi-unmap': lambda: post('/midi', do='unmap', control=A).get('ok') is True and get('/midi')['mappings'] == [], 'panel-app': panel, 'scroll-strips': scroll_strips,
    'fader': lambda: both(lambda v: post('/set', app=A, db=v), lambda: app()['db'], (-20, 6)), 'fader-zero': lambda: both(lambda v: post('/set', app=A, db=v), lambda: app()['db'], (-20, 0)),
    'mute': yes(lambda v: {'app': A, 'mute': v}, '/set', lambda: app()['mute']), 'record': record, 'strip-out': out, 'colour': colour, 'colour-default': plain,
    'hide': yes(lambda v: {'app': ID, 'hide': v}, '/hidden', lambda: ID in get('/hidden')['hidden']), 'show-hidden': yes(lambda v: {'show': v}, '/hidden', lambda: get('/hidden')['shown']),
    'm-fader': lambda: both(lambda v: post('/master', db=v), lambda: round(st()['master']['db'], 1), (-12, 0)), 'm-mute': yes(lambda v: {'mute': v}, '/master', lambda: st()['master']['mute']),
    'fx-find': find, 'fx-folder': folder, 'fx-add': add, 'refusals': refusals, 'wrong-values': wrong_values,
    'fx-window': lambda: (do('window'), windows(1))[1], 'fx-window-close': lambda: (do('close'), windows(0))[1], 'fx-window-place': place,
    'fx-params': lambda: (lambda p: len(p) > 0 and all(x['min'] <= x['value'] <= x['max'] for x in p))(get(f'/fx/params?app={ID}&index=0').get('params', [])),      # v101: moved by a knob: tests/midi/test_mm7.py
    'fx-bypass': lambda: both(lambda v: do('bypass'), lambda: fx()[0]['bypass'], (True, False)),
    'rack-in': yes(lambda v: {'app': ID, 'bypass': v}, '/rack', lambda: app()['rack_bypass']), 'rack-place': lambda: both(lambda v: post('/rack', app=ID, fader=v), lambda: app()['rack_fader'], ('post', 'pre')),
    'fx-toggle': lambda: (lambda a: both(lambda v: do('toggle'), lambda: fx()[0]['open'], (not a, a)))(fx()[0]['open']),
    'snap-take': snap, 'snap-recall': recall, 'snap-rename': snap_rename, 'snap-update': snap_update, 'snap-delete': snap_delete, 'snap-undo': snap_undo,
    'fx-second': lambda: (post('/fx', app=A, add='AUHipass'), until(lambda: len(fx()) == 2))[1],
    'scroll-rack': scroll_rack, 'fx-up': lambda: order('up', 1), 'fx-down': lambda: order('down', 0), 'fx-undo': undo,
    'fx-remove': lambda: (lambda n: (do('remove', 1), until(lambda: names() == n[:1]))[1])(names()), 'fx-sidechain': key,
    'e16-light': own_light, 'e16-leds': lambda: light('leds_muted'), 'e16-screen': lambda: light('screen'), 'e16-claim': claim, 'e16-knobs': knob, 'quit': quit_}
HELP = {'fx-second': 'one more plug-in', 'refusals': 'a /fx call that cannot do anything is refused and changes nothing', 'wrong-values': 'a wrong value on any other route is refused'}   # steps of the walk, no row
def paper(table):
    known = {}
    for l in open(ROOT + '/tests/api/controls.tsv'):
        if not l.startswith('#'): f, ids, t = l.rstrip('\n').split('\t', 2); known[(f, t)] = ids.split()
    ids, found = [r['id'] for r in table], list(controls()); here = {(f, t) for f, _, t in found}
    new = [f'{f}:{n} {t[:90]}' for f, n, t in found if (f, t) not in known]; check(not new, f'every control of app/ ({len(found)}) is in controls.tsv', new)
    old = [k for k in known if k not in here]; check(not old, 'controls.tsv names no control that is gone', old)
    wrong = {i for v in known.values() for i in v if not i.startswith('-') and i not in ids}; check(not wrong, 'every control belongs to a row of the table', wrong)
    check(len(set(ids)) == len(ids), 'no row stands twice'); lost = set(CHECKS) - set(ids) - set(HELP); check(not lost, 'no check without a row', lost)
def missing(r): return 'MISSING' in r['route']
def walk(table, only):
    # 1600 wide: a header that changes its rows (DUCK showing) leaves DUCK DEPTH's accessibility value empty; v88 did so at 1300, v89's readout moves that to 1400
    by = {r['id']: r for r in table}; post('/bench/size', w=1600, h=800); post('/bench/master', settable=True, can_mute=True); time.sleep(1)
    for i, f in CHECKS.items():
        if only and i in by and missing(by[i]) and i not in only: print(f'--    {i}: not in this gate'); continue
        called.clear(); why = ''
        try: ok = bool(f())
        except Exception as e: ok, why = False, repr(e)
        if ok and bench.call('/bench/windows')['active']: ok, why = False, 'the bench is the active app: it took the front window'
        want = re.findall(r'(?:GET|POST) /[a-z0-9/]+', by[i]['route'].split('MISSING')[0]) if i in by else []
        if i in by and missing(by[i]): ok, why = False, why or 'the table has no route for it'
        check(ok and all(w in called for w in want), f'{i}: {by[i]["function"] + ", " + by[i]["route"] if i in by else HELP[i]}', why or f'called {sorted(set(called))}')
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
