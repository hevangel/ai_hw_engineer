#!/bin/sh
set -eu
cd "$(dirname "$0")"
./run_formal.sh
./run_sim.sh
./run_scalar.sh
./run_synth.sh
