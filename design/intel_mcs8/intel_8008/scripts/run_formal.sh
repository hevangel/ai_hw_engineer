#!/bin/sh
# Formal proofs: functional core (prove, cover, bmc) and the native pin-level
# top (prove with a free core stub, cover, bmc). The unbounded per-op ALU PDR
# (tasks alu0..alu8, more than 30 min) runs with: run_formal.sh long
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "${1:-}" = long ]; then
  (cd "$ROOT/formal" && sby -j 9 -f intel_8008.sby alu0 alu1 alu2 alu3 alu4 alu5 alu6 alu7 alu8)
  exit 0
fi
(cd "$ROOT/formal" && sby -f intel_8008.sby prove cover bmc)
(cd "$ROOT/formal" && sby -f intel_8008_native.sby prove cover bmc)
