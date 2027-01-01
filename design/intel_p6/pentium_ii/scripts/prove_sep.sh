#!/usr/bin/env bash
# Check the MSR decoder for every CPL with arbitrary data and MSR state.
set -euo pipefail
cd "$(dirname "$0")/../../pentium_pro"
mkdir -p work/formal
{
    echo 'read_slang --threads 1 -DPENTIUM_II --no-implicit-memories --top p6_msr src/p6_pkg.sv src/p6_mca.sv src/p6_mtrr.sv src/p6_msr.sv'
    echo 'hierarchy -top p6_msr; proc; flatten; cutpoint t:$dff; opt -fast'
    for op in 1c2 1c4; do
        for msr in 174 175 176; do
            for cpl in 0 1 2 3; do
                echo "sat -set op 10'h$op -set ecx 32'h$msr -set cpl $cpl -prove gp $((cpl != 0)) -verify"
            done
        done
    done
} >work/formal/sep.ys
"${YOSYS:-yosys}" -Q -s work/formal/sep.ys >work/formal/sep.log
test "$(grep -c SUCCESS work/formal/sep.log)" -eq 24
echo 'PASS SL264 SYSENTER register access at CPL 0 through 3'
