#!/usr/bin/env python3
"""v66 (AAM-T1): a bench test never leaves a strip in the mixer he listens through. For every tests/<name>/run.sh: the strip ids of
the INSTALLED mixer (GET /apps, reads only) before it, and again a few seconds after it: no new id, and no strip
that now points at an ended process.
  test_clean.py [name ...]     default: every run.sh but this one; exit 0 = green.  v65 is red (live)."""
import glob, json, os, subprocess, sys, time, urllib.request
os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
get = lambda p: json.load(urllib.request.urlopen('http://127.0.0.1:8855' + p, timeout=5))
ids = lambda: {a['id']: a['pids'] for a in get('/apps')['apps']}
def alive(pid):
    try: os.kill(pid, 0); return True
    except ProcessLookupError: return False
    except PermissionError: return True
names = sys.argv[1:] or sorted(n for n in (os.path.basename(os.path.dirname(f)) for f in glob.glob('tests/*/run.sh')) if n != 'clean')
print('info  installed mixer', get('/status')['version'])
bad = []
for n in names:
    before = ids()
    r = subprocess.run([f'tests/{n}/run.sh'], capture_output=True, text=True)
    time.sleep(3); after = ids()
    new = sorted(set(after) - set(before)); gone = sorted(set(before) - set(after))
    # a strip left from an earlier run comes back under the same id: it now points at a process that has ended
    new += sorted(i for i in set(after) & set(before) if after[i] != before[i] and not any(map(alive, after[i])))
    print(('FAIL ' if new else 'ok   '), f'{n}: run.sh exit {r.returncode}, strips {len(before)} -> {len(after)}, new {new}, gone {gone}')
    if r.returncode: print('\n'.join((r.stdout + r.stderr).splitlines()[-8:]))
    if new: bad.append(n)
print('clean: ' + ('FAILED ' + str(bad) if bad else 'OK')); sys.exit(1 if bad else 0)
