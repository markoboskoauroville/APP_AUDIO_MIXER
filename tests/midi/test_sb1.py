#!/usr/bin/env python3
"""AAM-SB1 (v106): see run.sh. In map mode a slot's MIDI number stands BESIDE the plug-in's name, not over its first letters.
  test_sb1.py <AAM.app> [picture folder]      v105 is red."""
import os, sys, time, shutil, tempfile
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, ident, picture, A
FX = ('AUHipass', 'AULowpass')
def rack(n): return next(r for r in call('/ui')['racks'] if r['app'] == n)
def slots(n): return [s for s in rack(n)['slots'] if not s['empty']]
def over(a, b): return a[0] < b[0] + b[2] - 0.5 and b[0] < a[0] + a[2] - 0.5 and a[1] < b[1] + b[3] - 0.5 and b[1] < a[1] + a[3] - 0.5
def whole(s): return len(s['name_box']) == 4 and s['name_box'][2] >= s['name_ideal'] - 0.5
def main(application, shots):
    d = tempfile.mkdtemp(); master = 'MASTER'
    try:
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1570, 'h': 760}); time.sleep(1)
        a = ident(); names = (A, master)
        for n, key in ((A, a), (master, 'master')):
            for k, u in enumerate(FX):
                call('/fx', {'app': key, 'add': u}); until(lambda: any(r['app'] == n and len(slots(n)) == k + 1 for r in call('/ui')['racks']), 20)
        time.sleep(1)
        def all_(): return [(n, s) for n in names for s in slots(n)]
        check(len(all_()) == 4 and all(whole(s) for _, s in all_()), 'out of map mode every name is whole', all_())
        post(do='mode', on=True)
        for tag, maps in (('short numbers', [dict(channel=2, cc=21), dict(channel=1, note=62), dict(channel=3, note=30), dict(channel=3, cc=41)]),
                          ('the widest numbers', [dict(channel=16, note=8), dict(channel=16, cc=127), dict(e16=16, push=True), dict(channel=16, note=1)])):
            for c, m in zip((a + '.fx.0', a + '.fx.1', 'master.fx.0', 'master.fx.1'), maps):
                r = post(do='map', control=c, **m); check(r.get('ok') is True, 'map ' + c, r)
            until(lambda: all(s['number_box'] for _, s in all_())); time.sleep(0.8)
            seen = [(n, s['name'], s['name_box'], s['number_box'], s['name_ideal']) for n, s in all_()]
            check(all(s['number_box'] and s['name_box'] for _, s in all_()), tag + ': every slot has a name and a number', seen)
            check(all(s['number_box'] and not over(s['name_box'], s['number_box']) and s['name_box'][0] >= s['number_box'][0] + s['number_box'][2] - 0.5 for _, s in all_()), tag + ': the number does not cover the name, the name stands after it', seen)
            if tag == 'short numbers': check(all(whole(s) for _, s in all_()), tag + ': and every name is whole', seen)
            else: check(all(s['name_box'][2] >= 30 for _, s in all_()), tag + ': at least the start of every name is there', seen)
            picture((shots or d) + ('/slot_numbers.png' if tag == 'short numbers' else '/slot_numbers_wide.png'))
        post(do='mode', on=False); time.sleep(0.8)
        check(all(whole(s) and not s['number_box'] for _, s in all_()), 'map mode off: the names are whole again, no number', all_())
    finally:
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
