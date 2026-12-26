#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
./fbi/scripts/run_all.sh
./tmu/scripts/run_all.sh
./scripts/run_formal.sh
./scripts/run_sim.sh
./scripts/run_board.sh
./scripts/run_synth.sh
