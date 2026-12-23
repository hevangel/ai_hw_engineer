#!/usr/bin/env python3
"""Every documented instruction and random programs against tests/model.py.

After each instruction the exact P, all registers, the flags, the stack depth
and the time in memory words are compared; memory and stack after each program.

    test_instructions.py [--programs N] [--seed S]
"""
import argparse
import os
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
from machine import Machine                                    # noqa: E402
from model import Model, Undefined, M, MASK                    # noqa: E402

DEFINED = []
for _op in range(256):
    try:
        _m = Model(bytes([_op]) + bytes(8191))
        _m.depth = 1
        _m.step()
        DEFINED.append(_op)
    except Undefined:
        pass
HALTS = (0, 1, 0o377)
QUIET = [op for op in DEFINED if op not in HALTS and (op & 0o301 != 0o101)]     # no HALT, no I/O
FLOWING = [op for op in QUIET if op >> 6 or op & 3 != 3]
WORK = Path(__file__).resolve().parents[1] / 'work'


class Failure(Exception):
    pass


def load(m, name, image):
    path = WORK / f'{name}-{os.getpid()}.bin'
    path.write_bytes(bytes(image))
    m('POWER')
    m(f'LOAD 0 {path}')
    path.unlink()
    m('RUNKEY')                      # executes nothing: the image starts with a self-jump
    s = m('STEP 1')
    if s['p'] != 0:
        raise Failure(f'{name}: the starting loop left P = {s["p"]:o}')
    return s


def stack_of(m):
    """Return addresses, the one at index sp being the latest.

    The board stores the address of the CALL itself in the word before the
    pointer, and RETURN counts the three bytes.
    """
    raw = m('STACK')['stack']
    return [(raw[(i - 1) & 15] + 3) & MASK for i in range(16)]


def compare(m, name, image, steps, start, seen):
    """Run image from `start`, entered by patching the loop at 0."""
    s = load(m, name, image)
    m(f'POKE 1 {start & 255}')
    m(f'POKE 2 {start >> 8}')
    first = m('STEP 1')              # the patched jump
    if first['p'] not in (0, start):
        raise Failure(f'{name}: P = {first["p"]:o}')
    if first['p'] == 0:              # the old address bytes had already been read
        first = m('STEP 1')
    base = m('STATE')
    ref = Model(m.mem(0, 8192), start, base['mem_word'])
    ref.r = [base[k] for k in 'abcdehl']
    ref.flags, ref.sp = base['flags'], base['sp']
    ref.stack = stack_of(m)
    zero = None
    want = []
    for _ in range(steps):
        op = ref.mem[ref.p]
        seen.add(op)
        at = ref.p
        ref.step()
        want.append((at, op, ref.time, ref.state()))
    for i, got in enumerate(m(f'TRACE {steps}')['trace']):
        at, op, time, state = want[i]
        if zero is None:
            zero = got[0] - 40 * time
        words = round((got[0] - zero) / 40)
        if tuple(got[1:]) != state or words != time:
            raise Failure(f'{name}: instruction {i}, {op:03o} at {at:05o}: got P,A-L,flags,sp = {got[1:]} '
                          f'after {words} words, expected {list(state)} after {time}')
    if m.mem(0, 8192) != bytes(ref.mem):
        raise Failure(f'{name}: memory differs')
    # Words above the pointer are the machine's own scratch for P.
    got = stack_of(m)
    if any(got[(ref.sp - i) & 15] != ref.stack[(ref.sp - i) & 15] for i in range(ref.depth)):
        raise Failure(f'{name}: stack differs, sp={ref.sp}: {stack_of(m)} expected {ref.stack}')
    return s


