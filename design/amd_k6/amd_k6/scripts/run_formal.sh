#!/usr/bin/env bash
# Proofs of the scheduler (its operand bus for any contents, its invariants by
# induction), of the store queue, the TLBs, the tags of the caches, the branch target cache, and of the bus
# unit against figure 44 of the data sheet. Each also needs a cover that can be reached.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work/formal
prove() {   # name, top, files, prove or cover, options of sat
    local log=work/formal/$1.log good="proven: SUCCESS\|no model found: SUCCESS"
    [ "$4" = prove ] || good="model found: FAIL"
    if timeout "${LIMIT:-1500}" "$YOSYS" -Q -p "read_slang --threads 1 -D FORMAL --top $2 src/k6_pkg.sv $3;
            hierarchy -check -auto-top; proc; flatten; opt_expr; delete -output w:cov %n; opt_clean -purge; memory_collect; async2sync; chformal -lower; memory_map; opt -full; opt_clean;
            sat -set-assumes $5" > "$log" 2>&1 && grep -q "$good" "$log"; then
        echo "PASS: $1"
    else
        tail -n 25 "$log"
        echo "FAIL: $1"
        return 1
    fi
}
export -f prove
export YOSYS
O="k6_operand_props|src/k6_operand.sv formal/k6_operand_props.sv"
Q="k6_sched|src/k6_operand.sv src/k6_sched.sv"
printf '%s\n' \
    "sched|$Q|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "sched-cover|$Q|cover|-seq ${COVER:-10} -prove cov 0 -falsify" \
    "operand|$O|prove|-seq 2 -verify -prove-asserts" \
    "storeq|k6_storeq|src/k6_storeq.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "storeq-cover|k6_storeq|src/k6_storeq.sv|cover|-seq 9 -prove cov 0 -falsify" \
    "tlb|k6_tlb -G SETS=2 -G BIG=2|src/k6_tlb.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "tlb-cover|k6_tlb -G SETS=8|src/k6_tlb.sv|cover|-seq 5 -prove cov 0 -falsify" \
    "dcache|k6_dcache -G SETS=8|src/k6_dcache.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "dcache-cover|k6_dcache -G SETS=8|src/k6_dcache.sv|cover|-seq 6 -prove cov 0 -falsify" \
    "icache|k6_icache -G SETS=8|src/k6_icache.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "icache-cover|k6_icache -G SETS=8|src/k6_icache.sv|cover|-seq 6 -prove cov 0 -falsify" \
    "itlb|k6_tlb -G SETS=8 -G WAYS=1|src/k6_tlb.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "biu|k6_biu|src/k6_biu.sv formal/k6_biu_props.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "biu-cover|k6_biu|src/k6_biu.sv formal/k6_biu_props.sv|cover|-seq 16 -prove cov 0 -falsify" \
    "operand-cover|$O|cover|-seq 1 -prove cov 0 -falsify" \
    "btc|k6_btc -G E=4|src/k6_btc.sv|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1" \
    "btc-cover|k6_btc -G E=4|src/k6_btc.sv|cover|-seq 5 -prove cov 0 -falsify" |
    xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; prove "${a[@]}"'
