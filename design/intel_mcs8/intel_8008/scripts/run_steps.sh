#!/bin/sh
# Resumable long-flow driver (issue #318). Each step has a done-marker in
# build/state/, a log in build/logs/, a 6600 s timeout, and a per-step commit.
# Usage: run_steps.sh [run [--long]|status [--long]|reset [STEP]|only STEP...|list]
# Relaunch after any kill: finished steps are skipped; an interrupted step
# (stale .running marker) has its orphaned process group killed and reruns.
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
[ -f /projects/sandbox/tools/env.sh ] && . /projects/sandbox/tools/env.sh
exec python3 "$ROOT/scripts/run_steps.py" "$@"
