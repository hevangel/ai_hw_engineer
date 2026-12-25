#!/bin/sh
# SymbiYosys prove (abc pdr) and cover (smtbmc z3) for ati_egaw_gate.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${EGAW_WORK_DIR:-$ROOT/work}
mkdir -p "$WORK/formal"
cd "$ROOT/formal"
# abc pdr needs yosys-abc; fall back to k-induction (smtbmc z3) without it
if command -v yosys-abc >/dev/null 2>&1; then TASKS="prove_pdr cover"; else TASKS="prove_kind cover"; fi
echo "== formal: $TASKS"
sby -f --prefix "$WORK/formal/gate" ati_egaw_gate.sby $TASKS >"$WORK/formal/gate.log" 2>&1 || {
    tail -40 "$WORK/formal/gate.log"; exit 1; }
nc=$(grep -c 'Reached cover statement' "$WORK/formal/gate.log" || true)
echo "ati_egaw_gate: prove PASS, $nc cover statements reached (5 in source)"
[ "$nc" -ge 5 ] || { echo "FAIL: unreached cover"; exit 1; }
echo "PASS: formal prove and cover"
