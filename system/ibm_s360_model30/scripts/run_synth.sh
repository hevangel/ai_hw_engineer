#!/bin/sh
# Yosys structural synthesis and latch check for IBM System/360 Model 30.
# Uses MEM_WORDS=256 override so the synthesis smoke test completes quickly
# while still synthesizing the full CPU, channel, 2030 panel, mux, and all 6
# peripheral controllers.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
S360="$HERE/../../design/ibm_system360/src"
mkdir -p "$HERE/work/synth"

echo "=== ibm_s360_model30 synthesis (Yosys, MEM_WORDS=256 smoke) ==="
(cd "$S360" && yosys -p "
    read_verilog -sv ibm_s360_alu.sv ibm_s360_addr.sv ibm_s360_psw.sv ibm_s360_fpu.sv ibm_s360_channel.sv ibm_s360_cpu.sv periph/ibm_s360_dev_mux.sv periph/ibm_s360_1052.sv periph/ibm_s360_2540.sv periph/ibm_s360_1403.sv periph/ibm_s360_2311.sv periph/ibm_s360_2400.sv $HERE/src/ibm_s360_model30.sv
    chparam -set MEM_WORDS 256 ibm_s360_model30
    hierarchy -check -top ibm_s360_model30
    synth -top ibm_s360_model30 -run begin:fine
    check
    stat
") > "$HERE/work/synth/yosys.log" 2>&1

echo "--- structural check ---"
grep -E 'Found and reported' "$HERE/work/synth/yosys.log" | tail -3
echo "--- top-level cell count ---"
grep -E '^[[:space:]]+[0-9]+ cells$' "$HERE/work/synth/yosys.log" | tail -1
if grep -qE 'Latch inferred' "$HERE/work/synth/yosys.log"; then
    echo "ERROR: latches inferred:"
    grep -E 'Latch inferred' "$HERE/work/synth/yosys.log"
    exit 1
fi
echo "no latches inferred"
echo "=== synthesis completed (log: work/synth/yosys.log) ==="
