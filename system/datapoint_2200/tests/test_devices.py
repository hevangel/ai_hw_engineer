#!/usr/bin/env python3
"""Display, keyboard, speaker, cassette and restart tests through 2200 programs.

Expected values come from the 1971 Programmer's Manual, chapter 4, and the
1970-73 drawings listed in spec/spec.md. `test_devices.py NAME...` runs some.
"""
import itertools
import os
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'scripts'))
from machine import HZ, Machine                                # noqa: E402

WORK = ROOT / 'work'
SERIAL = itertools.count()
ADR, STATUS, DATA, WRITE, COM1, COM2, COM3 = 0o121, 0o123, 0o125, 0o127, 0o131, 0o133, 0o135
BEEP, CLICK, DECK1, DECK2, RBK, WBK, BSP, SF, SB, REWND, TSTOP = 0o151, 0o153, 0o155, 0o157, 0o161, 0o163, 0o167, 0o171, 0o173, 0o175, 0o177
INPUT, HALT, CRT, TAPE = 0o101, 0, 0o341, 0o360


def check(ok, what):
    if not ok:
        raise AssertionError(what)


class Asm:
    """Just enough of an assembler for the tests: bytes, labels, waits."""

    def __init__(self, org=0o100):
        self.org, self.code, self.labels, self.fix = org, bytearray(), {}, []

    def __call__(self, *items):
        for i in items:
            if isinstance(i, str):
                self.fix.append((len(self.code), i))
                self.code += b'\0\0'
            else:
                self.code.append(i)
        return self

    def at(self, name):
        self.labels[name] = self.org + len(self.code)
        return self

    def la(self, v):
        return self(0o006, v)

    def ex(self, code, a=None):
        if a is not None:
            self.la(a)
        return self(code)

    def device(self, address):
        return self.ex(ADR, address)

    def wait(self, mask, value=None):
        """Spin until (status & mask) == value; value defaults to mask."""
        here = self.org + len(self.code)
        self(INPUT, 0o044, mask, 0o074, mask if value is None else value)
        return self(0o110, here & 255, here >> 8)           # JFZ

    def crt(self, com, a):
        self.device(CRT).wait(1)
        return self.ex(com, a)

    def store(self, address):
        """A to memory; H and L are used."""
        return self(0o056, address >> 8, 0o066, address & 255, 0o370)

    def image(self):
        for at, name in self.fix:
            v = self.labels[name]
            self.code[at:at + 2] = bytes([v & 255, v >> 8])
        mem = bytearray(8192)
        mem[0:3] = (0o104, self.org & 255, self.org >> 8)
        mem[self.org:self.org + len(self.code)] = self.code
        return mem


def start(m, asm, extra=()):
    image = asm.image() if isinstance(asm, Asm) else asm
    for address, data in extra:
        image[address:address + len(data)] = data
    path = WORK / f'dev-{os.getpid()}-{id(m)}.bin'
    path.write_bytes(bytes(image))
    m('POWER')
    m(f'LOAD 0 {path}')
    path.unlink()
    m('RUNKEY')


def finish(m, seconds=2):
    s = m(f'HALTED {int(seconds * HZ)}')
    check(s['halt_light'], f'the program did not finish; P = {s["p"]:o}')
    return s


def put(a, x, y, text):
    a.crt(COM2, x).crt(COM3, y)
    for i, ch in enumerate(text):
        a.crt(COM2, x + i)
        a.wait(1).ex(WRITE, ord(ch))
    return a


# ---- display ----------------------------------------------------------------
def display_write(m):
    a = Asm()
    for x, y, text in ((0, 0, 'TOP'), (77, 0, 'END'), (0, 11, 'LOW'), (77, 11, 'fin'), (30, 5, '~{|}@')):
        put(a, x, y, text)
    start(m, a.wait(1)(HALT))
    finish(m)
    m.seconds(0.04)
    t = m.text()
    check(t[0] == 'TOP' + ' ' * 74 + 'END' and t[11] == 'LOW' + ' ' * 74 + 'fin', t)
    check(t[5] == ' ' * 30 + '~{|}@' and not any(t[1:5] + t[6:11]), t)


def display_pixels(m):
    """The dots that reach the tube form the character of the generator."""
    start(m, put(Asm(), 3, 2, 'H').wait(1)(HALT))
    finish(m)
    m.seconds(0.04)
    dots = bytes.fromhex(m('FRAME')['dots'])
    cell = (2 * 80 + 3) * 5
    check(dots[cell:cell + 5] == bytes([0x7f, 8, 8, 8, 0x7f]), dots[cell:cell + 5].hex())
    check(not any(dots[:cell]) and not any(dots[cell + 5:]), 'dots elsewhere')


