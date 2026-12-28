#!/usr/bin/env python3
"""v90 (AAM-G1). Marko, 26.12.2026: "Please never use in my design these green buttons. Everything is orange or yellow."
1. No green colour in app/*.swift that the mixer draws. 2. GET /ui: the level line's colour at three levels, and every slot and card lamp.
3. The window's own picture with a level fed into the line: no green pixel; 400 % of the line and of the drawer's power icon.
  test_green.py <AAM.app> [picture folder]      exit 0 = green.  v89 is red."""
import os, sys, re, glob, time, shutil, colorsys, tempfile, subprocess
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import bench
from bench import call
from PIL import Image, ImageChops
fails = []
def check(ok, what, seen=''):
    print(('ok    ' if ok else 'FAIL  ') + what + ('' if ok else f'  {seen}'), flush=True)
    if not ok: fails.append(what)
def green(c):
    h, s, v = colorsys.rgb_to_hsv(*c)
    return 70 <= h * 360 <= 170 and s > 0.25 and v > 0.25
NUM = r'(0x[0-9A-Fa-f]+|[0-9.]+)(?:\s*/\s*255)?'
def colours(line):
    for m in re.finditer(r'(?:0x|#)([0-9A-Fa-f]{6})\b', line): yield [int(m[1][i:i + 2], 16) / 255 for i in (0, 2, 4)]
    for m in re.finditer(rf'red:\s*{NUM}\s*,\s*green:\s*{NUM}\s*,\s*blue:\s*{NUM}', line, re.I):
        yield [int(x, 16) / 255 if x.startswith('0x') else float(x) for x in m.groups()]
    T = r'Double\((0x[0-9A-Fa-f]{2})\)\s*/\s*255'                       # [Double(0x56) / 255, ...]
    for m in re.finditer(rf'{T}\s*,\s*{T}\s*,\s*{T}', line): yield [int(x, 16) / 255 for x in m.groups()]
    for m in re.finditer(r'\brgb\((0x[0-9A-Fa-f]{2}|\d+)\s*,\s*(0x[0-9A-Fa-f]{2}|\d+)\s*,\s*(0x[0-9A-Fa-f]{2}|\d+)\)', line):      # rgb(0xD2, 0x69, 0x1E)
        yield [int(x, 0) / 255 for x in m.groups()]
def source():
    app = open(f'{ROOT}/app/App.swift').read(); found = []
    for f in sorted(glob.glob(f'{ROOT}/app/*.swift')):
        for n, l in enumerate(open(f), 1):
            # the shared E16 kit's own default, never drawn here because App.swift puts the skin's meter colour in its place
            if os.path.basename(f) == 'E16Kit.swift' and 'static var meter' in l and 'E16Theme.meter = { K.meterBar }' in app: continue
            if any(green(c) for c in colours(l)) or re.search(r'\.green\b(?!Component)|systemGreen|\.mint\b', l): found.append(f'{os.path.basename(f)}:{n}')
    check(not found, 'no green in the sources', found)
def greens(im): return sum(k for k, p in im.getcolors(im.width * im.height) if green([x / 255 for x in p]))
def picture():
    return Image.open(bench.shot(os.path.join(tempfile.gettempdir(), 'aam_green.png'))).convert('RGB')
def big(im, box, out):
    im.crop(box).resize(((box[2] - box[0]) * 4, (box[3] - box[1]) * 4), Image.NEAREST).save(out)
def main(shots):
    call('/ui', {'drawer': True}); call('/bench/size', {'w': 1100, 'h': 760}); time.sleep(1)
    call('/fx', {'app': 'bench.0', 'add': 'AUHipass'}); time.sleep(3)
    call('/ui', {'panel': 'Google Chrome'}); time.sleep(1.5)
    ui = call('/ui'); line = ui.get('hairline') or []
    check(len(line) == 3 and not any(green(c) for c in line), 'GET /ui: the level line at -20, -8, -1 dB is not green', line)
    lamps = [s['lamp'] for s in ui['slots']] + [c['lamp'] for c in ui['cards']]
    check(lamps and all(max(abs(a * 255 - b) for a, b in zip(l, (233, 133, 59))) < 1 for l in lamps), 'GET /ui: a plug-in that is on is #E9853B in the slot and on the card', lamps)
    w = [float(v) for v in re.findall(r'[\d.]+', ui['window'])]
    call('/bench/level', {'db': -54}); time.sleep(2.5); off = picture()
    shown = {}
    for db in (-1, -8, -20):
        call('/bench/level', {'db': db}); time.sleep(0.6 if db == -1 else 4); shown[db] = picture()
    im = shown[-20]; k = im.width / w[0]
    y0, y1 = int(120 * k), int(145 * k)                                # the header's row of device names, the line under them
    box = ImageChops.difference(im, off).crop((0, y0, int(600 * k), y1)).getbbox()
    box = box and (box[0], box[1] + y0, box[2], box[3] + y0)
    check(bool(box), 'the level line moved in the header', box)
    check(greens(im) == 0, 'the picture with a level on the line has no green pixel', greens(im))
    power = next(b for b in ui['buttons']['front'] if b['id'] == 'power')
    top = im.height / k - w[1]                                        # the title bar
    pbox = (int((power['x'] - 14) * k), int((power['y'] + top - 12) * k), int((power['x'] + 14) * k), int((power['y'] + top + 12) * k))
    orange = sum(n for n, (r, g, b) in im.crop(pbox).getcolors(10000) if r > 170 and r > g > b and r - b > 90)
    check(orange > 10, 'the power icon on the drawer card is orange in the picture', orange)
    if shots and box:
        lbox = (max(0, box[0] - 20), max(0, box[1] - 36), min(im.width, box[2] + 20), min(im.height, box[3] + 10))
        big(im, lbox, f'{shots}/level_line_400.png'); big(shown[-1], lbox, f'{shots}/level_line_loud_400.png'); big(im, pbox, f'{shots}/power_icon_400.png')

if __name__ == '__main__':
    d = tempfile.mkdtemp(); shots = sys.argv[2] if len(sys.argv) > 2 else None
    if shots: os.makedirs(shots, exist_ok=True)
    try:
        source()
        bench.prepare(sys.argv[1], d); subprocess.run(['defaults', 'write', bench.ID, 'benchStrips', '-int', '2'])
        bench.start(d); time.sleep(1); main(shots)
    except Exception as e: check(False, 'the test ran to its end', repr(e))
    finally: bench.stop(); shutil.rmtree(d, ignore_errors=True)
    print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
