#!/bin/sh
# Release gate for the Intel 80386 core, the 386DX/386SX bus units and the
# 80387 coprocessor port: lint, formal (divider), physical-capture replay,
# directed LOADALL bench, protection and bus arbitration cases, synthesis, and the original-software lockstep
# suite (needs the trace oracle from sw/bochs/build_bochs.sh and the inputs
# from sw/disks/fetch_freedos.sh; set SKIP_SOFTWARE=1 to leave it out).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
echo ">>> Lint";      sh "$SCRIPT_DIR/run_lint.sh"
echo ">>> Formal";    sh "$SCRIPT_DIR/run_formal.sh"
echo ">>> Replay";    sh "$SCRIPT_DIR/run_vectors.sh"
echo ">>> LOADALL";   sh "$SCRIPT_DIR/run_loadall.sh"
echo ">>> Review";    sh "$SCRIPT_DIR/run_review.sh"
echo ">>> x87 traps"; sh "$SCRIPT_DIR/run_x87_traps.sh"
echo ">>> Protection"; bash "$SCRIPT_DIR/../../../i486_reference/scripts/run_privilege.sh" i386
echo ">>> Arbitration"; bash "$SCRIPT_DIR/../../../i486_reference/scripts/run_arbitration.sh" 386dx 386sx dlc slc
echo ">>> Synthesis"; sh "$SCRIPT_DIR/run_synth.sh"
if [ -z "${SKIP_SOFTWARE:-}" ]; then
  echo ">>> Software lockstep"; JOBS=${JOBS:-4} sh "$SCRIPT_DIR/run_software.sh"
fi
echo "=== gate steps completed ==="
