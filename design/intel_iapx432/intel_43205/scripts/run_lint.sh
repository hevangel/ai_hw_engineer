#!/bin/sh
# Lint each RTL block, then the RTL with each testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43205 ==="
for f in src/*.sv; do
    verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv
done
for n in array regs refresh storage bus recovery; do
    verilator --lint-only -Wall --timing --top-module "tb_intel_43205_$n" src/*.sv "tb/tb_intel_43205_$n.sv"
done
echo "=== Lint passed ==="
