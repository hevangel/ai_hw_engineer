#!/usr/bin/env python3
"""Datapoint 2200 Version I and Intel 8008, code by code, from the same state.

The 8008 side is this repository's 8008 RTL (design/intel_mcs8/intel_8008). The
2200 side is tests/model.py, which test_instructions.py holds equal to the 2200
RTL. Prints the table of report/datapoint_vs_8008.md.
"""
import random
import subprocess
import sys
from collections import defaultdict
from pathlib import Path

from model import CARRY, PARITY, SIGN, ZERO, Model, Undefined

ROOT = Path(__file__).resolve().parents[1]
CHIP = ROOT.parents[1] / 'design/intel_mcs8/intel_8008/src/intel_8008.sv'
TRIALS = 200


def documented_8008(op):
    """The codes the MCS-8 manual (November 1973) defines."""
    x, y, z = op >> 6, op >> 3 & 7, op & 7
    if x == 0:
        return not (z in (0, 1) and y == 7) and not (z == 2 and y > 3)
    return True


def main():
    obj = ROOT / 'work/compare8008'
    obj.mkdir(parents=True, exist_ok=True)
    env = '[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh; '
    build = (f'{env} verilator --cc --exe --build -O3 --public-flat-rw -Wno-fatal --top-module intel_8008 '
             f'-Mdir {obj} {CHIP} {ROOT}/tests/step_8008.cpp -o step8008')
    done = subprocess.run(['sh', '-c', build], capture_output=True, text=True)
    if done.returncode:
        sys.exit(done.stdout + done.stderr)
    chip = subprocess.Popen([obj / 'step8008'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)
    rng = random.Random(8008)
    groups, times = defaultdict(list), {}
    for op in range(256):
        kinds, t22, t80 = set(), set(), set()
        for _ in range(TRIALS):
            regs = [rng.randrange(256) for _ in range(7)]
            pc, back = 0o1000 + rng.randrange(64), 0o4000 + rng.randrange(1024)
            regs[5] = 0o30                                # HL away from the code
            flags = rng.randrange(16)
            b2, b3, mem, io = rng.randrange(256), rng.randrange(0o20, 0o40), rng.randrange(256), rng.randrange(256)
            m = Model(bytes(8192), pc, pc & 63)
            m.mem[pc:pc + 3] = bytes((op, b2, b3))
            hl = regs[5] << 8 | regs[6]
            m.mem[hl] = mem
            m.r, m.flags = list(regs), flags
            m.sp, m.depth, m.stack[1] = 1, 1, back
            m.input = lambda v=io: v
            try:
                m.step()
            except Undefined:
                new22 = None
            else:
                new22 = [*m.r, m.flags, m.p, int(m.depth == 2), int(m.depth == 0), int(m.halted), m.mem[hl]]
                m.word(m.p)                               # the wait for the next fetch belongs to this one
                t22.add(m.time - 1)
            chip.stdin.write(' '.join(map(str, [*regs, flags, pc, back, op, b2, b3, mem, io])) + '\n')
            out = list(map(int, chip.stdout.readline().split()))
            new80 = out[:12] + [out[13] if out[12] else mem]
            t80.add(out[14])
            if new22 is None:
                kinds.add('only' if documented_8008(op) else 'neither')
            elif not documented_8008(op):
                kinds.add('2200 only')
            elif new22 == new80:
                kinds.add('same')
            else:
                where = {i for i in range(13) if new22[i] != new80[i]}
                diff = new22[7] ^ new80[7]
                if where == {7} and diff == PARITY:
                    kinds.add('parity')
                else:
                    kinds.add('different')
        if 'different' in kinds:
            verdict = 'different operation'
        elif 'parity' in kinds:
            verdict = 'same but for the parity flag'
        elif 'only' in kinds:
            verdict = '8008 only'
        elif '2200 only' in kinds:
            verdict = '2200 only'
        elif 'neither' in kinds:
            verdict = 'undocumented in both'
        else:
            verdict = 'identical'
        groups[verdict].append(op)
        times[op] = (t22, t80)
    chip.stdin.close()
    print('| Result | Codes | Octal |\n|---|---|---|')
    for verdict, ops in sorted(groups.items(), key=lambda g: -len(g[1])):
        print(f'| {verdict} | {len(ops)} | {" ".join(f"{o:03o}" for o in ops)} |')
    print('\n| Instruction | Code | 2200, µs | 8008 at 500 kHz, µs |\n|---|---|---|---|')

    def span(values, unit):
        low, high = (f'{v * unit:.0f}' for v in (min(values), max(values)))
        return low if low == high else f'{low}–{high}'
    for name, op in [('load register', 0o301), ('add register', 0o201), ('load immediate', 0o006),
                     ('load from memory', 0o307), ('store', 0o370), ('jump', 0o104), ('call', 0o106),
                     ('return', 0o007), ('conditional jump', 0o110)]:
        print(f'| {name} | {op:03o} | {span(times[op][0], 40 / 4.92)} | {span(times[op][1], 4)} |')
    assert (CARRY, ZERO, SIGN) == (1, 2, 4)


if __name__ == '__main__':
    main()
