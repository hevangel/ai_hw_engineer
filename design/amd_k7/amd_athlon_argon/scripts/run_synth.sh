#!/usr/bin/env bash
# Synthesis of each unit to gates, and of the largest and of the pipelines to generic cells. k7_l1 contains LS2, the caches
# and the fetch. It has 16 instead of 512 sets here, and its check still takes an hour: k7_dcache alone gets 512. The tags of
# the L2 have 16 instead of 4096 sets. Needs a Yosys with read_slang.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
synth() {
    local log=work/synth_$1.log
    if "$YOSYS" -Q -p "read_slang --threads 1 $3 --top $1 -y src src/k7_pkg.sv src/$1.sv;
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
printf '%s\n' k7_core k7_event k7_debug k7_smm k7_msr k7_perf k7_useq k7_urom k7_sreg k7_prot k7_idiv k7_decode k7_predecode k7_scan k7_align1 k7_align2 k7_edec k7_mectl k7_int k7_idec k7_ffile \
    k7_icu k7_isched k7_ieu k7_agu k7_imul k7_l1 k7_dcache k7_ls1 k7_lru k7_walk k7_miss k7_tlb \
    k7_mtrr k7_wcb k7_unc k7_ecc k7_l2ram k7_l2 \
    k7_secc k7_fwdrx k7_conn k7_brx k7_btx k7_bprb k7_biu \
    k7_fpu k7_fmap k7_fsched k7_fregs k7_fstat k7_fmove k7_fadd k7_fmul k7_fest k7_fprem k7_fstore | grep -E "${PART:-.}" | xargs -P "$JOBS" -I{} \
    bash -c 'synth {} "$(case {} in k7_core|k7_decode|k7_int|k7_imul|k7_icu|k7_miss|k7_tlb|k7_dcache|k7_l1|k7_l2|k7_wcb|k7_fpu|k7_fregs|k7_fmul) ;; *) echo "synth; abc -g simple;" ;; esac)" "$(case {} in k7_l1) echo "-D F_SMALL" ;; k7_l2) echo "-D L2_SMALL" ;; esac)"'
