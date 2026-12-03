#!/bin/sh
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/synth"
echo "=== Am9517 generic synthesis (REV_A=0) ==="
yosys -Q -q -l "$HERE/work/synth/synth.log" -p "read_verilog -sv $HERE/src/amd_am9517.sv; hierarchy -check -top amd_am9517; synth -top amd_am9517; check -assert; stat; write_json $HERE/work/synth/amd_am9517.json; write_verilog -noattr $HERE/work/synth/amd_am9517.v"
echo "Am9517 (REV_A=0) SYNTHESIS PASSED; log: $HERE/work/synth/synth.log"
echo "=== Am9517A generic synthesis (REV_A=1) ==="
yosys -Q -q -l "$HERE/work/synth/synth_a.log" -p "read_verilog -sv $HERE/src/amd_am9517.sv; chparam -set REV_A 1 amd_am9517; hierarchy -check -top amd_am9517; synth -top amd_am9517; check -assert; stat; write_json $HERE/work/synth/amd_am9517a.json; write_verilog -noattr $HERE/work/synth/amd_am9517a.v"
echo "Am9517A (REV_A=1) SYNTHESIS PASSED; log: $HERE/work/synth/synth_a.log"
