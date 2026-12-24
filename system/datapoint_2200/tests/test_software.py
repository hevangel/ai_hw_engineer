#!/usr/bin/env python3
"""Original Datapoint software, booted from cassette by the RESTART hardware.

    test_software.py TAPES [names]

TAPES is the `tapes` directory of https://github.com/MattisLind/dp2200 (commit
557786db). The images are not part of this repository; each is checked against
the SHA-256 below before it is mounted.
"""
import hashlib
import os
import re
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from machine import Machine                                               # noqa: E402

D = 'diagnostics/'
CTOS = D + 'CTOS_V3.2_GEDIT_V2.7_LISTER_V2.3_COPY_V1.9_ASM_V4.6.tap'
SHA = {
    CTOS:
        'e878a2489f4a225ce5419e0e3ed94a702600b718698b11f601ae1cf74301503a',
    'Datapoint_Data_Kassette_0000417/Datapoint_Data_Kassette_0000417_Side_B_CTOS_3_2.tap':
        'f539c82f332b2c39b98f118ee927e2c6986cef2b3a990a766c305d74d9fddebd',
    'bitsavers/tstpro1.1.tap':
        '082cab64ebe752c4c1da4d6eccb1ff9af172de1b94013edc69d29c9bc20d6bcd',
    D + 'TAPTIM_V1.5.tap':
        'd2e71cba08d5c8eb48186377b8ee8047e0fcf1cdfcc5718ea9b459d8e4ba9d48',
    D + 'TSTKEY.tap':
        '08d69a777ce00eab949385a404c9e330aa3037da4834f5612bd3205b90c7e4b9',
    D + 'TSTDIS.tap':
        'cda78794191b2a908c8f527d1ed67320abe4f77a3049a3a88f8423b40f63bf0f',
    D + 'DIAG2200_V1.1.tap':
        '82b1424d671d3cdca63d01be5819640dffb048266b66543a3156f0e308cea577',
}
ENTER = 13


def check(ok, what):
    if not ok:
        raise AssertionError(what)


def boot(m, tapes, name, prompt, seconds=45):
    path = tapes / name
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    check(digest == SHA[name], f'{name} is not the image this test was written for ({digest})')
    m.tape(1, path)
    m('RESTART')
    check(m.wait_for(prompt, seconds), f'{name}: no {prompt!r}\n{m.screen()}')


def command(m, line, seconds):
    """Type a command and wait for one more READY than the screen shows now."""
    m('EJECT 2')
    m.type([*line, ENTER])
    for _ in range(int(seconds * 5)):
        m.seconds(0.2)
        after = m.screen().split(line.upper())[-1]
        if 'READY' in after:
            return after
    raise AssertionError(f'{line}: no answer\n{m.screen()}')


def ctos(m, tapes):
    """CTOS 3.2: catalogue, rename a program on tape, boot the rewritten tape."""
    boot(m, tapes, CTOS, 'READY')
    m.seconds(0.5)
    before = command(m, 'cat', 15).split()[:4]
    check(before == ['LISTER', 'COPY', 'GEDIT', 'ASM'], f'catalogue {before}')
    command(m, 'nam asm,xyz', 20)
    with tempfile.NamedTemporaryFile(suffix='.tap') as file:
        m(f'SAVE 1 {file.name}')
        m('POWER')
        m.tape(1, file.name)
        m('RESTART')
        m.seconds(5)                     # the old picture stays until CTOS clears it
        check('READY' not in m.screen(), 'the screen was not cleared')
        check(m.wait_for('READY', 45), 'the rewritten tape does not boot')
        m.seconds(0.5)
        after = command(m, 'cat', 15).split()[:4]
        old = (tapes / CTOS).read_bytes()
        new = Path(file.name).read_bytes()
    check(after == ['LISTER', 'COPY', 'GEDIT', 'XYZ'], f'catalogue after the rename {after}')
    changed = sum(a != b for a, b in zip(old, new))
    check(len(old) == len(new) and 0 < changed <= 8, f'{changed} bytes of the tape changed')
    return f'catalogue {" ".join(before)}; ASM renamed on tape ({changed} bytes), rebooted from it'


def ctos_side_b(m, tapes):
    """A second, independently recorded CTOS 3.2 tape."""
    boot(m, tapes, 'Datapoint_Data_Kassette_0000417/Datapoint_Data_Kassette_0000417_Side_B_CTOS_3_2.tap', 'READY')
    m.seconds(0.5)
    return 'catalogue ' + ' '.join(command(m, 'cat', 15).split()[:-1])


def tstpro(m, tapes):
    """TSTPRO 1.1, Datapoint's own processor test."""
    boot(m, tapes, 'bitsavers/tstpro1.1.tap', 'TEST COMPLETED', 90)
    return 'TEST COMPLETED'


