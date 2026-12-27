#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
./run_formal.sh
./run_sim.sh
./run_variants.sh
./run_privilege.sh ref
./run_arbitration.sh ref am486 cx486
../../amd_am486/amd_am486dx/scripts/run_package.sh
./run_synth.sh
