#!/usr/bin/env bash
# Everything that exists so far. The last one needs a video BIOS (see there).
set -eu
cd "$(dirname "$0")"
./run_lint.sh
./run_formal.sh
./run_sim.sh
./run_synth.sh
./run_bios.sh
