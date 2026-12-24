#!/bin/sh
# Lint each RTL block, then the RTL with each testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43204 ==="
# Blocks that the 43204 shares with the 43205
SHARED="../intel_43205/src/intel_43205_bus_monitor.sv ../intel_43205/src/intel_43205_report_line.sv
    ../intel_43205/src/intel_43205_bus_switch.sv"
python3 scripts/check_pins.py
for f in src/*.sv; do
    # shellcheck disable=SC2086
    verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv $SHARED
done
for f in tb/*.sv; do
    verilator --lint-only -Wall --timing --top-module "$(basename "$f" .sv)" src/*.sv \
        ../intel_43205/src/*.sv "$f"
done
verilator --lint-only -Wall --timing +define+PADS --top-module tb_intel_43204_joint src/*.sv \
    ../intel_43205/src/*.sv tb/tb_intel_43204_joint.sv
echo "=== Lint passed ==="
