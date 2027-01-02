#!/usr/bin/env bash
# Prove the control assertions from arbitrary current register contents.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/formal
if (($# == 0)); then set -- p6_rat p6_rs p6_rob; fi
for top in "$@"; do
    case "$top" in p6_rat|p6_rs|p6_rob) ;; *) echo "Unknown unit $top" >&2; exit 2;; esac
    define=FORMAL
    state='cutpoint t:$dff'
    depth=
    if [[ ${SEQUENTIAL:-0} == 1 ]]; then
        define=FORMAL_SEQ
        # Split wide packed signals before pruning unused payload bits.
        # This keeps the full 20-slot station below 7 GiB on native Yosys.
        state='opt -fast; simplemap t:$dff t:$mux t:$and t:$or t:$not'
        depth='-seq 2 -prove-skip 1'
    fi
    log=work/formal/$top.$define.log
    "${YOSYS:-yosys}" -Q -p "
        read_slang --no-implicit-memories --threads 1 --top $top -D $define -I formal src/p6_pkg.sv src/$top.sv
        hierarchy -top $top
        proc
        flatten
        delete -output */o:*
        chformal -lower
        $state
        opt_clean -purge
        opt -fast
        sat $depth -verify -prove-asserts
    " >"$log" 2>&1 || { tail -30 "$log"; exit 1; }
    grep -q "Import proof for assert" "$log"
    grep -q 'SUCCESS' "$log"
    echo "PASS: $top $define"
done
