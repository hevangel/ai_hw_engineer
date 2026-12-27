#!/bin/sh
set -eu
cd "$(dirname "$0")"
./run_formal.sh
./run_sim.sh
./run_scalar.sh
../../../i486_reference/scripts/run_privilege.sh p5
../../../i486_reference/scripts/run_arbitration.sh p5
./run_synth.sh
