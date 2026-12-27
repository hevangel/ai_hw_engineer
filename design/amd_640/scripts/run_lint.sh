#!/bin/sh
# Verilator -Wall lint of both chips and the stand-alone units.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$HERE/.." && pwd)
verilator --lint-only -Wall --top-module amd640_top "$HERE"/amd_640/src/*.sv
verilator --lint-only -Wall "$HERE"/amd_640/src/amd640_l2.sv
# The waived warnings come from unused outputs and timescales of the reused cores.
verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-TIMESCALEMOD \
    --top-module amd645_top "$HERE"/amd_645/src/*.sv \
    "$D"/intel_8259/src/intel_8259.sv "$D"/intel_8237/src/intel_8237.sv \
    "$D"/intel_8253_8254/src/intel_8253_8254.sv \
    "$D"/motorola_mc146818/src/motorola_mc146818.sv
verilator --lint-only -Wall "$HERE"/amd_645/src/amd645_udma_crc.sv
verilator --lint-only -Wall -Wno-PINCONNECTEMPTY -Wno-TIMESCALEMOD \
    --top-module amd640_chipset "$HERE"/src/*.sv "$HERE"/amd_640/src/*.sv \
    "$HERE"/amd_645/src/*.sv \
    "$D"/intel_8259/src/intel_8259.sv "$D"/intel_8237/src/intel_8237.sv \
    "$D"/intel_8253_8254/src/intel_8253_8254.sv \
    "$D"/motorola_mc146818/src/motorola_mc146818.sv
verilator --lint-only -Wall "$HERE"/src/amd640_socket7.sv
echo "lint: PASS"
