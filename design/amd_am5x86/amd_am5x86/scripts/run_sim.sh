#!/usr/bin/env bash
# Randomized coherence test and directed pin-level program, each in every
# cache mode and clock ratio. Usage: run_sim.sh [coherence operations]
set -eu
cd "$(dirname "$0")/.."
. scripts/sources.sh
operations=${1:-30000}
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT

as --32 tb/directed.s -o "$build/directed.o"
ld -m elf_i386 -Ttext=0 --no-warn-rwx-segments "$build/directed.o" -o "$build/directed.elf"
objcopy -O binary -j .text "$build/directed.elf" "$build/directed.bin"
od -An -v -tx1 "$build/directed.bin" > "$build/directed.hex"

coherence() {   # write-back, core clocks per bus clock
    local out="$build/coherence$1$2"
    verilator --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style -j 1 \
        --top-module tb_coherence -GWRITE_BACK="$1" -GRATIO="$2" --Mdir "$out" \
        "${cache[@]}" tb/tb_coherence.sv > "$out.log" 2>&1 &&
    "$out/Vtb_coherence" "+operations=$operations" >> "$out.log" 2>&1
}
directed() {    # write-back, tripled
    local out="$build/directed$1$2"
    verilator --binary --timing --assert -Wno-fatal -Wno-lint -Wno-style -j 1 \
        --top-module tb_am5x86 -GWRITE_BACK="$1" -GTRIPLED="$2" --Mdir "$out" \
        "${includes[@]}" "${shared[@]}" "${chip[@]}" tb/tb_am5x86.sv > "$out.log" 2>&1 &&
    "$out/Vtb_am5x86" "+rom=$build/directed.hex" >> "$out.log" 2>&1
}

status=0
run_group() {   # test name, then its cases; the cases run side by side
    local test=$1 pids=() names=() index
    shift
    for case in "$@"; do
        "$test" ${case} &
        pids+=($!)
        names+=("$test${case// /}")
    done
    for index in "${!pids[@]}"; do
        if wait "${pids[$index]}"; then
            grep -h "^mode\|^snoops\|^snooped\|^RATE\|^PASS" "$build/${names[$index]}.log"
        else
            tail -n 30 "$build/${names[$index]}.log"
            status=1
        fi
    done
}
run_group coherence "1 4" "1 3" "0 4" "1 1"
run_group directed "1 0" "1 1" "0 0" "0 1"

# The same cached loop must take 4/3 as many CLK at 3x as at 4x (within 1%).
fast=$(sed -n 's/^RATE: \([0-9]*\) CLK.*/\1/p' "$build/directed10.log")
slow=$(sed -n 's/^RATE: \([0-9]*\) CLK.*/\1/p' "$build/directed11.log")
if [ "$status" -eq 0 ] && [ $((300 * slow - 400 * fast)) -lt $((4 * fast)) ] &&
   [ $((400 * fast - 300 * slow)) -lt $((4 * fast)) ]; then
    printf 'PASS: clock multiplier, %s CLK at 4x and %s at 3x\n' "$fast" "$slow"
else
    printf 'FAIL: simulation\n'
    status=1
fi
exit "$status"
