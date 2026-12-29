#!/usr/bin/env python3
"""AAM-IN1: see run.sh. install.main() itself runs, with every program it would start and every answer of the mixer replaced; it is stopped at the quit."""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'tools'))
import install
fails = []
class Swap(Exception): pass
class Clock:
    now = 0.0
    def time(s): return s.now
    def sleep(s, n): s.now += n
    def strftime(s, f): return 'test'
def strip(name, sounding=False, meter=0.0, recording=False): return {'name': name, 'sounding': sounding, 'meter': [meter, 0], 'recording': recording}
def wait(apps, master=lambda t: 0.0):
    """seconds until the swap would begin, or the words it gave up with"""
    c = Clock()
    class Done: returncode = 0; stdout = ''; stderr = 'Authority=Mantra Apps'
    class Sub:
        @staticmethod
        def run(*a, **k): return Done
    def run(*a):
        if a[0] == 'osascript': raise Swap
        return Done
    install.time, install.subprocess, install.run = c, Sub, run
    install.version, install.pid, install.state, install.os.makedirs = lambda a: 1, lambda: [], dict, lambda *a, **k: None
    install.get = lambda p: {'apps': apps(c.now)} if p == '/apps' else {'master': {'meter': [0, master(c.now)]}}
    try: install.main()
    except Swap: return c.now
    except SystemExit as e: return str(e)
def check(ok, what, seen):
    print(('ok    ' if ok else 'FAIL  ') + what, seen)
    if not ok: fails.append(what)
near = lambda w, s: isinstance(w, float) and s <= w < s + 1
never = lambda w: 'no silence' in str(w)
R = 'DaVinci Resolve'
w = wait(lambda t: [strip(R, sounding=True)]); check(near(w, 11), 'an app that holds the output open, meters at 0: 11 seconds, then the swap', w)
w = wait(lambda t: [strip(R, True, 0.4)]); check(never(w), 'an app that is heard: never', w)
w = wait(lambda t: [strip(R, True, 0.01, )]); check(never(w), 'also a very quiet one', w)
w = wait(lambda t: [strip(R, True), strip('Music', True, 0.3 if t < 20 else 0)]); check(near(w, 31), 'music that ends after 20 s: 11 seconds after it', w)
w = wait(lambda t: [strip('Music', True, 0.3 if t % 8 < 1 else 0)]); check(never(w), 'gaps shorter than 11 s: never', w)
w = wait(lambda t: [strip(R, True)], lambda t: 0.2); check(never(w), "MASTER's meter moves: never", w)
w = wait(lambda t: [strip('Google Chrome', recording=True)]); check(never(w), 'a channel is recorded, also silent: never', w)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
