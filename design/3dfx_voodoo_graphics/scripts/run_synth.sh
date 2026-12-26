#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
# Generic four-input LUTs, independent of any board or FPGA library.
yosys -ql work/synthesis.log -p '
    read_verilog -sv src/*.sv fbi/src/*.sv tmu/src/*.sv
    synth -top sst1_board -noabc
    check -assert
    abc -lut 4 -script +strash;if
    clean
    check -assert
    stat
'
echo 'Generic synthesis and LUT mapping passed (work/synthesis.log)'
