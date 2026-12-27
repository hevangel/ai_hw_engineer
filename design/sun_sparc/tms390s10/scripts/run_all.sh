#!/bin/sh
# Run complete verification flow (lint, simulation + diff oracle + C workload, formal, synthesis)
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$SCRIPT_DIR/run_sim.sh"
sh "$SCRIPT_DIR/run_formal.sh"
sh "$SCRIPT_DIR/run_synth.sh"
