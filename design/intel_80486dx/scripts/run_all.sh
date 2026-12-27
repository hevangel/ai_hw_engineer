#!/usr/bin/env bash
set -euo pipefail
scripts=$(dirname "$0")
result=0
"$scripts/run_sim.sh" || result=1
"$scripts/../../i486_reference/scripts/run_privilege.sh" pipe || result=1
"$scripts/../../i486_reference/scripts/run_arbitration.sh" 486dx || result=1
"$scripts/run_os_boot.sh" "$@" || result=1
exit "$result"
