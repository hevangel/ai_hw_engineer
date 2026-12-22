#!/bin/sh
# ATI Graphics Solution complete flow from a clean work directory: input
# fetch/verify, lint, formal, simulation (directed + random with a mode
# coverage gate), authentic ATI DOS software, mutation check, synthesis.
# Exits nonzero on the first failure. work/inputs and work/pydeps (downloads)
# are kept. Runs inside hevangel/ai-hw-engineer.
# usage: run_all.sh [random-seeds]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
rm -rf "$WORK/formal" "$WORK/sim" "$WORK/software" "$WORK/mutation" "$WORK"/synth*.log "$WORK"/synth_stat*.txt
start=$(date +%s)
t() { echo "-- $1: $(( $(date +%s) - $2 )) s"; }
s=$(date +%s); sh "$ROOT/scripts/run_lint.sh"; t lint "$s"
s=$(date +%s); sh "$ROOT/scripts/run_formal.sh"; t formal "$s"
s=$(date +%s); sh "$ROOT/scripts/run_sim.sh" "${1:-8}"; t simulation "$s"
s=$(date +%s); sh "$ROOT/scripts/run_software.sh"; t software "$s"
s=$(date +%s); sh "$ROOT/scripts/run_mutation.sh"; t mutation "$s"
s=$(date +%s); sh "$ROOT/scripts/run_synth.sh"; t synthesis "$s"
echo "PASS: ati_graphics_solution complete flow in $(( $(date +%s) - start )) s"
