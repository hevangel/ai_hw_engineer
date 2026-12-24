#!/usr/bin/env bash
# Lint every unit with all warnings.
set -eu
cd "$(dirname "$0")/.."
engine="src/p6_pkg.sv src/p6_rat.sv src/p6_rob.sv src/p6_rs.sv src/p6_ooo.sv"
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_ooo $engine
verilator --lint-only -Wall -Wno-UNUSEDPARAM --top-module p6_bpu src/p6_pkg.sv src/p6_bpu.sv
echo "PASS: lint"
