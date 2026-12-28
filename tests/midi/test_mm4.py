#!/usr/bin/env python3
"""AAM-MM4 (v98): see run.sh. In map mode the list of mappings stands on the left as in Live (Channel, Note/Control, Path, Name): its rows are
GET /midi; a click on a row + Delete removes exactly it; Command and Shift choose several; a title sorts; a line below says what to do.
  test_mm4.py <AAM.app> [picture folder]      v97 is red."""
import os, sys, time, shutil, tempfile, subprocess, re
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE + '/../../tools'); sys.path.insert(0, HERE)
import bench
from bench import call
from test_midi import check, fails, until, post, midi, ident, button, click, picture, copper, A, B, NAME
def maps(): return {m['control'] for m in midi().get('mappings', [])}
def listed(): return [m['control'] for m in midi()['mappings']]
def buttons(p): return [b for b in call('/ui')['buttons']['front'] if b['id'].startswith(p)]
def rows(): return [b['id'][len('midi-row.'):] for b in sorted(buttons('midi-row.'), key=lambda b: b['y'])]
def words(): return {b['id'][len('midi-row.'):]: b['title'] for b in buttons('midi-row.')}
def chosen(): return set(midi().get('rows', []))
def width(): return float(re.findall(r'[\d.]+', call('/ui')['window'])[0])
def pick(c, **k): b = button('midi-row.' + c); return call('/bench/click', {'x': b['x'], 'y': b['y'], **k})
def main(application, shots):
    d = tempfile.mkdtemp(); src = None
    def send(st, a, b): src.stdin.write(f'{st} {a} {b}\n'); src.stdin.flush(); src.stdout.readline()
    try:
        subprocess.run(['swiftc', '-O', '-o', d + '/Source', HERE + '/Source.swift'], check=True)
        bench.prepare(application, d); bench.start(d); call('/bench/size', {'w': 1300, 'h': 760}); time.sleep(1)
        src = subprocess.Popen([d + '/Source', NAME], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True); assert src.stdout.readline() == 'ready\n'
        check(until(lambda: NAME in midi()['sources']), 'the source is heard', midi()['sources'])
        a, b = ident(), ident(B); f, mu, mr = a, a + '.mute', 'master.rack'
        head = button('midi'); check(not buttons('midi-row.') and button('midi-delete') is None, 'map mode off: no list')
        # three mappings, the first his way: a click on the fader, a turn
        post(do='mode', on=True); until(lambda: button('midi-map.' + f)); time.sleep(0.5)
        now = button('midi'); check(abs(now['x'] - head['x']) < 1 and abs(now['y'] - head['y']) < 1, 'the MIDI button stays under the pointer', (head, now))
        say = midi().get('status', ''); check('click a control' in say.lower(), 'nothing chosen: the line says what to do', say)
        check(rows() == [], 'no mapping: no row')
        click(button('midi-map.' + f)); until(lambda: midi()['selected'] == f); say = midi().get('status', ''); check(A in say and 'move' in say, 'a fader is chosen: the line names it', say)
        send(0xB0, 21, 64); check(until(lambda: maps() == {f}), 'CC 21 is memorized', maps()); check(until(lambda: rows() == [f]), 'and its row is there at once', rows())
        post(do='map', control=A + '.mute', channel=1, note=60); post(do='map', control='master.rack', channel=3, cc=20)
        ok = until(lambda: len(rows()) == 3); check(ok and rows() == listed(), 'three mappings: the list\'s rows are GET /midi, in its order', (rows(), listed()))
        if not ok: return
        w = words(); check(all(all(str(x) in w[m['control']] for x in (m['channel'], m['path'], m['what'])) and (f"CC {m['cc']}" if 'cc' in m else 'Note C3') in w[m['control']] for m in midi()['mappings']), 'a row says channel, note or CC, path and name', w)
        p = {m['control']: (m['path'], m['what']) for m in midi()['mappings']}
        check(p == {f: ('Music | Mixer', 'Volume'), mu: ('Music | Mixer', 'Mute'), mr: ('MASTER | Rack', 'In/Out')}, 'path and name as in Live', p)
        # the titles sort, a second click turns it round
        for t in ('channel', 'control', 'path', 'name'):
            click(button('midi-sort.' + t)); ok = until(lambda: midi()['sort'] == {'by': t, 'up': True}); one = listed(); same = until(lambda: rows() == one)
            click(button('midi-sort.' + t)); ok = ok and until(lambda: midi()['sort'] == {'by': t, 'up': False}); check(ok and same and listed() != one and until(lambda: rows() == listed()), 'title ' + t + ' sorts, a second click turns round', (one, listed()))
        check(post(do='sort', by='channel', up=True).get('ok') is True and listed()[-1] == mr, 'POST sort', listed())
        # a click on a row and Delete: exactly that one
        time.sleep(0.4); calm = picture(d + '/calm.png'); spot = button('midi-row.' + mu)
        pick(mu); check(until(lambda: chosen() == {mu}), 'a click chooses the row', chosen()); check(midi()['selected'] is None, 'and lets the control go: Delete means one thing', midi()['selected'])
        check('Delete' in midi()['status'], 'the line speaks of Delete', midi()['status'])
        time.sleep(0.4); shot = picture((shots or d) + '/list.png'); on, off = copper(shot, spot, 200, 14)[0], copper(calm, spot, 200, 14)[0]; check(on > 0.4 and off < 0.05, 'picture: the chosen row is copper, before not', (on, off))
        im, k, top = shot; line = im.crop((0, im.height - int(20 * k), im.width // 2, im.height - int(2 * k))).convert('L'); lit = sum(v > 120 for v in line.getdata()); check(lit > 200, 'picture: the line stands at the bottom', lit)
        send(0xB0, 99, 5); time.sleep(0.3); check(maps() == {f, mu, mr}, 'a turn while a row is chosen maps nothing', maps())
        call('/bench/key', {'code': 51}); check(until(lambda: maps() == {f, mr}) and until(lambda: set(rows()) == {f, mr}) and chosen() == set(), 'Delete removes exactly it', (maps(), rows()))
        # several rows
        post(do='map', control=A + '.mute', channel=1, note=60); post(do='map', control=B, channel=2, cc=5); until(lambda: len(rows()) == 4); o = rows()
        pick(o[0]); until(lambda: chosen() == {o[0]}); pick(o[2], cmd=True); check(until(lambda: chosen() == {o[0], o[2]}), 'Command adds a row', chosen())
        pick(o[0], cmd=True); check(until(lambda: chosen() == {o[2]}), 'and takes one away', chosen())
        pick(o[1]); until(lambda: chosen() == {o[1]}); pick(o[3], shift=True); check(until(lambda: chosen() == set(o[1:])), 'Shift chooses the rows between', chosen())
        time.sleep(0.4); picture((shots or d) + '/list_rows.png')
        click(button('midi-delete')); check(until(lambda: maps() == {o[0]}), 'the Delete button removes all chosen', maps())
        # a control is chosen again: the rows are let go, Delete unmaps the control
        post(do='rows', controls=[o[0]]); check(chosen() == {o[0]}, 'POST rows'); post(do='map', control=A, channel=1, cc=21); post(do='map', control=B, channel=2, cc=5)
        click(button('midi-map.' + f)); check(until(lambda: midi()['selected'] == f) and chosen() == set(), 'a click on a control lets the rows go', midi()['rows'])
        call('/bench/key', {'code': 51}); check(until(lambda: f not in maps()) and b in maps(), 'Delete on a chosen control as before', maps())
        had = midi(); bad = [post(do='rows'), post(do='rows', controls=['nobody']), post(do='rows', controls='x'), post(do='sort', by='x'), post(do='sort', by='path', up='x'), post(do='unmap'), post(do='unmap', controls=[b, 'nobody'])]
        check(all(r.get('ok') is False for r in bad) and midi()['mappings'] == had['mappings'] and midi()['rows'] == had['rows'] and midi()['sort'] == had['sort'], 'wrong calls are refused', bad)
        post(do='map', control=A, channel=1, cc=21); r = post(do='unmap', controls=[f, b]); check(r.get('ok') is True and not maps() & {f, b}, 'POST unmap of several', r)
        post(do='mode', on=False); check(until(lambda: not buttons('midi-row.')) and post(do='rows', controls=[]).get('ok') is False, 'map mode off: the list is gone')
        # a small window makes room for the list and goes back
        call('/bench/size', {'w': 640, 'h': 560}); time.sleep(0.5); was = width(); post(do='mode', on=True); check(until(lambda: width() > was + 100), 'a small window grows for the list', width())
        post(do='mode', on=False); check(until(lambda: abs(width() - was) < 1), 'and is as it was afterwards', (was, width()))
    finally:
        if src: src.stdin.close(); src.wait(5)
        bench.stop(); shutil.rmtree(d, ignore_errors=True)
main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
print('GREEN' if not fails else f'RED: {len(fails)} failed'); sys.exit(1 if fails else 0)