def filled(a):
    """Fill the screen: line y holds chr(65 + y)."""
    a(0o046, 0, 0o036, 65)                                    # E = line, D = character
    a.at('line').device(CRT).wait(1)(0o304, COM3, 0o026, 0)   # A = E, C = column
    a.at('col').wait(1)(0o302, COM2).wait(1)(0o303, WRITE)
    a(0o302, 0o004, 1, 0o320, 0o074, 80, 0o110, 'col')
    a(0o303, 0o004, 1, 0o330, 0o304, 0o004, 1, 0o340, 0o074, 12, 0o110, 'line')
    return a.wait(1)


def screen_with(m, *tail):
    a = filled(Asm())
    for com, v in tail:
        a.crt(com, v)
    start(m, a.wait(1)(HALT))
    finish(m, 22)
    m.seconds(0.04)
    return m.text()


FULL = [chr(65 + y) * 80 for y in range(12)]


def display_erase_line(m):
    t = screen_with(m, (COM2, 10), (COM3, 4), (COM1, 0x12))
    check(t[4] == 'E' * 10 and t[:4] + t[5:] == FULL[:4] + FULL[5:], t)


def display_erase_frame(m):
    t = screen_with(m, (COM2, 79), (COM3, 3), (COM1, 0x14))
    check(t == FULL[:3] + ['D' * 79] + [''] * 8, t)


def display_roll(m):
    t = screen_with(m, (COM1, 0x18), (COM1, 0x18))
    check(t == FULL[2:] + ['', ''], t)


def display_rate(m):
    """One character per frame when each write waits for the beam (60/s)."""
    a = Asm().crt(COM2, 5).crt(COM3, 3)
    a(0o016, 60).at('l').wait(1).ex(WRITE, 65)(0o301, 0o024, 1, 0o310, 0o110, 'l').wait(1)(HALT)
    start(m, a)
    s0 = m('STATE')
    s = finish(m, 3)
    took = (s['cycles'] - s0['cycles']) / HZ
    check(0.95 < took < 1.05, f'60 writes took {took:.3f} s')


def display_line_time(m):
    """96 character times of 13.15 us a line: the beam's time from line 0 to line 11."""
    a = Asm().crt(COM2, 3).crt(COM3, 0).crt(WRITE, 65).crt(COM3, 11).ex(WRITE, 66).wait(1)(HALT)
    start(m, a)
    seen = {}
    for _ in range(2000):
        m('RUN 200')
        dots = bytes.fromhex(m('FRAME')['dots'])
        for line in (0, 11):
            at = (line * 80 + 3) * 5
            if line not in seen and any(dots[at:at + 5]):
                seen[line] = m('STATE')['cycles'] / HZ
        if len(seen) == 2:
            break
    took = 1000 * (seen[11] - seen[0])
    check(13.82 < took < 13.96, f'11 lines took {took:.3f} ms, not 13.89')


def display_lights_cursor(m):
    a = Asm().crt(COM2, 7).crt(COM3, 1).crt(COM1, 0x70)(0o104, 'x').at('x')
    a.labels['x'] = a.org + len(a.code)
    a(0o104, 'x')
    start(m, a)
    s = m.seconds(0.05)
    check((s['keyboard_light'], s['display_light'], s['cursor']) == (1, 1, [7, 1, 1]), s)
    cell, seen = (80 + 7) * 5, []
    for _ in range(40):
        m.seconds(0.02)
        seen.append(bytes.fromhex(m('FRAME')['dots'])[cell:cell + 5])
    check(set(seen) == {b'\x7f' * 5, bytes(5)}, 'the cursor is a block alternating with the character')
    edges = sum(x != y for x, y in zip(seen, seen[1:]))
    check(10 <= edges <= 14, f'{edges} changes in 0.8 s; 7.5 Hz gives 12')
    m('STOPKEY')
    m.seconds(0.04)
    seen = []
    for _ in range(10):
        m.seconds(0.02)
        seen.append(bytes.fromhex(m('FRAME')['dots'])[cell:cell + 5])
    check(set(seen) == {bytes(5)}, 'no cursor while halted')


# ---- keyboard and speaker ----------------------------------------------------
def keyboard(m):
    a = Asm().device(CRT)(INPUT).store(0o4000)
    for i in range(3):
        a.wait(2).ex(DATA)(INPUT).store(0o4001 + i).ex(STATUS)(INPUT).store(0o4010 + i)
    a.wait(4).wait(8)(HALT)
    start(m, a)
    m.seconds(0.01)
    for k in (0x41, 0o15, 0o177):
        m(f'KEY {k}')
        m.seconds(0.01)
    check(m('STATE')['running_light'] == 1, 'waits for the KEYBOARD switch')
    m('HOLD 1 0')
    m.seconds(0.01)
    m('HOLD 0 1')
    finish(m, 0.1)
    mem = m.mem(0o4000, 16)
    check(mem[0] & 0xfe == 0 and mem[1:4] == bytes([0x41, 0o15, 0o177]), mem.hex())
    check(all(v & 2 == 0 for v in mem[8:11]), 'taking the character clears ready')


