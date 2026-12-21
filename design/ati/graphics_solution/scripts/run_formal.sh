#!/bin/sh
# SymbiYosys: unbounded proofs (abc pdr) and covers (smtbmc yices) for the
# CRTC and the card top (display RAM and font ROM black-boxed).
# Runs inside hevangel/ai-hw-engineer. See plans/formal_plan.md.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
mkdir -p "$WORK/formal"
echo "== formal"
cd "$ROOT/formal"
for f in ati_gs_crtc ati_graphics_solution; do
    start=$(date +%s)
    sby -f --prefix "$WORK/formal/$f" "$f.sby" >"$WORK/formal/$f.log" 2>&1 || {
        tail -40 "$WORK/formal/$f.log"; exit 1; }
    nc=$(grep 'Reached cover statement' "$WORK/formal/$f.log" | sed 's/.*: //' | sort -u | wc -l)
    echo "$f: prove PASS, cover $nc reached ($(( $(date +%s) - start )) s)"
done
echo "PASS: formal prove and cover"
