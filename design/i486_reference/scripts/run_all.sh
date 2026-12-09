#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
./run_formal.sh
./run_sim.sh
./run_variants.sh
../../amd_am486/amd_am486dx/scripts/run_package.sh
./run_synth.sh
