"""live.py (AAM-L1): the bench copy on real CoreAudio. Its strip taps ToneEar and plays it back into BlackHole 2ch with the app's own build().
Both programs run under the name arkaudiod, which the installed mixer leaves alone: nothing on a speaker, no device setting of his is touched."""
import json, os, plistlib, shutil, subprocess, sys, time
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, os.path.join(HERE, '..', '..', 'tools'))
import bench
from bench import call
NAME = 'AAM Ear'; PLUGS = ['Clarity Vx Pro (s)', 'soothe3', 'Gullfoss', 'Pro-Q 4']      # what is installed here (auval -a)
def until(f, s=10):
    t = time.time()
    while time.time() - t < s:
        try:
            if f(): return True
        except Exception: pass
        time.sleep(0.1)
    return False
ID = 'community.auroville.appaudiomixer'
def prefs(): return subprocess.run(['defaults', 'export', ID, '-'], capture_output=True).stdout
def prepare(src, d):
    """the build itself, under its own id and signature (only so macOS lets it tap: the bench copy's own id has no System Audio Recording),
    its program named arkaudiod; --bench then keeps its preferences in the bench's own domain (Bench.ownPreferences), never in his"""
    a = d + '/AAM Bench.app'; c = a + '/Contents/'; subprocess.run(['ditto', src, a], check=True); os.rename(c + 'MacOS/AppAudioMixer', c + 'MacOS/arkaudiod')
    p = plistlib.load(open(c + 'Info.plist', 'rb')); p.update(CFBundleExecutable='arkaudiod', LSUIElement=True); plistlib.dump(p, open(c + 'Info.plist', 'wb'))
    subprocess.run(['codesign', '--force', '-s', os.environ.get('SIGN', 'Mantra Apps'), a], check=True, capture_output=True)
    subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '0'], check=True)
class Live:
    def __init__(s, src, d, ear=HERE + '/ToneEar.swift'):
        s.d = d; s.ear = None; s.pid = 0; s.his = prefs(); prepare(src, d)
        c = d + '/AAM Ear.app/Contents'; os.makedirs(c + '/MacOS')
        subprocess.run(['swiftc', '-O', '-o', c + '/MacOS/arkaudiod', ear], check=True, capture_output=True)
        plistlib.dump({'CFBundleIdentifier': 'community.auroville.aamear', 'CFBundleName': NAME, 'CFBundleExecutable': 'arkaudiod', 'CFBundlePackageType': 'APPL', 'LSUIElement': True}, open(c + '/Info.plist', 'wb'))
        subprocess.run(['codesign', '--force', '-s', '-', d + '/AAM Ear.app'], check=True, capture_output=True)
        subprocess.run(['open', '-n', '-g', d + '/AAM Bench.app', '--args', '--bench'], check=True)
        if not until(lambda: call('/ui'), 30): raise SystemExit('the bench does not answer')
        s.pid = int(subprocess.run(['pgrep', '-f', 'AAM Bench.app/Contents/MacOS/arkaudiod --bench'], capture_output=True, text=True).stdout.split()[0])
        if call('/apps')['apps']: s.close(); raise SystemExit('the bench does not use its own preferences: stopped before it could write into his')
        s.ear = subprocess.Popen([c + '/MacOS/arkaudiod'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        s.hello = json.loads(s.ear.stdout.readline())
        if 'error' in s.hello: s.close(); raise SystemExit(s.hello['error'])
    def alive(s): return subprocess.run(['kill', '-0', str(s.pid)], capture_output=True).returncode == 0
    def tell(s, w): s.ear.stdin.write(w + '\n'); s.ear.stdin.flush()
    def read(s): s.tell('read'); return json.loads(s.ear.stdout.readline())
    def tap(s, **k):
        r = call('/bench/live', {'pids': [s.ear.pid], 'out': 'BlackHole2ch_UID', **k})
        if not r.get('ok'): return r
        until(lambda: s.strip()['debug']['calls'] > 20); return r
    def strip(s): return next(a for a in call('/apps')['apps'] if a['pids'] == [s.ear.pid])
    def add(s, names):
        have = [e['name'] if isinstance(e, dict) else e for e in call('/effects')['effects']]
        for n in names:
            m = next((h for h in have if h.lower() == n.lower()), None) or next((h for h in have if n.lower() in h.lower()), None)
            if not m: print('      not installed:', n); continue
            k = len(s.strip()['fx']); call('/fx', {'app': s.strip()['id'], 'add': m})
            if not until(lambda: len(s.strip()['fx']) == k + 1, 40): print('      did not load:', m)
        a = s.strip()
        for i in range(len(a['fx'])): call('/fx', {'app': a['id'], 'index': i, 'do': 'close'})
        return [f['name'] for f in s.strip()['fx']]
    def cpu(s):
        t = subprocess.run(['ps', '-o', 'cputime=', '-p', str(s.pid)], capture_output=True, text=True).stdout.strip()
        v = 0.0
        for x in t.replace('-', ':').split(':'): v = v * 60 + float(x)
        return v
    def run(s, seconds, settle=2.0):
        """listen for a while: breaks in the sound, the way of the pulse, the processor time of the bench in percent of one core"""
        time.sleep(settle); call('/latency', {'reset': True}); s.tell('mark'); c0, t0 = s.cpu(), time.time(); time.sleep(seconds)
        r = s.read(); r['cpu'] = 100 * (s.cpu() - c0) / (time.time() - t0); r['app'] = call('/latency'); return r
    def close(s):
        if s.ear:
            try: s.ear.stdin.close(); s.ear.wait(5)
            except Exception: s.ear.kill()
        if s.pid and s.alive(): os.kill(s.pid, 15); until(lambda: not s.alive(), 5)
        subprocess.run(['/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister', '-u', s.d + '/AAM Bench.app'], capture_output=True)
        subprocess.run(['defaults', 'delete', bench.ID], capture_output=True); shutil.rmtree(os.path.expanduser('~/Library/Application Support/Application Audio Mixer BENCH'), ignore_errors=True)
        s.kept = prefs() == s.his; shutil.rmtree(s.d, ignore_errors=True)
