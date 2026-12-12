#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
mkdir -p work
verilator --lint-only -Wall src/p5_code_read.sv
verilator --binary --timing -Wall --top-module tb_top --Mdir work/obj \
    src/p5_code_read.sv tb/tb_top.sv
work/obj/Vtb_top
verilator --lint-only -Wall src/p5_code_read.sv src/p5_fetch.sv
verilator --binary --timing -Wall --top-module tb_fetch --Mdir work/fetch \
    src/p5_code_read.sv src/p5_fetch.sv tb/tb_fetch.sv
work/fetch/Vtb_fetch