def taptim(m, tapes):
    """TAPTIM 1.5 measures the cassette delays against Datapoint's tolerances."""
    boot(m, tapes, D + 'TAPTIM_V1.5.tap', 'READY PRESS ENTER')
    m.seconds(0.5)
    m('BLANK 1 0 0')
    m('BLANK 2 0 0')
    m.type([ENTER])
    check(m.wait_for('NEXT TEST?', 30), m.screen())
    m.seconds(1)
    first = m.screen().splitlines()[0]
    check('2200 VERSION: 1, TAPE SPEED: 7.5 IPS' in first, first)
    m.type([*'t1', ENTER])
    check(m.wait_for('PASS: 002', 40), m.screen())
    m.seconds(1)
    rows = re.findall(r'^[^|]*\| ([A-Z -]+?)\s+(\d{3})\s+(\d{3})\s+(\d{3}) *(\S*)$', m.screen(), re.M)
    check(len(rows) == 7, m.screen())
    for name, nominal, limit, measured, errors in rows:
        check(not errors and abs(int(measured) - int(nominal)) <= int(limit), m.screen())
    return 'ms: ' + ', '.join(f'{n.lower()} {int(v)} ({int(nom)}±{int(tol)})' for n, nom, tol, v, _ in rows)


def tstkey(m, tapes):
    """TSTKEY: type one line as asked."""
    boot(m, tapes, D + 'TSTKEY.tap', 'KEYBOARD?')
    m.seconds(0.5)
    m.type('old')                        # taken without ENTER
    check(m.wait_for('ready to begin', 10), m.screen())
    m.seconds(0.5)
    m.type([ENTER])
    check(m.wait_for('1234567890-_[', 5), m.screen())   # keys typed while it prints are lost
    m.seconds(0.5)
    m.type('1234567890')
    check(m.screen().splitlines()[-1] == '1234567890', m.screen())
    return 'asks for the top row and echoes it'


def tstdis(m, tapes):
    """TSTDIS: all three sections, the DISPLAY key leading from one to the next."""
    boot(m, tapes, D + 'TSTDIS.tap', 'begin the test')
    m.seconds(0.5)
    ascii_set = ''.join(map(chr, range(0o40, 0o177)))
    wanted = [lambda t, s: ascii_set in ''.join(t),                          # section 1
              lambda t, s: t[1].startswith('@?' * 40),                       # section 2
              lambda t, s: t[:2] == [ascii_set[:80]] * 2,                    # section 3 begins
              lambda t, s: t[0] == 'ERASE END OF LINE' and t[1] == ascii_set[:80],
              lambda t, s: 'CURSOR OFF' in t,
              lambda t, s: t[4:6] == ['KEYBOARD LIGHT ON', 'DISPLAY LIGHT ON'] and s['display_light']]
    for n, good in enumerate(wanted):
        for _ in range(6):               # it looks at the key only between lines
            before = m.screen()[:200]
            m('HOLD 0 1')
            for _ in range(40):
                m.seconds(0.1)
                if m.screen()[:200] != before:
                    break
            m('HOLD 0 0')
            for _ in range(20):          # 60 characters a second: two lines take 2.7 s
                m.seconds(0.2)
                seen = [line.rstrip() for line in m.text()]
                if good(seen, m('STATE')):
                    break
            else:
                continue
            break
        else:
            raise AssertionError(f'step {n + 1} not reached\n{m.screen()}')
    return 'character set, @? pattern, erase, cursor and lights'


def diag(m, tapes):
    """DIAG2200 1.1: the diagnostic menu."""
    boot(m, tapes, D + 'DIAG2200_V1.1.tap', 'LOAD FILE NUMBER?')
    return 'menu'


TESTS = [taptim, tstpro, ctos, ctos_side_b, tstkey, tstdis, diag]


def run(item):
    test, tapes = item
    with Machine() as m:
        try:
            return test, True, test(m, tapes)
        except (AssertionError, RuntimeError) as error:
            return test, False, str(error)


def main():
    tapes = Path(sys.argv[1]).resolve()
    chosen = [t for t in TESTS if t.__name__ in sys.argv[2:] or len(sys.argv) < 3]
    failed = 0
    with ThreadPoolExecutor(int(os.environ.get('JOBS', os.cpu_count() or 1))) as pool:
        for test, ok, note in pool.map(run, [(t, tapes) for t in chosen]):
            failed += not ok
            print(f'{"ok  " if ok else "FAIL"} {test.__name__}: {note}', flush=True)
    print(f'Original software: {len(chosen) - failed} of {len(chosen)} runs pass')
    sys.exit(failed != 0)


if __name__ == '__main__':
    main()
