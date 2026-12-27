#!/usr/bin/env bash
# Family checks, booting Linux on this member only.
set -euo pipefail
CYRIX_MEMBERS=cx486slc exec bash "$(dirname "$0")/../../common/scripts/run_all.sh"
