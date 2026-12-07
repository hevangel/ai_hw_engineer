#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
./run_formal.sh
./run_sim.sh
./run_variants.sh
./run_synth.sh
