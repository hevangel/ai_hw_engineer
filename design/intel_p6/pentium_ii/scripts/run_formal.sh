#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work
{
    echo 'read_slang --threads 1 --top mmx_bytes src/p2_mmx_alu.sv formal/mmx_bytes.sv'
    echo 'proc; flatten; opt; check -assert'
    for op in 60 68 fc f8 dc d8 ec e8; do
        echo "sat -set opcode 8'h$op -prove ok 1 -verify"
    done
} >work/bytes.ys
"${YOSYS:-yosys}" -Q -s work/bytes.ys >work/formal.log
test "$(grep -c SUCCESS work/formal.log)" -eq 8
echo 'PASS 8 byte operation proofs'
"${YOSYS:-yosys}" -Q -p 'read_slang --threads 1 --top mmx_retire src/p2_mmx_alu.sv src/p2_mmx_exec.sv formal/mmx_retire.sv
proc; flatten; opt; check -assert
sat -prove ok 1 -verify' >work/retire.log
grep -q SUCCESS work/retire.log
echo 'PASS MMX retirement safety'

# Intel AP-485 table 9. Feature mask includes implemented facilities only.
cd ../pentium_pro
mkdir -p work/formal
log=work/formal/sl264.log
"${YOSYS:-yosys}" -Q -p "
    read_slang --threads 1 -DPENTIUM_II --no-implicit-memories --top p6_msr src/p6_pkg.sv src/p6_mca.sv src/p6_mtrr.sv src/p6_msr.sv
    hierarchy -top p6_msr
    proc; flatten; cutpoint t:\$dff; opt -fast
    sat -set op 10'h1c1 -set eax 1 -set apic_en 0 -prove result 128'h000000000080f1f90000000000000633 -prove gp 0 -verify
    sat -set op 10'h1c1 -set eax 1 -set apic_en 1 -prove result 128'h000000000080f3f90000000000000633 -prove gp 0 -verify
    sat -set op 10'h1c1 -set eax 2 -prove result 128'h000000000c0408430000000003020101 -prove gp 0 -verify
" >"$log"
test "$(grep -c SUCCESS "$log")" -eq 3
echo 'PASS SL264 CPUID and cache descriptors'
bash scripts/prove_l2_admit.sh