def speaker(m):
    start(m, Asm()(BEEP, HALT))
    s0 = finish(m)
    s = m.seconds(0.2)
    check(len(s0['beeps']) + len(s['beeps']) == 1, s['beeps'])


# ---- cassette ----------------------------------------------------------------
def write_block(a, count, name):
    """Write `count` bytes from 04000 as one record on the selected deck."""
    a.device(TAPE)(WBK, 0o056, 8, 0o066, 0)
    a.at(name).wait(8)(0o307, WRITE, 0o306, 0o004, 1, 0o360, 0o074, count & 255, 0o110, name)
    return a.wait(1)


def read_block(a, dest, name):
    a.device(TAPE)(RBK, 0o056, dest >> 8, 0o066, 0)
    a.at(name)(INPUT, 0o320, 0o044, 0x10, 0o110, name + 'e')          # gap: done
    a(0o302, 0o044, 4, 0o150, name)                                   # no character
    a(DATA, INPUT, 0o370, STATUS, 0o306, 0o004, 1, 0o360, 0o104, name)
    return a.at(name + 'e').wait(1)


DATA1 = bytes((i * 73 + 5) & 255 for i in range(256))


def cassette_write_read(m):
    """Two records out, back over both, in again; then the saved image."""
    m('BLANK 2 0 0')
    a = Asm()(DECK2)
    write_block(a, 100, 'w1')
    write_block(a, 256, 'w2')
    a(REWND).wait(1)
    read_block(a, 0o5000, 'r1')
    read_block(a, 0o6000, 'r2')
    start(m, a(0o306).store(0o7000)(HALT), [(0o4000, DATA1)])
    s = finish(m, 12)
    check(m.mem(0o5000, 100) == DATA1[:100], 'first record')
    check(m.mem(0o6000, 256) == DATA1, 'second record')
    check(m.mem(0o5144, 4) == bytes(4), 'the first record ends after 100')
    path = WORK / f'saved-{os.getpid()}.tap'
    check(m(f'SAVE 2 {path}')['records'] == 2, 'two records in the image')
    image = path.read_bytes()
    path.unlink()
    n = (100).to_bytes(4, 'little')
    check(image[:108] == n + DATA1[:100] + n and len(image) == 108 + 264, 'image contents')
    check(s['decks'][0]['loaded'] == 0, 'deck 1 is empty')


def tape_file(name, records):
    path = WORK / f'{name}-{os.getpid()}-{next(SERIAL)}.tap'
    path.write_bytes(b''.join(len(r).to_bytes(4, 'little') + r + len(r).to_bytes(4, 'little') for r in records))
    return path


def cassette_write_after_rewind(m):
    """As the 1971 operating system does to make a tape: rewind, wait, write."""
    m('BLANK 2 0 0')
    a = Asm()(DECK2).device(TAPE)(REWND).wait(1)
    write_block(a, 50, 'w')
    a(REWND).wait(1)
    read_block(a, 0o5000, 'r')
    start(m, a(HALT), [(0o4000, DATA1)])
    finish(m, 8)
    check(m.mem(0o5000, 51) == DATA1[:50] + b'\0', 'the record comes back')


def cassette_rate_reverse(m):
    """349 characters a second; reverse reading gives bit-reversed bytes in reverse order."""
    path = tape_file('rate', [DATA1])
    m(f'TAPE 1 1 0 {path}')
    path.unlink()
    a = Asm()(DECK1)
    read_block(a, 0o4000, 'r')
    a.device(TAPE)(BSP, 0o056, 0o5000 >> 8, 0o066, 0)
    a.at('b')(INPUT, 0o320, 0o044, 0x10, 0o110, 'be', 0o302, 0o044, 4, 0o150, 'b')
    a(DATA, INPUT, 0o370, STATUS, 0o306, 0o004, 1, 0o360, 0o104, 'b').at('be').wait(1)(HALT)
    start(m, a)
    times = []
    for n in (1, 101):
        while m.mem(0o4000, 256)[n - 1] != DATA1[n - 1]:
            m('RUN 2000')
        times.append(m('STATE')['cycles'] / HZ)
    rate = 100 / (times[1] - times[0])
    check(347 < rate < 351, f'{rate:.1f} characters a second')
    finish(m, 6)
    check(m.mem(0o4000, 256) == DATA1, 'forward')
    want = bytes(int(f'{b:08b}'[::-1], 2) for b in reversed(DATA1))
    check(m.mem(0o5000, 256) == want, 'reverse')


