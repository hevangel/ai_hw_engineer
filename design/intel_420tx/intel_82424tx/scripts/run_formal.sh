#!/bin/sh
# Core invariants. SBY may name the sby command (default: sby).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"
( cd "$HERE/formal" && ${SBY:-sby} -f --prefix "$W/cdc" cdc.sby ) > "$W/cdc.log" 2>&1 ||
    { echo "formal FAIL: $W/cdc.log" >&2; exit 1; }
echo "cdc: prove and cover PASS"
