#!/usr/bin/env bash
# Proofs of the scheduler (its operand bus for any contents, its invariants by
# induction), of the store queue, the TLBs, the tags of the caches, the branch target cache, and of the bus
# unit against figure 44 of the data sheet. Each also needs a cover that can be reached.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work/formal
. scripts/prove.sh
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
