#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
for top in k6_bist k6_clkgate k6_bsr k6_tap k6_bpred k6_btc k6_predecode k6_decode k6_useq k6_sys k6_mmx k6_exec k6_fpu k6_events k6_debug k6_core k6_biu k6_pins k6_chip k6; do
    verilator --lint-only -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINCONNECTEMPTY \
        -y src --top-module $top src/k6_pkg.sv src/$top.sv
done
# The microcode ROM and the programs of the FPU are those that the assemblers make from their sources
mkdir -p work/ucode
"$PYTHON" ucode/k6.py work/ucode/k6_urom.sv work/ucode/k6_uent.sv > /dev/null
cmp work/ucode/k6_urom.sv src/k6_urom.sv
cmp work/ucode/k6_uent.sv src/k6_uent.sv
"$PYTHON" ucode/fpu.py work/ucode/k6_fprog.sv > /dev/null
"$PYTHON" ucode/bsr.py work/ucode/k6_bsr.sv
cmp work/ucode/k6_bsr.sv src/k6_bsr.sv
cmp work/ucode/k6_fprog.sv src/k6_fprog.sv
echo "PASS: lint"
