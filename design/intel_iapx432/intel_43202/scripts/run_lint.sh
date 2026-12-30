#!/bin/sh
# Lint each RTL block, then the RTL with the testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43202 ==="
for f in src/*.sv; do verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv; done
verilator --lint-only -Wall --timing --top-module tb_intel_43202_bus src/intel_43202_bus.sv \
    ../intel_43201/src/intel_43201_monitor.sv tb/tb_intel_43202_bus.sv
for u in alu fpu; do
    verilator --lint-only -Wall --timing --top-module tb_intel_43202_$u src/intel_43202_$u.sv tb/tb_intel_43202_$u.sv
done
for d in "" +define+WITH_BUS; do
    # shellcheck disable=SC2086
    verilator --lint-only -Wall --timing $d --top-module tb_intel_43202_address src/*.sv tb/tb_intel_43202_address.sv
done
echo "=== Lint passed ==="
