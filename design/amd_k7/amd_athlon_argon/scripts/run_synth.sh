#!/usr/bin/env bash
# Synthesis of each unit to gates, and of the largest and of the pipelines to generic cells. Needs a Yosys with read_slang.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
synth() {
    local log=work/synth_$1.log
    if "$YOSYS" -Q -p "read_slang --threads 1 --top $1 -y src src/k7_pkg.sv src/$1.sv;
            hierarchy -check -top $1; proc; opt_expr; opt_clean; check -assert;
            select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr; $2 stat" > "$log" 2>&1; then
        echo "PASS: synthesis of $1:$(grep "cells$" "$log" | tail -n 1 | sed 's/  */ /g')"
    else
        tail -n 30 "$log"
        echo "FAIL: synthesis of $1"
        return 1
    fi
}
export -f synth
export YOSYS
printf '%s\n' k7_decode k7_predecode k7_scan k7_align1 k7_align2 k7_edec k7_mectl k7_int k7_idec k7_ffile \
    k7_icu k7_isched k7_ieu k7_agu k7_imul | xargs -P "$JOBS" -I{} \
    bash -c 'synth {} "$(case {} in k7_decode|k7_int|k7_imul|k7_icu) ;; *) echo "synth; abc -g simple;" ;; esac)"'
