#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
bash run_lint.sh
bash run_formal.sh
SEQUENTIAL=1 bash run_formal.sh
bash run_sim.sh
bash run_reset.sh
bash run_core.sh
bash run_synth.sh
