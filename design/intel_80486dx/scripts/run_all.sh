#!/usr/bin/env bash
set -euo pipefail
scripts=$(dirname "$0")
result=0
"$scripts/run_sim.sh" || result=1
"$scripts/run_os_boot.sh" "$@" || result=1
exit "$result"
