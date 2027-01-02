#!/usr/bin/env bash
# Functional coverage of every input pair in every byte arithmetic/compare lane.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/run_sim.sh --exhaustive
