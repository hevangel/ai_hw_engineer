#!/bin/sh
# Lint the 80387SX profile with the shared 80387 interface and x87 controller.
set -eu
D=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
X87=$D/../../intel_8087/src
verilator --lint-only -Wall -I"$X87" --top-module intel_80387sx \
  "$D/src/intel_80387sx.sv" "$D/../intel_80387dx/src/intel_80387_cpi.sv" \
  "$X87/intel_8087_alu.sv" "$X87/intel_8087_trans.sv" "$X87/intel_8087.sv"
echo "PASS: verilator -Wall lint (intel_80387sx)"
