#!/bin/sh
set -e
S=$(cd "$(dirname "$0")" && pwd)
for step in lint formal sim oracle synth; do
    echo "=== run_$step ==="
    sh "$S/run_$step.sh"
done
