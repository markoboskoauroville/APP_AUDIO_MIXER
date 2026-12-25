#!/usr/bin/env python3
"""v62: the bench window is swept like a drag, 200 resizes in 10 s, 520 to 1500 pt and back twice (the header has three layouts), then
jumped 45 times straight from layout to layout, while /status is asked every 100 ms.
Every answer comes within 300 ms, and the microphone listener is neither taken nor let go (GET /status `input_level`).
The bench has no microphone: a stand-in blocks its caller for 100 ms (open) and 40 ms (close).
  test_resize.py <AAM.app>      exit 0 = green.  The logic of v61 is red."""
import os, sys, time, shutil, tempfile, threading
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import bench
from bench import call
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + f'  {seen}')
    if not ok: fails.append(what)
def ear(): return call('/status')['input_level']
def drag(k): return 520 + abs((k % 100) - 50) * 20 - (20 if k % 100 == 0 else 0)
def jump(k): return (520, 900, 1500)[k % 3] + k % 7
def resizing(width, n, secs):
    took, sizes, stop, errors = [], [], threading.Event(), []
    def poll():
        while not stop.is_set():
            t = time.time()
            try: call('/status')
            except Exception as e: errors.append(repr(e))
            took.append((time.time() - t) * 1000); time.sleep(max(0, 0.1 - (time.time() - t)))
    th = threading.Thread(target=poll); th.start(); t0 = time.time()
    try:
        for k in range(n):
            time.sleep(max(0, t0 + k * secs / n - time.time()))
            sizes.append(call('/bench/size', {'w': width(k), 'h': 600 + k % 50})['content'])
        spent = time.time() - t0
    finally: stop.set(); th.join()
    return took, sizes, spent, errors
def main():
    time.sleep(1); a = ear()
    check(a['listening'], 'the window is shown: it listens', a)
    for what, width, n, secs in (('drag', drag, 200, 10), ('jumps', jump, 45, 0)):      # a jump costs about 70 ms of drawing alone: no pace asked
        took, sizes, spent, errors = resizing(width, n, secs); time.sleep(0.5); b = ear()
        check(len(set(sizes)) > 20, f'{what}: the window really changed its size', f'{len(set(sizes))} sizes')
        if secs: check(spent < secs * 1.15, f'{what}: {n} resizes in about {secs} s', f'{spent:.1f} s')
        check(not errors and len(took) >= spent * 6, f'{what}: the API was asked all the time', f'{len(took)} polls in {spent:.1f} s, {len(errors)} errors')
        check(max(took) < 300, f'{what}: every /status under 300 ms', f'longest {max(took):.0f} ms')
        check((a['listens'], a['ends']) == (b['listens'], b['ends']), f'{what}: no listener taken or let go', f'{a} -> {b}')
    call('/window', {'shown': False}); time.sleep(0.5); h = ear()
    check(not h['listening'] and h['ends'] == b['ends'] + 1, 'window put away: the microphone is let go once', h)
    call('/window', {'shown': True}); time.sleep(0.5); h = ear()
    check(h['listening'] and h['listens'] == b['listens'] + 1, 'window shown again: it listens again, once', h)
    check(h['on_main'] == 0, 'never on the main thread', h['on_main'])
if __name__ == '__main__':
    d = tempfile.mkdtemp()
    try: bench.prepare(sys.argv[1], d); bench.start(d); time.sleep(1.5); main()
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print(f'{len(fails)} failed'); sys.exit(1 if fails else 0)