def directed(m, rng, seen):
    """Each non-I/O instruction six times, with operands that move every flag."""
    count = 0
    values = [0, 1, 0x7f, 0x80, 0xff, 0x55, 0xaa, 0x0f, 0xfe]
    for block in range(12):
        image = bytearray(rng.randrange(256) for _ in range(8192))
        image[0:3] = (0o104, 0, 0)
        at, steps = 0o100, 0
        ops = QUIET[:]
        rng.shuffle(ops)
        target = 0o12000             # landing places for transfers
        for op in ops:
            code = bytearray()
            for reg in range(5):     # A-E from interesting values, HL at a data cell
                code += bytes([reg << 3 | 6, rng.choice(values)])
            code += bytes([0o056, 0o34 | rng.randrange(4) | rng.choice((0, 0x40, 0xe0)), 0o066, rng.randrange(256)])
            code += bytes([0o004, rng.choice(values)])          # sets the flags
            steps += 8
            x, z = op >> 6, op & 7
            if x == 0 and z in (3, 7):                          # returns need a call
                code += bytes([0o106, target & 255, target >> 8])
                image[target] = op
                image[target + 1] = 0o007                       # if the return was not taken
                target += 2
                steps += 2
                probe = None
            else:
                code += bytes([op])
                steps += 1
                probe = op
            jump = probe is not None and x == 1 and z in (0, 2, 4, 6)
            if jump:
                dest = target
                target += 4
                code += bytes([dest & 255, dest >> 8 | rng.choice((0, 0x20, 0xc0))])
                back = at + len(code)
                image[dest:dest + 3] = bytes([0o104, back & 255, back >> 8])
            elif probe is not None and x == 0 and z in (4, 6):
                code += bytes([rng.choice(values)])
            image[at:at + len(code)] = code
            at += len(code)
            count += 1
        if at >= 0o12000 or target >= 0o16000:
            raise Failure('directed program too long')
        # Transfers add or save instructions; the model follows either way.
        compare(m, f'directed{block}', image, steps - 40, 0o100, seen)
    return count


def halts(m, seen):
    """HALT stops with P past it, and RUN goes on from there."""
    for op in HALTS:
        image = bytearray(8192)
        image[0:3] = (0o104, 0, 0)
        image[0o200:0o206] = (0o006, 0x5a, op, 0o016, 0xa5, op)
        load(m, f'halt{op}', image)
        m('POKE 1 128')
        s = m('RUN 100000')
        if (s['running_light'], s['p'], s['a'], s['b']) != (0, 0o203, 0x5a, 0):
            raise Failure(f'HALT {op:03o}: {s}')
        m('RUNKEY')                  # starts as the key is released
        s = m('RUN 100000')
        if (s['running_light'], s['p'], s['b']) != (0, 0o206, 0xa5):
            raise Failure(f'RUN after HALT {op:03o}: {s}')
        seen.add(op)


def randoms(m, rng, count, seen):
    steps = 600
    for n in range(count):
        # Few returns, or most programs would soon empty the stack.
        image = bytearray(rng.choice(QUIET if rng.random() < 0.2 else FLOWING) for _ in range(8192))
        image[0:3] = (0o104, 0, 0)
        # Stop before an instruction that is undefined, a halt or I/O.
        start = rng.randrange(0o100, 8000)
        probe, limit = Model(image, start), 0
        probe.mem[1:3] = (start & 255, start >> 8)
        while limit < steps and probe.mem[probe.p] in QUIET:
            try:
                probe.step()
            except Undefined:            # RETURN with nothing on the stack
                break
            limit += 1
        if limit:
            compare(m, f'random{n}', image, limit, start, seen)
            yield limit


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--programs', type=int, default=60)
    parser.add_argument('--seed', type=int, default=1)
    args = parser.parse_args()
    WORK.mkdir(exist_ok=True)
    rng, seen = random.Random(args.seed), set()
    with Machine() as m:
        cases = directed(m, rng, seen)
        halts(m, seen)
        total = sum(randoms(m, rng, args.programs, seen))
    missing = [f'{op:03o}' for op in DEFINED if op not in seen and op & 0o301 != 0o101]
    if missing:
        raise Failure('not executed: ' + ' '.join(missing))
    print(f'Instructions: {len(seen)} codes, {cases} directed cases, {total} random instructions; '
          'P, registers, flags, stack, memory and word timing agree with the manual')


if __name__ == '__main__':
    try:
        main()
    except Failure as e:
        sys.exit(f'FAIL: {e}')
