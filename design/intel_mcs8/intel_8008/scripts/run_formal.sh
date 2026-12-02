#!/bin/sh
# Formal proofs: functional core (prove, cover, bmc) and the native pin-level
# top (prove with a free core stub, cover, bmc). The unbounded per-op ALU PDR
# for ADD/ADC/SUB/SBB/CP and XOR r (tasks a{0,1,2,3,7}s{0..6}, a5s{1..6};
# more than 30 min) runs
# with: run_formal.sh long. The undivided tasks prove and prove_alu are kept
# in the .sby for machines with a larger time budget.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ "${1:-}" = long ]; then
  # Prefer scripts/run_steps.sh run --long: one resumable step per opcode.
  (cd "$ROOT/formal" && sby -j 8 -f intel_8008.sby a5s1 a5s2 a5s3 a5s4 a5s5 a5s6 \
    $(for o in 0 1 2 3 7; do for r in 0 1 2 3 4 5 6; do printf "a%ss%s " $o $r; done; done))
  exit 0
fi
(cd "$ROOT/formal" && sby -j 8 -f intel_8008.sby prove_g1 prove_g2 \
  $(for c in 0 1 2 3; do for h in 0 1 2 3; do printf "g3c%sh%s " $c $h; done; done) \
  alu8 a5s0 $(for o in 4 6; do for r in 0 1 2 3 4 5 6; do printf "a%ss%s " $o $r; done; done) cover bmc)
(cd "$ROOT/formal" && sby -f intel_8008_native.sby prove cover bmc)
