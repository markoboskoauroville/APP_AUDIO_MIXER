#!/usr/bin/env python3
"""AAM-FR1 (v94): see run.sh. A program of the test's own (Stand.swift) is the app in front. The bench takes the installed app's way to the screen
(POST /bench/forward); every route that opens or shows a window is called. After each: the front app is still the stand, it was never lost for a
moment (its own log), and the window stands in front of the stand's. A click in the mixer still brings it forward (the last row)."""
import os, re, shutil, subprocess, sys, tempfile, time
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'); sys.path.insert(0, ROOT + '/tools')
import bench
A, fails = 'Music', []
def run(*a): return subprocess.run(a, capture_output=True, text=True).stdout
def front():
    m = re.search(r'"pid"\s*=\s*(\d+)', run('lsappinfo', 'info', '-only', 'pid', run('lsappinfo', 'front').strip())); return int(m[1]) if m else 0
def until(f, s=6):
    t = time.time()
    while time.time() - t < s:
        if f(): return True
        time.sleep(0.1)
    return bool(f())
def main(app):
    d = tempfile.mkdtemp(); log = d + '/stand.log'; open(log, 'w').close(); stand = None; was = front()
    m = re.search(r'="([^"]+)"', run('lsappinfo', 'info', '-only', 'bundleid', run('lsappinfo', 'front').strip())); name = m[1] if m and 'loginwindow' not in m[1] else ''
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Stand', ROOT + '/tests/front/Stand.swift'], check=True)
        bench.prepare(app, d); bench.start(d); time.sleep(1); me = int(open(bench.PIDF).read())
        post = lambda p, **b: bench.call(p, b)
        fx = lambda **k: post('/fx', app=A, **k)
        ui, st = lambda: bench.call('/ui'), lambda: bench.call('/status')
        rack = lambda: next(a for a in bench.call('/apps')['apps'] if a['name'] == A)['fx']
        fx(add='AULowpass'); assert until(lambda: len(rack()) == 1), 'no plug-in in the rack'
        if not post('/bench/forward', on=True).get('ok'): print('the bench has no /bench/forward'); return 2
        stand = subprocess.Popen([d + '/Stand', log], stdin=subprocess.PIPE)
        if not until(lambda: front() == stand.pid): print(f'the stand did not come to the front (front pid {front()}): not run'); return 2
        def order(pid): return next((n for n, l in enumerate(run(d + '/Stand', 'order').split('\n')) if l.startswith(f'{pid} ')), None)
        def back():
            if front() != stand.pid: stand.stdin.write(b'again\n'); stand.stdin.flush(); until(lambda: front() == stand.pid)
            time.sleep(0.2); return front() == stand.pid
        plug = lambda: bool(ui()['windows']) and ui()['windows'][0]['loaded']
        listed = lambda: 'Other audio processing' in ui()['open_windows']
        shown = lambda: st()['window']['shown'] and not st()['window']['minimized']
        def row(what, call, seen, over=True, takes=False):
            """over: a window of the mixer must stand in front of the stand's; takes: this one SHOULD come forward (a hand)"""
            if not back(): fails.append(what); print(f'FAIL  {what}: the stand is not in front before the call'); return
            n = os.path.getsize(log); call(); ok = until(seen, 8); time.sleep(0.6)
            now, lost = front(), 'lost' in open(log).read()[n:]
            mine, his = order(me), order(stand.pid); above = mine is not None and his is not None and mine < his
            good = ok and ((now == me) if takes else (now == stand.pid and not lost and (above or not over)))
            if not good: fails.append(what)
            who = {stand.pid: 'the other app', me: 'THE MIXER'}.get(now, f'pid {now}')
            print(f'{"ok   " if good else "FAIL "} {what}: front after = {who}, lost the front = {lost}, done = {ok}, window over the other app = {above}', flush=True)
        row('POST /fx do:window', lambda: fx(index=0, do='window'), plug)
        row('POST /fx do:window, open already', lambda: fx(index=0, do='window'), plug)
        row('POST /fx do:place minimized', lambda: fx(index=0, do='place', minimized=True), lambda: ui()['windows'][0]['minimized'], over=False)
        row('POST /fx do:place back', lambda: fx(index=0, do='place', minimized=False), lambda: not ui()['windows'][0]['minimized'])
        fx(index=0, do='place', minimized=True); until(lambda: ui()['windows'][0]['minimized'])
        row('POST /fx do:window, minimized', lambda: fx(index=0, do='window'), lambda: not ui()['windows'][0]['minimized'])
        row('POST /fx do:close', lambda: fx(index=0, do='close'), lambda: not ui()['windows'], over=False)
        row('POST /fx add window:true', lambda: fx(add='AUHipass', window=True), lambda: len(rack()) == 2 and plug())
        fx(index=1, do='close'); fx(index=1, do='remove')
        row('POST /window shown:false', lambda: post('/window', shown=False), lambda: not st()['window']['shown'], over=False)
        row('POST /window shown:true', lambda: post('/window', shown=True), shown)
        row('POST /window shown:true, shown already', lambda: post('/window', shown=True), shown)
        row('POST /window minimized:true', lambda: post('/window', minimized=True), lambda: st()['window']['minimized'], over=False)
        row('POST /window minimized:false', lambda: post('/window', minimized=False), shown)
        post('/window', minimized=True); until(lambda: st()['window']['minimized'])
        row('POST /window shown:true, minimized', lambda: post('/window', shown=True), shown)
        row('POST /window top:true', lambda: post('/window', top=True), lambda: st()['window']['top'])
        row('POST /window top:false', lambda: post('/window', top=False), lambda: not st()['window']['top'], over=False)
        row('POST /window settings:true', lambda: post('/window', settings=True), lambda: st()['window']['settings'], over=False)
        row('POST /window settings:false', lambda: post('/window', settings=False), lambda: not st()['window']['settings'], over=False)
        row('POST /chooser app', lambda: post('/chooser', app=A), lambda: ui()['chooser'].get('app') == A, over=False)
        row('POST /chooser shown:false', lambda: post('/chooser', shown=False), lambda: not ui()['chooser'], over=False)
        row('POST /processing/window', lambda: post('/processing/window'), listed)
        row('POST /processing/window, open already', lambda: post('/processing/window', shown=True), listed)
        row('POST /processing/window shown:false', lambda: post('/processing/window', shown=False), lambda: not listed(), over=False)
        for what, call in (('POST /ui panel', lambda: post('/ui', panel=A)), ('POST /fx do:open', lambda: fx(index=0, do='open'))):
            post('/window', shown=False); until(lambda: not st()['window']['shown'])
            row(what + ', the mixer put away', call, shown)
        post('/window', shown=False); until(lambda: not st()['window']['shown'])
        row('POST /fx add, drawer open, the mixer put away', lambda: fx(add='AUHipass'), lambda: len(rack()) == 2 and shown())
        # the other way: a hand on the window button of the slot still brings the plug-in's window forward (the click goes through the mixer's own events)
        def hand():
            post('/bench/press', name='Open AULowpass window')
        row('a CLICK on the window button of the slot', hand, plug, takes=True)
    finally:
        if stand: stand.terminate(); stand.wait()
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
        if name: subprocess.run(['osascript', '-e', f'tell application id "{name}" to activate']); print('the front app again:', name, until(lambda: front() == was))
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); return 1 if fails else 0
if __name__ == '__main__': sys.exit(main(sys.argv[1]))
