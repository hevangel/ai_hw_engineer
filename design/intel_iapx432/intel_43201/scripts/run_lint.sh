#!/bin/sh
# Lint each RTL block, then the RTL with the testbenches. intel_gdp_core contains the 43202.
set -eu
cd "$(dirname "$0")/.."
echo "=== Lint: intel_43201 ==="
for f in src/*.sv; do verilator --lint-only -Wall --top-module "$(basename "$f" .sv)" src/*.sv ../intel_43202/src/*.sv; done
for f in tb/*.sv; do verilator --lint-only -Wall --timing --top-module "$(basename "$f" .sv)" src/*.sv ../intel_43202/src/*.sv \
    "$f"; done
echo "=== Lint passed ==="
