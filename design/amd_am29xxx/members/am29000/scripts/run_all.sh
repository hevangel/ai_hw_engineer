#!/bin/sh
# Complete verification gate for AMD Am29000 (#158):
# 1. Verilator lint (-Wall)
# 2. Oracle contract self-checks + multi-stage simulation (lockstep, bus protocols, MMU/traps, SW benchmark, 1997 G11 boot ROM)
# 3. SymbiYosys formal verification (bmc, prove, cover)
# 4. Yosys elaboration, structural check (-assert), and synthesis statistics
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")

echo "============================================"
echo "  Complete verification flow: amd_am29000"
echo "============================================"

echo ">>> Step 1: Verilator Lint (-Wall)"
verilator --lint-only -Wall --top-module amd_am29000 \
  "$DESIGN_DIR/src/amd_am29000_pkg.sv" \
  "$DESIGN_DIR/src/amd_am29000_alu.sv" \
  "$DESIGN_DIR/src/amd_am29000_mmu.sv" \
  "$DESIGN_DIR/src/amd_am29000_btc.sv" \
  "$DESIGN_DIR/src/amd_am29000.sv"
echo ""

echo ">>> Step 2: Simulation (Oracle Lockstep, Protocol, MMU/Trap, Real Software)"
"$SCRIPT_DIR/run_sim.sh"
echo ""

echo ">>> Step 3: Formal Verification (SymbiYosys)"
"$SCRIPT_DIR/run_formal.sh"
echo ""

echo ">>> Step 4: Synthesis (Yosys)"
"$SCRIPT_DIR/run_synth.sh" generic
echo ""

echo "============================================"
echo "  ALL VERIFICATION GATES PASSED: amd_am29000"
echo "============================================"