def cassette_status(m):
    """No cassette, write protection, clear leader after rewind."""
    a = Asm()(DECK1).device(TAPE)(INPUT).store(0o4000)(HALT)
    start(m, a)
    finish(m)
    check(m.mem(0o4000, 1)[0] & 0o101 == 0, 'empty deck: not ready, not in place')
    m('BLANK 1 1 0')
    # The select holds TAPE MOTION for about 100 ms, so DECK READY is false at first.
    a = Asm()(DECK1).device(TAPE)(INPUT).store(0o4003).wait(1)(INPUT).store(0o4000)(WBK)(INPUT).store(0o4001)(REWND).wait(1)(INPUT).store(0o4002)(HALT)
    start(m, a)
    finish(m)
    v = m.mem(0o4000, 4)
    check(v[3] & 0o103 == 0o100, 'in place, not ready just after the select')
    check(v[0] & 0o103 == 0o101, 'in place and ready')
    check(v[1] & 8 == 0, 'WBK does nothing on a protected cassette')
    check(v[2] & 3 == 3, 'ready, and end of tape, on the clear leader after a rewind')


def cassette_slew_stop(m):
    """SF runs over gaps until TSTOP; HALT also stops the tape."""
    path = tape_file('slew', [DATA1[:20]] * 6)
    m(f'TAPE 1 1 0 {path}')
    path.unlink()
    a = Asm()(DECK1).device(TAPE)(SF, 0o016, 3)
    a.at('g').wait(0x10, 0).wait(0x10)(0o301, 0o024, 1, 0o310, 0o110, 'g')
    start(m, a(TSTOP).wait(1)(INPUT).store(0o4000)(SF, HALT))
    s = finish(m, 6)
    at = s['decks'][0]['position']
    s = m.seconds(0.3)
    check(3136 + 3 * 1300 < at < 3136 + 1100 + 3 * 1600, f'stopped at {at}')
    check(s['tape']['moving'] == 0 and s['decks'][0]['position'] - at < 700, 'HALT stops the tape')


# ---- restart -------------------------------------------------------------------
def restart(m, how='RESTART'):
    """The first record goes to memory from 0 and runs; memory after it is kept."""
    boot = bytes([0o006, 0x33, 0o016, 0x44, 0o000]) + DATA1[:123]
    path = tape_file('boot', [boot, b'\xff' * 50])
    if how == 'auto':
        start(m, Asm().at('x')(0o104, 'x'))
        m.seconds(0.01)
        m(f'TAPE 1 0 1 {path}')
        m('STOPKEY')
        # The boot program halts, so it would restart again and again.
        for _ in range(60):
            s = m.seconds(0.05)
            if s['a'] == 0x33:
                break
        m('EJECT 1')
    else:
        m(f'TAPE 1 0 0 {path}')
        m('POKE 128 99')
        m('RESTART')
        for _ in range(60):
            s = m.seconds(0.05)
            if s['a'] == 0x33 and s['halt_light']:
                break
        check(m.mem(0, 129) == boot + bytes([99]), 'the record is in memory, and nothing after it changed')
        check(s['p'] == 5, f'P = {s["p"]:o}')
    path.unlink()
    check((s['a'], s['b']) == (0x33, 0x44), s)


def restart_auto(m):
    restart(m, 'auto')


TESTS = [display_write, display_pixels, display_erase_line, display_erase_frame, display_roll, display_rate,
         display_line_time, display_lights_cursor, keyboard, speaker, cassette_write_read, cassette_write_after_rewind, cassette_rate_reverse, cassette_status,
         cassette_slew_stop, restart, restart_auto]


def run(test):
    try:
        with Machine() as m:
            test(m)
        return test.__name__, None
    except (AssertionError, RuntimeError, OSError, subprocess.SubprocessError) as e:
        return test.__name__, str(e) or type(e).__name__


def main():
    WORK.mkdir(exist_ok=True)
    chosen = [t for t in TESTS if not sys.argv[1:] or t.__name__ in sys.argv[1:]]
    with ThreadPoolExecutor(int(os.environ.get('JOBS', os.cpu_count() or 1))) as pool:
        results = list(pool.map(run, chosen))
    for name, error in results:
        print(f'{"FAIL" if error else "ok  "} {name}{": " + error if error else ""}')
    bad = sum(e is not None for _, e in results)
    print(f'Devices: {len(results) - bad} of {len(results)} tests pass')
    sys.exit(bool(bad) or not results)


if __name__ == '__main__':
    main()
