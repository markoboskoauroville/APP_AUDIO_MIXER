#!/usr/bin/env python3
"""v63 (AAM-N1): a process without an app is named after what it is. Two players as the Mac has them (own session, parent
launchd): a plain python script, and a stand-in of the voice engine (MANTRA_VOICE/voiced.py with the real bundleid.py);
plus systemsoundserverd. The bench looks only at these pids (POST /bench/look), it taps nothing.
  test_names.py <AAM.app> [picture folder]      exit 0 = green.  v62 is red."""
import os, sys, time, shutil, tempfile, subprocess, signal
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
PY = os.path.expanduser('~/.pyenv/versions/3.10.14/bin/python3')
TONE = """import os, sys, time, math, array
sys.path.insert(0, os.path.expanduser('~/Developer/MANTRA_VOICE'))
if sys.argv[1:] == ['claim']:
    import bundleid; bundleid.claim()
import sounddevice as sd
a = array.array('f', [0.0005 * math.sin(2 * math.pi * 440 * i / 48000) for i in range(48000)])
open(__file__ + '.pid', 'w').write(str(os.getpid()))
with sd.RawOutputStream(samplerate=48000, channels=1, dtype='float32') as s:
    for _ in range(40): s.write(a.tobytes())
"""
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + f'  {seen}')
    if not ok: fails.append(what)
def player(path, *args):
    os.makedirs(os.path.dirname(path), exist_ok=True); open(path, 'w').write(TONE)
    subprocess.run(['sh', '-c', '"$0" "$@" >/dev/null 2>&1 &', PY, path, *args], start_new_session=True)      # reparented to launchd
    for _ in range(50):
        try: return int(open(path + '.pid').read())
        except Exception: time.sleep(0.2)
    raise SystemExit('the player did not start: ' + path)
def main(d, shots, pids):
    pids += [player(d + '/s/mytone.py'), player(d + '/MANTRA_VOICE/voiced.py', 'claim')]
    system = int(subprocess.run(['pgrep', '-x', 'systemsoundserverd'], capture_output=True, text=True).stdout.split()[0])
    call('/bench/look', {'pids': pids + [system]}); time.sleep(2)
    apps = call('/apps')['apps']; by = {p: a for a in apps for p in a['pids']}
    name = lambda p: by.get(p, {}).get('name')
    check(name(pids[0]) == 'mytone.py', 'a plain python script reads its file name', name(pids[0]))
    check(name(pids[1]) == 'Voice Engine', 'the voice path reads Voice Engine', name(pids[1]))
    check(by.get(pids[1], {}).get('icon') is True, 'and has its icon', by.get(pids[1], {}).get('icon'))
    check(by.get(pids[1], {}).get('id') == 'python3.10', 'and keeps its saved fader and rack (id python3.10)', by.get(pids[1], {}).get('id'))
    check(by.get(pids[0], {}).get('id') != by.get(pids[1], {}).get('id'), 'another script is another strip')
    check(name(system) == 'System Sounds', 'systemsoundserverd reads System Sounds', name(system))
    bad = [a['name'] for a in apps if a['name'].lower().startswith(('python', 'pid '))]
    check(not bad, 'no strip named after an interpreter or a pid', bad)
    if shots: call('/bench/size', {'w': 1500, 'h': 700}); time.sleep(1); bench.shot(os.path.join(shots, 'names.png'))
if __name__ == '__main__':
    d = tempfile.mkdtemp(); pids = []; shots = sys.argv[2] if len(sys.argv) > 2 else None
    try:
        bench.prepare(sys.argv[1], d)
        subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1.5); main(d, shots, pids)
    finally:
        for p in pids:
            try: os.kill(p, signal.SIGTERM)
            except Exception: pass
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print(f'{len(fails)} failed'); sys.exit(1 if fails else 0)
