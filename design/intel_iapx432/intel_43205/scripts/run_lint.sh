#!/bin/sh
# Lint each RTL block, then the RTL with its testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43205 ==="
for f in src/*.sv; do
    verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" "$f"
done
verilator --lint-only -Wall --timing --top-module tb_intel_43205_array src/*.sv tb/tb_intel_43205_array.sv
echo "=== Lint passed ==="
