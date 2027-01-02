#!/usr/bin/env bash
# Clocks per instruction address of a C program of tb/bench: prof.sh SORT [least clocks to show]
# Needs work/core/lockstep and work/bench from run_core.sh. Columns: clocks, times retired, mispredicted.
set -euo pipefail
cd "$(dirname "$0")/.."
work/core/lockstep -free -prof "work/bench/$1.bin" > "work/prof_$1.txt"
objdump -d --no-show-raw-insn "work/bench/$1.elf" | python3 -c "
import sys
p = {l.split()[0].lstrip('0'): l.split()[1:] for l in open('work/prof_$1.txt') if len(l.split()) == 4}
for l in sys.stdin:
    a = l.split(':')[0].strip()
    if a in p and int(p[a][0]) >= ${2:-0}: print('%8s %7s %6s' % tuple(p[a]), l.rstrip())"
