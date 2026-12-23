#!/bin/sh
# Lint each RTL block, then the RTL with each testbench.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43204 ==="
for f in src/*.sv; do
    verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv
done
for f in tb/*.sv; do
    verilator --lint-only -Wall --timing --top-module "$(basename "$f" .sv)" src/*.sv "$f"
done
echo "=== Lint passed ==="
