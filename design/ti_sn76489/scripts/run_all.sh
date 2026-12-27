#!/bin/sh
# Lint, simulation checks, formal (bmc/prove/cover) and synthesis.
set -eu
SCRIPTS=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN=$(dirname "$SCRIPTS")
echo "== Lint"
verilator --lint-only -Wall "$DESIGN"/src/*.sv
echo "== Simulation"
sh "$SCRIPTS/run_sim.sh"
echo "== Formal"
sh "$SCRIPTS/run_formal.sh"
echo "== Synthesis"
sh "$SCRIPTS/run_synth.sh"
echo "PASS: complete chip verification"
