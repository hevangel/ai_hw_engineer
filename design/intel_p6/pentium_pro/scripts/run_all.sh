#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
bash run_lint.sh
bash run_formal.sh
SEQUENTIAL=1 bash run_formal.sh
bash prove_engine.sh
bash prove_bus.sh
bash prove_l2_admit.sh
bash prove_cpuid.sh
bash prove_mp.sh
bash prove_init.sh
bash run_sim.sh
bash run_reset.sh --matrix
bash run_core.sh
# Keep historical software in the full regression. The runner checks
# the archive digest and downloads the official image if no path is set.
archive=()
if [[ -n "${FREEDOS_ZIP:-}" ]]; then archive=("$FREEDOS_ZIP"); fi
bash run_freedos.sh work/bus/lockstep "${archive[@]}"
bash run_freedos.sh --package "${archive[@]}"
bash run_synth.sh
