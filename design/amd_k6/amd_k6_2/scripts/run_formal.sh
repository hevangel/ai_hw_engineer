#!/usr/bin/env bash
# Proofs of what the K6-2 adds or shares with other parameters: the scheduler with two multimedia pipelines, the operand
# bus, the TLBs with global pages, the bus unit with loose writes, and the write merge buffer. The parts that are the same
# in the K6 (store queue, caches, branch target cache) are proven by ../amd_k6/scripts/run_formal.sh.
set -eu
cd "$(dirname "$0")/../.."                        # some builds of Yosys see nothing outside of the current folder
. amd_k6/scripts/common.sh
WORK=amd_k6_2/work
export LIMIT=${LIMIT:-7200}                          # seconds for each proof. `sched` takes more than half an hour
PKG=amd_k6/src/k6_pkg.sv
mkdir -p "$WORK/formal"
. amd_k6/scripts/prove.sh
N=amd_k6_2/src
K=amd_k6/src
I="-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1"
Q="k6_sched -G TWO=1|$K/k6_operand.sv $K/k6_sched.sv"
printf '%s\n' \
    "sched|$Q|prove|$I" \
    "sched-cover|$Q|cover|-seq ${COVER:-10} -prove cov 0 -falsify" \
    "tlb|k6_tlb -G SETS=2 -G BIG=2 -G GLOBAL=1|$K/k6_tlb.sv|prove|$I" \
    "tlb-cover|k6_tlb -G SETS=8 -G GLOBAL=1|$K/k6_tlb.sv|cover|-seq 5 -prove cov 0 -falsify" \
    "itlb|k6_tlb -G SETS=8 -G WAYS=1 -G GLOBAL=1|$K/k6_tlb.sv|prove|$I" \
    "biu|k6_biu|$K/k6_biu.sv amd_k6/formal/k6_biu_props.sv|prove|$I" \
    "wmb|k6_wmb|$N/k6_wmb.sv|prove|$I" \
    "wmb-cover|k6_wmb|$N/k6_wmb.sv|cover|-seq 8 -prove cov 0 -falsify" |
    { if [ $# = 0 ]; then cat; else grep -E "^($(IFS="|"; echo "$*"))\|"; fi; } |      # or the proofs that are named
    xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; prove "${a[@]}"'
echo "PASS: formal"
