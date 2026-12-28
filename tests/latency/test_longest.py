#!/usr/bin/env python3
"""v92 (AAM-N3): the ms behind High is the click's way also with a plug-in in the strip's rack (on, asleep, rack Out), through MASTER's bus with a
plug-in in MASTER's rack, with two apps (the longest way) and through the rate converter: within 1 ms in Low, Mid and High, its parts in GET /latency.
BlackHole 2ch and 16ch only, at the rates they have; nothing on a speaker.   test_longest.py <AAM.app> [one] [idle] [converted]      exit 0 = green, v91 is red, idle: v92 too."""
import os, statistics, sys, tempfile
from live import *
from parts import MODES, BH2, BH16, ZERO, add, effect, rack
bad = 0
PART = ('strip_ms', 'strip_plugins_ms', 'converter_ms', 'master_bus_ms', 'master_plugins_ms')
FREE = {'master_bus_ms'}         # how full the bus's ring stands is another at every start, 0 is one of them: judged by read and by the sum
def check(ok, what, seen=''):
    global bad; bad += not ok; print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
def click(l, least=0.04, settle=2.5):
    """the pulse's way in ms: the middle of six, the slowest player's when two play"""
    time.sleep(settle); l.tell('mark'); time.sleep(3); x = call('/latency'); time.sleep(3); r = l.read(); r['app'] = x      # the app is read in the middle: the converter creeps
    w = [n for n, k in r['latency'] for _ in range(k)]
    assert r['peak'] > least and len(w) >= 4, ('no signal', r)
    top = max(w); w = [n for n in w if n > top - r['rate'] / 200]
    return statistics.median(w) * 1000 / r['rate'], r
def same(l, what, has=(), **k):
    app = l.strip()['name']; real, r = click(l, **k); x = r['app']; p = x.get('parts') or {}
    shown = call('/latency')['shown']; u = (call('/ui').get('latency_text') or {}).get('text', '')
    check(abs(x['through_ms'] - real) <= 1, f"{what}: shown {x['shown']}, the click {real:.2f} ms", {'click': r['latency'][:3], 'parts': p})
    check(u == shown and x['shown_frames'] == x['frames'] and abs(x['through_frames'] - x['through_ms'] * x['shown_frames'] / x['shown_ms']) <= 1, f'{what}: the window shows it, through_frames too, the buffer stays before the slash', (u, shown, x['through_frames'], x['shown_ms']))
    check(all(k in p for k in PART) and abs(sum(p[k] for k in PART) - x['through_ms']) < 0.05 and p['app'] == app and p['read'] is True
          and all((abs(p[k]) > 0) == (k in has or k == 'strip_ms') for k in PART if k not in FREE & set(has)), f'{what}: its parts ' + ', '.join(f"{k[:-3]} {p.get(k)}" for k in PART if p.get(k)), p)
    return real, p
def latent(i):
    """a plug-in that is installed and reports a delay, loaded without its window"""
    for n in ('Gullfoss Master', 'Gullfoss', 'soothe3', 'Clarity Vx', 'AUPeakLimiter', 'AUDynamicsProcessor'):
        e = effect([n])
        if not e: continue
        add(i, e); f, k = rack(i)
        if k['latency'] > 0: return e, k['latency']
        call('/fx', {'app': i, 'index': len(f) - 1, 'do': 'remove'}); until(lambda: not rack(i)[0])
    raise SystemExit('no installed plug-in reports a delay')
def second(d):
    """a second player under another name the installed mixer never taps: its program"""
    c = d + '/AAM Two.app'; subprocess.run(['ditto', d + '/AAM Ear.app', c], check=True); m = c + '/Contents/MacOS/'; os.rename(m + 'arkaudiod', m + 'AirPlayXPCHelper')
    p = plistlib.load(open(c + '/Contents/Info.plist', 'rb')); p.update(CFBundleIdentifier='community.auroville.aamtwo', CFBundleName='AAM Two', CFBundleExecutable='AirPlayXPCHelper'); plistlib.dump(p, open(c + '/Contents/Info.plist', 'wb'))
    subprocess.run(['codesign', '--force', '-s', '-', c], check=True, capture_output=True); return m + 'AirPlayXPCHelper'
