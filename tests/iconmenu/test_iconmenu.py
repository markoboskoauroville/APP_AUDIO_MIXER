#!/usr/bin/env python3
"""v83 (AAM-RO1; Marko, 27.12.2026: "output devices should be first and input devices should be second"): the right-click menu of the
menu-bar icon. On the bench (tools/bench.py) the app's own menu is built and read; a pick runs the row's own action, the bench only notes the device.
  test_iconmenu.py <AAM.app> [picture folder]      exit 0 = green.  v82's order is red."""
import os, sys, time, shutil, tempfile, subprocess
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
OUT, IN = 'Output device', 'Input device'
TAIL = ['-', 'Show mixer', 'Check for an update', 'Quit AAM']
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def picture(out):
    """the open menu only: the bench's window of the pop-up menu level"""
    import Quartz
    pid = int(open(bench.PIDF).read())
    for w in Quartz.CGWindowListCopyWindowInfo(Quartz.kCGWindowListOptionOnScreenOnly, 0):
        if w['kCGWindowOwnerPID'] == pid and w['kCGWindowLayer'] == 101:
            r = w['kCGWindowBounds']; d = Quartz.CGGetDisplaysWithPoint((r['X'] + 5, r['Y'] + 5), 1, None, None)[1]
            check(bool(d) and Quartz.CGDisplayIsBuiltin(d[0]) == 1, 'the open menu is on the built-in display', dict(r))
            subprocess.run(['screencapture', '-x', '-o', '-l', str(w['kCGWindowNumber']), out]); return True
    return False
def main(shots):
    outs, ins = call('/outputs'), call('/inputs')
    o, i = [d['name'] for d in outs['outputs']], [d['name'] for d in ins['inputs']]
    rows = call('/bench/iconmenu', {}).get('rows', []); t = [r['title'] for r in rows]
    print('      the menu:', ' | '.join(t))
    at = lambda kind: [k for k, r in enumerate(rows) if r['kind'] == kind]
    po, pi = at('pickOutput:'), at('pickInput:')
    check(bool(po) and bool(pi), 'the menu has output and input devices', t)
    check(bool(po) and bool(pi) and max(po) < min(pi), 'every output device stands before the first input device', t)
    check(t == [OUT] + (o or ['No output device']) + ['-', IN] + (i or ['No input device']) + TAIL, 'each under its own heading, a line between, the rest as it was', t)
    check([rows[k]['title'] for k in po if rows[k]['on']] == [d['name'] for d in outs['outputs'] if d['default']], "the tick: the Mac's default output")
    check([rows[k]['title'] for k in pi if rows[k]['on']] == [d['name'] for d in ins['inputs'] if d['default']], "the tick: the Mac's default input")
    for k in po:
        r = call('/bench/iconmenu', {'pick': k}); check((r['asked_output'], r['asked_input']) == (t[k], ''), f'a click on the output {t[k]!r} selects it', r)
    for k in pi:
        r = call('/bench/iconmenu', {'pick': k}); check((r['asked_output'], r['asked_input']) == ('', t[k]), f'a click on the input {t[k]!r} selects it', r)
    check((call('/outputs')['default'], call('/inputs')['default']) == (outs['default'], ins['default']), "the Mac's own devices were not touched")
    if shots:
        os.makedirs(shots, exist_ok=True); call('/bench/iconmenu', {'open': True, 'x': 60, 'y': 60}); time.sleep(1)
        check(picture(os.path.join(shots, 'iconmenu.png')), 'picture of the open menu')
if __name__ == '__main__':
    d = tempfile.mkdtemp()
    try: bench.prepare(sys.argv[1], d); bench.start(d); time.sleep(1); main(sys.argv[2] if len(sys.argv) > 2 else None)
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
