#!/bin/sh
# Complete Pac-Man system verification: lint, board testbench,
# original-ROM regression with independent-oracle comparison, backend API
# test and synthesis check.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work"

echo "== Lint (verilator --lint-only -Wall)"
sh "$SYSTEM/scripts/run_lint.sh"

echo "== Board testbench (boot, interrupts, VRAM drawn, coin)"
sh "$SYSTEM/scripts/run_sim.sh" "$@"

echo "== Original ROM: oracle checkpoint, attract and play"
sh "$SYSTEM/scripts/build.sh"
python3 "$SYSTEM/scripts/test_software.py"

echo "== Backend HTTP API"
python3 "$SYSTEM/scripts/test_backend.py"

echo "== Synthesis check"
sh "$SYSTEM/scripts/run_synth.sh"

echo "PASS: Pac-Man complete system verification"
