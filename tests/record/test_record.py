#!/usr/bin/env python3
"""AAM-RC1 (v110): see run.sh.   test_record.py <AAM.app> [picture folder]      v109 is red (no POST /record)."""
import array, datetime, glob, json, math, os, shutil, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE + '/../latency')
import bench
from bench import call
A, B, C = 'Google Chrome', 'djay Pro', 'Firefox'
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
def rec(app, on): return call('/record', {'app': app, 'on': on})
def app(n): return next(a for a in call('/apps')['apps'] if a['name'] == n)
def sound(f):
    """what ffprobe says of the file, and the tone measured in it: Hz by the zero crossings, peak of the left channel"""
    p = subprocess.run(['ffprobe', '-v', 'error', '-show_entries', 'stream=codec_name,sample_rate,channels:format=duration', '-of', 'json', f], capture_output=True, text=True)
    j = json.loads(p.stdout or '{}'); s = (j.get('streams') or [{}])[0]
    if not s: return {'error': p.stderr}
    raw = subprocess.run(['ffmpeg', '-v', 'error', '-i', f, '-f', 'f32le', '-c:a', 'pcm_f32le', '-'], capture_output=True).stdout
    x = array.array('f'); x.frombytes(raw); x = x[::int(s['channels'])]; r = int(s['sample_rate']); up = [i for i in range(1, len(x)) if x[i - 1] < 0 <= x[i]]
    return {'s': float(j['format']['duration']), 'hz': (len(up) - 1) * r / (up[-1] - up[0]) if len(up) > 2 else 0, 'peak': max(map(abs, x), default=0), 'codec': s['codec_name'], 'rate': r, 'ch': s['channels'],
            'step': max((abs(x[i] - x[i - 1]) for i in range(1, len(x))), default=0)}
def good(f, name, what, peak, secs=2.0, near=0.2):
    n = os.path.basename(f or ''); check(bool(f) and os.path.exists(f) and name in n and datetime.date.today().isoformat() in n and n.endswith('.wav'), f'{what}: the file is there, named by the channel and the date', f)
    if not f or not os.path.exists(f): return
    s = sound(f); check('error' not in s and s['ch'] == 2 and s['codec'] == 'pcm_f32le', f'{what}: ffprobe reads it', s)
    if 'error' in s: return
    check(abs(s['s'] - secs) < near, f"{what}: {s['s']:.3f} s long", s); check(abs(s['hz'] - 440) < 1, f"{what}: the tone in it is {s['hz']:.2f} Hz", s)
    check(abs(s['peak'] - peak) < 0.002, f"{what}: its peak {s['peak']:.4f}, as it came in", s)
    top = peak * 2 * math.pi * 440 / s['rate'] * 1.05; check(s['step'] < top, f'{what}: no break in the sine', (s['step'], top))
def take(n, secs=2.0):
    r = rec(n, True); t = time.time(); time.sleep(max(0, secs - 0.01)); e = rec(n, False); return e.get('file') or r.get('file'), time.time() - t
