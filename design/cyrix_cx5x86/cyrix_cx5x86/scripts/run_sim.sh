#!/usr/bin/env bash
# Simulate the 5x86: directed checks, then the cache and native-CPU comparisons.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."
. design/cyrix_cx5x86/cyrix_cx5x86/scripts/sources.sh
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

verilator --binary --timing --assert -Wall -Wno-TIMESCALEMOD -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT -Wno-PINCONNECTEMPTY -Wno-WIDTHEXPAND -j 2 --top-module tb_cyrix_cx5x86 --Mdir "$build/chip" \
    "${includes[@]}" "${chip[@]}" "$member/tb/tb_cyrix_cx5x86.sv" > "$build/compile.log" ||
    { cat "$build/compile.log"; exit 1; }

as --32 -I "$member/tb" "$member/tb/directed.s" -o "$build/directed.o"
ld -m elf_i386 -e 0 -Ttext 0 --section-start=.reset=0xfff0 --oformat binary \
    -o "$build/directed.bin" "$build/directed.o"
python3 "$member/tb/build_image.py" "$build/directed.bin" "$build/directed.hex"
for wait in 0 3; do
    "$build/chip/Vtb_cyrix_cx5x86" "+image=$build/directed.hex" "+wait=$wait" ${TRACE:+"+trace"} > "$build/run.log" || { tail -20 "$build/run.log"; exit 1; }
    grep -E '^(STATS|EXIT)' "$build/run.log"
done
echo "PASS: directed program"

verilator --binary --timing --assert -Wall -Wno-TIMESCALEMOD -Wno-UNUSEDSIGNAL -Wno-PROCASSINIT \
    -Wno-BLKSEQ -Wno-WIDTHEXPAND -j 2 --top-module tb_cyrix_cx5x86_l1 --Mdir "$build/l1" \
    "$member/src/cyrix_cx5x86_l1.sv" "$member/tb/tb_cyrix_cx5x86_l1.sv" > "$build/compile.log" ||
    { cat "$build/compile.log"; exit 1; }
"$build/l1/Vtb_cyrix_cx5x86_l1" | grep -E '^PASS'

# The host CPU is the reference for random programs (x86-64 Linux only).
python3 "$member/tb/native_compare.py" "$build/chip/Vtb_cyrix_cx5x86" "$build/random" "${CX5X86_PROGRAMS:-20}"
