#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
bash run_lint.sh
bash run_formal.sh
SEQUENTIAL=1 bash run_formal.sh
bash prove_engine.sh
bash prove_bus.sh
bash prove_l2_admit.sh
bash prove_mp.sh
bash prove_init.sh
bash run_sim.sh
bash run_reset.sh
bash run_core.sh
if [[ -n "${FREEDOS_ZIP:-}" ]]; then
    bash run_freedos.sh work/bus/lockstep "$FREEDOS_ZIP"
    bash run_freedos.sh --package "$FREEDOS_ZIP"
fi
bash run_synth.sh
