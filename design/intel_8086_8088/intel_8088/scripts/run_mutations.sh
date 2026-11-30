#!/bin/sh
# Runs the shared T4->T1 mutation controls for both native BIUs (see the 8086 script).
exec sh "$(dirname "$0")/../../intel_8086/scripts/run_mutations.sh" "${1:-8088}"
