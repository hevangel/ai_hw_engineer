#!/usr/bin/env bash
# Everything that exists so far. There is nothing to prove formally yet.
set -eu
cd "$(dirname "$0")"
./run_lint.sh
./run_sim.sh
./run_synth.sh
