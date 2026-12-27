#!/usr/bin/env python3
"""The same CTOS session here and on Mattis Lind's independent emulator.

    compare_emulator.py TAPES EMULATOR

TAPES is as for test_software.py. EMULATOR is `dp2200sim-headless`, built from a
copy of `dp2200sim` in the same repository and commit with three small changes:

    sed -i 's/buffer+n, *255/buffer+n, sizeof buffer-n/' dp2200_io_sim.cpp
    sed -i 's/fopen(fileName.c_str(), "r")/fopen(fileName.c_str(), "r+b")/' cassetteTape.cpp
    sed -i 's/openFile(0,path,true)/openFile(0,path,false)/' headless.cpp
    make dp2200sim-headless CPP='c++ -include cstring'

The first corrects buffer lengths in its log messages, which otherwise stop the
program; the others let it write to the tape in deck 1. Its processor, memory
and device behaviour is not touched.
"""
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from test_software import CTOS, ENTER, boot, check
from machine import Machine

COMMANDS = ['cat', 'nam asm,xyz', 'cat', 'foo', 'cat']


def text(lines):
    return '\n'.join(line.rstrip() for line in lines).rstrip()


def answered(screen, command):
    """READY has appeared after the last echo of the command."""
    return command.upper() in screen and 'READY' in screen[screen.rfind(command.upper()) if command else 0:]


def emulator(program, image, work):
    tape = work / 'emulator.tap'
    tape.write_bytes(image)
    with subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as p:
        def do(line):
            p.stdin.write(line + '\n')
            p.stdin.flush()
            reply = json.loads(p.stdout.readline())
            check(reply['ok'], f'emulator: {line}: {reply}')
            return reply

        def wait(command):
            for _ in range(400):
                if answered(text(do('run 20000')['screen'].splitlines()), command):
                    return text(do('run 60000')['screen'].splitlines())
            raise AssertionError(f'emulator: no READY after {command!r}')

        do('cpu 2200')
        do(f'load {tape}')
        screens = [wait('')]
        for command in COMMANDS:
            for key in [*command.encode(), ENTER]:
                do(f'key {key}')
                check(any(not do('run 20000')['keyboard_ready'] for _ in range(100)), 'emulator: key not taken')
            screens.append(wait(command))
        p.stdin.close()
        p.wait(10)
    return screens, tape.read_bytes()


def rtl(tapes, work):
    with Machine() as m:
        boot(m, tapes, CTOS, 'READY')
        m.seconds(.5)
        screens = [text(m.text())]
        for command in COMMANDS:
            m.type([*command, ENTER])
            for _ in range(200):
                m.seconds(.2)
                if answered(text(m.text()), command):
                    break
            else:
                raise AssertionError(f'no READY after {command!r}')
            m.seconds(.5)
            screens.append(text(m.text()))
        m(f'SAVE 1 {work / "rtl.tap"}')
    return screens, (work / 'rtl.tap').read_bytes()


def main():
    tapes, program = Path(sys.argv[1]), sys.argv[2]
    image = (tapes / CTOS).read_bytes()
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(2) as pool:
        ours = pool.submit(rtl, tapes, Path(d))
        theirs = pool.submit(emulator, program, image, Path(d))
        (screens, tape), (their_screens, their_tape) = ours.result(), theirs.result()
    for name, a, b in zip(['boot', *COMMANDS], screens, their_screens, strict=True):
        check(a == b, f'{name}: screens differ\n--- RTL\n{a}\n--- emulator\n{b}')
        print(f'ok   {name}: same screen')
    changed = [i for i, (a, b) in enumerate(zip(image, tape, strict=True)) if a != b]
    # The emulator ends the file after the record it rewrote; the rest is not compared.
    check(changed and tape[:len(their_tape)] == their_tape and max(changed) < len(their_tape), 'tapes differ')
    print(f'ok   tape: the same {len(changed)} bytes rewritten')
    print('Emulator comparison: OK')


if __name__ == '__main__':
    try:
        main()
    except AssertionError as e:
        sys.exit(f'FAIL {e}')
