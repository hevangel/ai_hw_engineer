#!/bin/sh
# Lint each RTL block, then the RTL with the testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43202 ==="
for f in src/*.sv; do verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv; done
verilator --lint-only -Wall --timing --top-module tb_intel_43202_bus src/intel_43202_bus.sv \
    ../intel_43201/src/intel_43201_monitor.sv tb/tb_intel_43202_bus.sv
echo "=== Lint passed ==="
