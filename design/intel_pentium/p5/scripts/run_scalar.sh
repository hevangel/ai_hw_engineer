#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
python3 tb/oracle.py "${P5_BIOS:?Set P5_BIOS to BIOS-bochs-legacy, see README.md}"
set -- src/p5_code_read.sv src/p5_fetch.sv src/p5_decode.sv src/p5_ea16.sv src/p5_condition.sv src/p5_scalar.sv
verilator --lint-only -Wall --top-module p5_scalar "$@"
verilator --binary --timing -Wall --top-module tb_scalar --Mdir work/scalar "$@" tb/tb_scalar.sv
work/scalar/Vtb_scalar