def one():
    l = Live(sys.argv[1], tempfile.mkdtemp()); two = None
    try:
        call('/bench/live', {'readout': BH2}); assert l.tap().get('ok'); i = l.strip()['id']
        e, n = latent(i); print(f'      plug-in: {e}, reports {n} samples')
        for m in MODES: call('/latency', {'mode': m}); same(l, f'{m}, {e} in the strip', {'strip_plugins_ms'})
        call('/latency', {'mode': 'mid'})
        call('/fx', {'app': i, 'index': 0, 'do': 'bypass'}); time.sleep(1); check(rack(i)[0][0]['asleep'], 'it is off and sleeps'); same(l, 'mid, asleep', {'strip_plugins_ms'})
        call('/fx', {'app': i, 'index': 0, 'do': 'bypass'}); call('/rack', {'app': i, 'bypass': True}); same(l, 'mid, the rack Out', {'strip_plugins_ms'}); call('/rack', {'app': i, 'bypass': False})
        add('master', effect([ZERO])); b = call('/bench/live', {'master': BH2}); check(b.get('bus') is True, "MASTER's bus runs on BlackHole 2ch", b)
        bus = {'strip_plugins_ms', 'master_bus_ms'}
        if b.get('bus'):
            for m in MODES * 2: call('/latency', {'mode': m}); same(l, f"{m}, through MASTER's bus", bus)
            add('master', e)
            for m in MODES: call('/latency', {'mode': m}); same(l, f"{m}, {e} in MASTER too", bus | {'master_plugins_ms'})
            call('/bench/live', {'master': ''})
        # a second app beside it, without a plug-in: the number stays the longest way
        call('/latency', {'mode': 'mid'}); c = second(l.d)
        two = subprocess.Popen([c], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); two.stdout.readline(); time.sleep(1)
        call('/bench/live', {'pids': [l.ear.pid, two.pid], 'out': BH2}); time.sleep(1)
        w = [k for k, _ in click(l, 0.005)[1]['latency']]; check(len(call('/apps')['apps']) == 2 and max(w) - min(w) > n - 50, f'two apps sound, their clicks come at {sorted(w)}', (w, [(a['id'], a['name'], a['pids'], a['error'], a['debug']['calls'], a['debug']['raw_peak'], a['plays_to']) for a in call('/apps')['apps']]))
        same(l, 'mid, two apps: the longest way', {'strip_plugins_ms'}, least=0.005)      # two sines may nearly cancel
    finally:
        if two: two.stdin.close(); two.wait(5)
        l.close()
    check(l.kept, 'his own preferences are untouched')
def idle():
    """nothing sounds any more: the number stays that of the way that was read, not of an app whose bus was never read"""
    l = Live(sys.argv[1], tempfile.mkdtemp()); two = None
    try:
        call('/bench/live', {'readout': BH2}); c = second(l.d)
        two = subprocess.Popen([c], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, env={**os.environ, 'EAR_HUSH': '1'}); two.stdout.readline()
        pids = {'pids': [l.ear.pid, two.pid]}; call('/bench/live', {**pids, 'out': BH2}); add('master', effect([ZERO])); b = call('/bench/live', {'master': BH2}); time.sleep(3)
        was = call('/latency'); a = call('/apps')['apps']
        check(b.get('bus') is True and was['parts']['read'] and sorted(x['sounding'] for x in a) == [False, True], 'one app sounds through the bus, one stands ready silent', (was['parts'], [(x['name'], x['sounding']) for x in a]))
        l.tell('hush'); time.sleep(1); call('/bench/look', pids); time.sleep(1); x = call('/latency')
        check(not any(y['sounding'] for y in call('/apps')['apps']), 'now nothing sounds')
        check(x['parts']['read'] and abs(x['through_ms'] - was['through_ms']) < 0.3, f"the number stays: {was['shown']}, silent {x['shown']}", x['parts'])
    finally:
        if two: two.stdin.close(); two.wait(5)
        l.close()
    check(l.kept, 'his own preferences are untouched')
def converted():
    os.environ['EAR_HEAR'] = BH16; os.environ['EAR_SEE'] = '0.0005'; l = Live(sys.argv[1], tempfile.mkdtemp())
    try:
        call('/bench/live', {'readout': BH16}); assert l.tap(out=BH16).get('ok'); time.sleep(1); a = l.strip()['rates']
        check(a['converting'], f"the converter runs, {a['in']} to {a['out']}", a)
        for m in MODES if a['converting'] else (): call('/latency', {'mode': m}); same(l, f"{m}, converted {a['in']} to {a['out']}", {'converter_ms'}, least=0.001, settle=6)
    finally: l.close(); os.environ.pop('EAR_HEAR'); os.environ.pop('EAR_SEE')
    check(l.kept, 'his own preferences are untouched')
if __name__ == '__main__':
    for part in [p for p in (one, idle, converted) if p.__name__ in (sys.argv[2:] or ('one', 'idle', 'converted'))]:
        try: part()
        except (Exception, SystemExit) as e: check(False, f'{part.__name__} ran to its end', repr(e))
    print('GREEN' if not bad else f'RED: {bad} failed'); sys.exit(bad > 0)
