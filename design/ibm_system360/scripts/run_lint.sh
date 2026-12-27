#!/bin/sh
# Strict lint of the S/360 M1 core and its testbench.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

echo "=== ibm_s360 RTL lint (Verilator -Wall) ==="
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_cpu \
    "$HERE/src/ibm_s360_alu.sv" \
    "$HERE/src/ibm_s360_addr.sv" \
    "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" \
    "$HERE/src/ibm_s360_channel.sv" \
    "$HERE/src/ibm_s360_cpu.sv"

echo "=== ibm_s360 testbench lint ==="
# The testbench is a simulation-only checker: its memory model and scoreboard
# process use blocking assignments and initialized variables by design.
verilator --lint-only -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    --timing --top-module tb_ibm_s360_cpu \
    "$HERE/src/ibm_s360_alu.sv" \
    "$HERE/src/ibm_s360_addr.sv" \
    "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" \
    "$HERE/src/ibm_s360_channel.sv" \
    "$HERE/src/ibm_s360_cpu.sv" \
    "$HERE/tb/tb_ibm_s360_cpu.sv"

echo "=== ibm_s360 M14 peripheral RTL lint (Verilator -Wall) ==="
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_dev_mux \
    "$HERE/src/periph/ibm_s360_dev_mux.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_1052 \
    "$HERE/src/periph/ibm_s360_1052.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_2540 \
    "$HERE/src/periph/ibm_s360_2540.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_1403 \
    "$HERE/src/periph/ibm_s360_1403.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_2311 \
    "$HERE/src/periph/ibm_s360_2311.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_2400 \
    "$HERE/src/periph/ibm_s360_2400.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_2702 \
    "$HERE/src/periph/ibm_s360_2702.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_dat \
    "$HERE/src/ibm_s360_dat.sv"

echo "=== ibm_s360 M17 DAT testbench lint ==="
verilator --lint-only -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    --timing --top-module tb_ibm_s360_dat \
    "$HERE/src/ibm_s360_dat.sv" \
    "$HERE/tb/tb_ibm_s360_dat.sv"

echo "=== ibm_s360 M16 peripheral testbench lint ==="
verilator --lint-only -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    --timing --top-module tb_ibm_s360_periph \
    "$HERE/src/ibm_s360_alu.sv" \
    "$HERE/src/ibm_s360_addr.sv" \
    "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" \
    "$HERE/src/ibm_s360_channel.sv" \
    "$HERE/src/ibm_s360_cpu.sv" \
    "$HERE/src/periph/ibm_s360_dev_mux.sv" \
    "$HERE/src/periph/ibm_s360_1052.sv" \
    "$HERE/src/periph/ibm_s360_2540.sv" \
    "$HERE/src/periph/ibm_s360_1403.sv" \
    "$HERE/src/periph/ibm_s360_2311.sv" \
    "$HERE/src/periph/ibm_s360_2400.sv" \
    "$HERE/src/periph/ibm_s360_2702.sv" \
    "$HERE/tb/tb_ibm_s360_periph.sv"

echo "=== ibm_s360 M18-M20 cache, Tomasulo FP, Model 20 CPU, and chassis lint ==="
verilator --lint-only -Wall --top-module ibm_s360_cache "$HERE/src/ibm_s360_cache.sv"
verilator --lint-only -Wall -I"$HERE/src" --top-module ibm_s360_tomasulo_fp \
    "$HERE/src/ibm_s360_fpu.sv" "$HERE/src/ibm_s360_tomasulo_fp.sv"
verilator --lint-only -Wall --top-module ibm_s360_m20_cpu "$HERE/src/ibm_s360_m20_cpu.sv"
verilator --lint-only -Wall -I"$HERE/src" -I"$HERE/src/periph" --top-module ibm_s360_sys_chassis \
    "$HERE/src/ibm_s360_alu.sv" "$HERE/src/ibm_s360_addr.sv" "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" "$HERE/src/ibm_s360_channel.sv" "$HERE/src/ibm_s360_cpu.sv" \
    "$HERE/src/ibm_s360_cache.sv" \
    "$HERE/src/periph/ibm_s360_dev_mux.sv" "$HERE/src/periph/ibm_s360_1052.sv" \
    "$HERE/src/periph/ibm_s360_2540.sv" "$HERE/src/periph/ibm_s360_1403.sv" \
    "$HERE/src/periph/ibm_s360_2311.sv" "$HERE/src/periph/ibm_s360_2400.sv" \
    "$HERE/src/periph/ibm_s360_2702.sv" "$HERE/src/ibm_s360_sys_chassis.sv"

echo "lint clean"
