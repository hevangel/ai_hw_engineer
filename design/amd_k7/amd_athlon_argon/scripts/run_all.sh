#!/usr/bin/env bash
# Everything that exists so far.
set -eu
cd "$(dirname "$0")"
./run_lint.sh
./run_formal.sh
./run_sim.sh
./run_bios.sh
./run_synth.sh