def colour(png, x, y, scale):
    import re
    s = png + '.s.png'; subprocess.run(['sips', '-m', '/System/Library/ColorSync/Profiles/sRGB Profile.icc', png, '--out', s], capture_output=True)
    d = subprocess.run(['ffmpeg', '-v', 'error', '-i', s, '-vf', f'crop=1:1:{int(x * scale)}:{int(y * scale)}', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-'], capture_output=True).stdout; os.remove(s); return tuple(d[:3])
def on_the_bench(application, shots):
    d = tempfile.mkdtemp(); music = d + '/Music'; os.makedirs(music)
    try:
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1300, 'h': 760}); time.sleep(1)
        r = call('/bench/record', {'folder': music}); check(r.get('ok') is True, 'the stand-in for the Music folder', r)
        f, s = take(A); check(bool(f) and os.path.dirname(f) == music, 'in the root of the folder', f); good(f, A, 'a channel', 0.1, s)
        check(call('/record').get('recordings') == [] and app(A).get('recording') is False, 'nothing records any more', call('/record'))
        # muted, fader down, a rack that changes the sound: the same tone in the file, nothing out
        call('/fx', {'app': A, 'add': 'AUHipass'}); until(lambda: app(A)['fx']); time.sleep(1)
        call('/bench/audio', {'reset': True}); time.sleep(1); loud = call('/bench/audio')['strips']['bench.0']['out']
        call('/set', {'app': A, 'mute': True}); time.sleep(0.5); call('/bench/audio', {'reset': True})
        f, s = take(A); out = call('/bench/audio')['strips']['bench.0']['out']
        check(loud > 1e-4 and out == 0, f'muted: {out} goes out ({loud:.4f} before)', (loud, out)); good(f, A, 'the muted channel', 0.1, s)
        call('/set', {'app': A, 'mute': False, 'db': -60}); time.sleep(0.3); f, s = take(A); good(f, A, 'the fader at the bottom', 0.1, s)
        # two at once, one of them muted
        call('/set', {'app': B, 'mute': True}); a, b = rec(B, True), rec(C, True); time.sleep(1); n = [x['app'] for x in call('/record').get('recordings', [])]
        check(sorted(n) == sorted([B, C]), 'two channels record at once', n); time.sleep(1); x, y = rec(B, False), rec(C, False)
        check(x.get('file') != y.get('file'), 'into two files', (x, y)); good(x.get('file'), B, 'the first of two', 0.1, near=0.3); good(y.get('file'), C, 'the second of two', 0.1, near=0.3)
        # the button
        time.sleep(1); ids = [q['id'] for q in call('/ui')['buttons']['front']]; strips = call('/apps')['apps']
        check(all(f"{q['id']}.record" in ids for q in strips), 'every channel has its button', ids)
        b0 = next((q for q in call('/ui')['buttons']['front'] if q['id'] == 'bench.0.record'), None)
        if b0:
            out = shots or d; scale = 2
            bench.shot(out + '/record_off.png'); call('/bench/press', {'name': 'bench.0.record'}); check(until(lambda: app(A)['recording']), 'pressed: it records'); time.sleep(0.6); bench.shot(out + '/record_on.png')
            import struct
            w, h = struct.unpack('>II', open(out + '/record_on.png', 'rb').read(24)[16:]); scale = w / 1300; bar = h / scale - 760
            px = lambda p: colour(p, b0['x'] - 33, b0['y'] + bar, scale); on, off = px(out + '/record_on.png'), px(out + '/record_off.png')
            check(all(abs(p - q) < 12 for p, q in zip(on, (0xE9, 0x85, 0x3B))), 'on is orange', on); check(max(off) - min(off) < 12, 'off is gray', off)
            time.sleep(0.8); live = call('/record')['recordings'][0]['file']; call('/bench/press', {'name': 'bench.0.record'}); check(until(lambda: not app(A)['recording']), 'pressed again: it stops')
            q = sound(live); check(abs(q.get('hz', 0) - 440) < 1, 'and the file is whole', q)
        k = len(glob.glob(music + '/*')); check(k == 6, 'six takes, six files, nothing else', k)
        # refused, and nothing changes
        check(rec('no such app', True).get('ok') is False and rec(A, 'x').get('ok') is False and rec(A, 1).get('ok') is False and call('/record', {'app': A}).get('ok') is False, 'wrong calls are refused')
        check(rec('master', True).get('ok') is False, 'MASTER has no sound of its own to record'); r = rec(A, False); check(r.get('ok') is True and r['recording'] is False, 'stopping what does not record is no error', r)
        r = [rec(A, True), rec(A, True)]; check(r[0]['file'] == r[1]['file'], 'started twice: one take', r); rec(A, False)
        call('/bench/record', {'folder': d + '/not there'}); r = rec(A, True); check(r.get('ok') is False and app(A)['recording'] is False, 'a folder that cannot be written: said, not recording', r)
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
def really(application):
    """the app's own tap (macOS, muted at the source) on a player into BlackHole 2ch, the file in his real ~/Music; the test takes its own files away again"""
    from live import Live
    l = Live(application, tempfile.mkdtemp()); mine = []
    try:
        used = [x['also_used_by'] for x in call('/rates')['devices'] if x['name'] == 'BlackHole 2ch']; print('BlackHole 2ch used by:', used)
        check(l.tap().get('ok') is True, 'a real tap'); NAME = l.strip()['name']; print('the strip:', NAME); time.sleep(2); l.tell('mark'); time.sleep(1); heard = l.read()['peak']
        f, s = take(NAME); mine.append(f); check(os.path.dirname(f or '') == os.path.expanduser('~/Music'), 'in the root of ~/Music', f); good(f, NAME, 'a real app', 0.05, s)
        call('/set', {'app': NAME, 'mute': True}); time.sleep(1); l.tell('mark'); time.sleep(0.3); f, s = take(NAME); mine.append(f); out = l.read()['peak']
        check(heard > 0.01 and out < 1e-5, f'muted: {out} comes out of the device ({heard:.4f} before)', (heard, out)); good(f, NAME, 'a real app, muted', 0.05, s)
        others = [n for u in used for n in u if n not in (NAME, 'AAM Bench', 'arkaudiod')]
        if others: print('--    BlackHole 2ch is used by', others, ': the change of rate is not run')
        else:                                                   # the device changes its rate under a recording: one file ends, the next begins
            dev = lambda: next(x['rate'] for x in call('/rates')['devices'] if x['name'] == 'BlackHole 2ch'); was = dev(); to = 44100 if was != 44100 else 48000
            r = rec(NAME, True); mine.append(r.get('file')); time.sleep(1)
            try:
                call('/rate', {'device': 'BlackHole 2ch', 'rate': to}); call('/bench/look', {'pids': [l.ear.pid]}); time.sleep(1.5); e = rec(NAME, False); mine.append(e['file'])
                x, y = sound(r['file']), sound(e['file'])
                check(r['file'] != e['file'] and x.get('rate') == was and y.get('rate') == to and x['s'] > 0.8 and y['s'] > 0.8 and e['error'] == '', 'the rate changes meanwhile: a second file at the new rate, both whole', (x, y, e))
            finally: call('/rate', {'device': 'BlackHole 2ch', 'rate': was}); check(until(lambda: dev() == was), 'the rate of BlackHole 2ch is as it was', dev())
        print('files:', mine)
    finally:
        l.close(); print('his preferences untouched:', l.kept)
        for f in mine:
            if f and os.path.exists(f): os.remove(f)      # only the files this run's own calls named
if __name__ == '__main__':
    on_the_bench(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
    if not fails or '--real' in sys.argv: really(sys.argv[1])
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
