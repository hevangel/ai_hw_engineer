#!/usr/bin/env bash
# Generic synthesis of each larger unit and of the whole chip without its pads. Needs a Yosys with read_slang.
# On the two cache arrays, and the chip that contains them, `check` does not
# finish; there `scc` looks for combinational loops, and lint for drivers.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work
synth() {   # top, command that checks it
    local log=work/synth_$1.log
    if "$YOSYS" -Q -p "read_slang --threads 1 --top $1 -y src src/k6_pkg.sv src/$1.sv;
            hierarchy -check -top $1; proc; opt_expr; opt_clean; $2;
            select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr; stat" > "$log" 2>&1; then
        echo "PASS: synthesis of $1"
    else
        tail -n 30 "$log"
        echo "FAIL: synthesis of $1"
        return 1
    fi
}
export -f synth
export YOSYS
{
    for top in k6_chip k6_dcache k6_icache; do echo "$top scc -expect 0"; done
    for top in k6_bist k6_clkgate k6_bsr k6_tap k6_bpred k6_btc k6_predecode k6_decode k6_exec k6_mmx k6_fpu k6_useq k6_sys k6_tlb k6_storeq k6_lsu k6_mem k6_fetch k6_events k6_debug k6_biu k6_pins; do echo "$top check -assert"; done
} | xargs -P "$JOBS" -I{} bash -c 'a="{}"; synth "${a%% *}" "${a#* }"'
