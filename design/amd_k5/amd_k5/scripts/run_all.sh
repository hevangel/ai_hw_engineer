#!/usr/bin/env bash
# Release gate: lint, simulation, formal proofs and synthesis, then Doom and
# Quake on the PC board. The games need the files named in the README and
# hours of time; SKIP_SOFTWARE=1 leaves them out.
set -eu
scripts=$(cd "$(dirname "$0")" && pwd)
"$scripts/run_lint.sh"
"$scripts/run_sim.sh"
"$scripts/run_formal.sh"
"$scripts/run_synth.sh" | tail -n 1
if [ -n "${SKIP_SOFTWARE:-}" ]; then
    echo "SKIPPED: Doom and Quake (SKIP_SOFTWARE is set)"
else
    "$scripts/run_games.sh" doom "$scripts/../work/doom" & first=$!
    "$scripts/run_games.sh" quake "$scripts/../work/quake" & second=$!
    wait "$first"
    wait "$second"
fi
echo "=== K5 gate completed ==="
