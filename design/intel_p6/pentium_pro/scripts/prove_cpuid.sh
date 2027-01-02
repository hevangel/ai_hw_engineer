#!/usr/bin/env bash
# V2 table 11-10 and the example immediately below it. The result bus
# is ordered EBX, EDX, ECX, EAX from most to least significant word.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
for size in 256 512; do
    if [[ $size == 256 ]]; then edx=06040a42; else edx=06040a43; fi
    log=work/formal/cpuid-$size.log
    "${YOSYS:-yosys}" -Q -p "
        read_slang --threads 1 --no-implicit-memories --top p6_msr -GL2_KB=$size src/p6_pkg.sv src/p6_mca.sv src/p6_mtrr.sv src/p6_msr.sv
        hierarchy -top p6_msr
        proc
        flatten
        cutpoint t:\$dff
        opt -fast
        sat -set op 10'h1c1 -set eax 0 -prove result 128'h756e654749656e696c65746e00000002 -prove gp 0 -verify
        sat -set op 10'h1c1 -set eax 1 -set apic_en 0 -prove result 128'h000000000000f1f90000000000000617 -prove gp 0 -verify
        sat -set op 10'h1c1 -set eax 1 -set apic_en 1 -prove result 128'h000000000000f3f90000000000000617 -prove gp 0 -verify
        sat -set op 10'h1c1 -set eax 2 -prove result 128'h00000000${edx}0000000003020101 -prove gp 0 -verify
    " >"$log" 2>&1 || { tail -20 "$log"; exit 1; }
    test "$(grep -c SUCCESS "$log")" -eq 4
    echo "PASS: CPUID leaves 0, 1 (APIC off/on), 2 at $size KiB"
done
