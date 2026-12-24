#!/bin/sh
# Lint, formal, simulation + 86Box comparison and synthesis for the chipset.
# Needs: git submodule update --init external/86box/86Box
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
for step in run_lint run_formal run_sim synth; do
    echo "=== $step ==="
    "$HERE/$step.sh"
done
echo "=== run_all: PASS ==="
