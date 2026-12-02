#!/bin/sh
# Targets:
#   run_all.sh          fast flow: lint, formal, sim (incl. native), interrupt audit, synth
#   run_all.sh long     resumable full flow via run_steps.sh (adds formal mutants and the
#                       SCELBI 8B and Micral N system regressions); relaunch to resume
#   run_all.sh hardware deferred: physical oracle / hardware captures are not available
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
case "${1:-fast}" in
  long) exec sh "$ROOT/scripts/run_steps.sh" run ;;
  hardware)
    echo "DEFERRED: no physical 8008 captures or logic-analyzer traces are available in this repository."
    echo "See report/final_report.md, Deferred items."
    exit 2 ;;
  fast) ;;
  *) echo "usage: run_all.sh [fast|long|hardware]"; exit 2 ;;
esac
sh "$ROOT/scripts/run_lint.sh"
sh "$ROOT/scripts/run_formal.sh"
sh "$ROOT/scripts/run_sim.sh"
sh "$ROOT/scripts/run_int_audit.sh"
sh "$ROOT/scripts/run_synth.sh"
echo "Intel 8008 complete flow passed"
