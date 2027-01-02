#!/usr/bin/env bash
# Proofs of SCAN, ALIGN1, ICU, future file and integer queues (formal plan). Each also needs a cover that can be reached.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work/formal
. scripts/prove.sh
I="-verify -tempinduct -prove-asserts -seq 1 -maxsteps 1"
{
    for i in 4 5 0 1 2 3; do echo "align-$i|k7_align1 -D F_PART=$i|src/k7_align1.sv|prove|$I"; done
    echo "scan|k7_scan|src/k7_scan.sv|prove|$I"
    echo "scan-cover|k7_scan|src/k7_scan.sv|cover|-seq 5 -prove cov 0 -falsify"
    echo "align-cover|k7_align1 -D F_PART=5|src/k7_align1.sv|cover|-seq 5 -prove cov 0 -falsify"
    # With three lines and three registers
    for m in k7_icu-{0..8} k7_isched-{0..6} k7_ffile-{0..4}; do
        echo "$m|${m%-*} -D F_SMALL -D F_PART=${m#*-}|src/${m%-*}.sv|prove|$I"
    done
    L="src/k7_lru.sv src/k7_tags.sv"
    echo "lru|k7_lru -D F_LRU|src/k7_lru.sv|prove|$I"
    echo "lru-cover|k7_lru -D F_LRU|src/k7_lru.sv|cover|-seq 5 -prove cov 0 -falsify"
    for i in 0 1; do echo "ls2-$i|k7_ls2 -D F_PART=$i|src/k7_ls2.sv|step|-verify -prove-asserts"; done
    echo "ls2-cover|k7_ls2 -D F_PART=0|src/k7_ls2.sv|step-cover|-prove cov 0 -falsify"
    echo "ls2-order|k7_ls2 -D F_ORDER|src/k7_ls2.sv|step|-verify -prove-asserts"
    echo "ls2-order-cover|k7_ls2 -D F_ORDER|src/k7_ls2.sv|step-cover|-prove cov 0 -falsify"
    for i in 0 1 2; do echo "tlb-$i|k7_tlb -D F_SMALL -D F_PART=$i -G SMALL=4|$L src/k7_tlb.sv|prove|$I"; done
    echo "tlb-3|k7_tlb -D F_SMALL -D F_PART=3 -G SMALL=4|$L src/k7_tlb.sv|step|-verify -prove-asserts"
    echo "tlb-cover|k7_tlb -D F_SMALL -D F_PART=0 -G SMALL=4|$L src/k7_tlb.sv|cover|-seq 7 -prove cov 0 -falsify"
    echo "dcache|k7_dcache -D F_SMALL|$L src/k7_dcache.sv|prove|$I"
    echo "dcache-cover|k7_dcache -D F_SMALL|$L src/k7_dcache.sv|cover|-seq 5 -prove cov 0 -falsify"
    echo "ecc|k7_ecc|src/k7_ecc.sv|prove|-verify -prove-asserts"
    echo "ecc-cover|k7_ecc|src/k7_ecc.sv|cover|-prove cov 0 -falsify"
    echo "secc|k7_secc|src/k7_secc.sv|prove|-verify -prove-asserts"
    echo "secc-cover|k7_secc|src/k7_secc.sv|cover|-prove cov 0 -falsify"
    for m in conn btx bprb; do echo "$m|k7_$m|src/k7_$m.sv|prove|$I"; done
    for i in {0..26}; do echo "biu-$i|k7_biu -D F_PART=$i|src/k7_biu.sv|prove|$I"; done
    echo "conn-cover|k7_conn|src/k7_conn.sv|cover|-seq 90 -prove cov 0 -falsify"
    echo "btx-cover|k7_btx|src/k7_btx.sv|cover|-seq 9 -prove cov 0 -falsify"
    echo "bprb-cover|k7_bprb|src/k7_bprb.sv|cover|-seq 14 -prove cov 0 -falsify"
    echo "biu-cover|k7_biu -D F_PART=0|src/k7_biu.sv|cover|-seq 9 -prove cov 0 -falsify"
    for i in {0..7}; do echo "wcb-$i|k7_wcb -D F_PART=$i|src/k7_wcb.sv|prove|$I"; done
    echo "wcb-cover|k7_wcb|src/k7_wcb.sv|cover|-seq 9 -prove cov 0 -falsify"
    echo "fsched|k7_fsched -D F_SMALL|src/k7_fsched.sv|prove|$I"
    echo "fsched-bus|k7_fsched -D F_SMALL -D F_BUS|src/k7_fsched.sv|step|-verify -prove-asserts"
    echo "fstat-reset|k7_fstat -D F_SMALL|src/k7_fstat.sv|prove|-seq 2 -verify -prove-asserts"
    for i in 0 1 2; do echo "fstat-$i|k7_fstat -D F_SMALL -D F_PART=$i|src/k7_fstat.sv|step|-verify -prove-asserts"; done
    echo "fstat-step-cover|k7_fstat -D F_SMALL -D F_PART=0|src/k7_fstat.sv|step-cover|-prove cov 0 -falsify"
    for m in fstat:3 fsched:12; do echo "${m%:*}-cover|k7_${m%:*} -D F_SMALL|src/k7_${m%:*}.sv|cover|-seq ${m#*:} -prove cov 0 -falsify"; done
    for m in debug event msr miss; do echo "$m|k7_$m|src/k7_$m.sv|prove|$I"; done
    for m in debug:4 event:14 msr:12 miss:5; do echo "${m%:*}-cover|k7_${m%:*}|src/k7_${m%:*}.sv|cover|-seq ${m#*:} -prove cov 0 -falsify"; done
    for m in k7_ffile k7_icu k7_isched; do echo "$m-cover|$m -D F_SMALL|src/$m.sv|cover|-seq 9 -prove cov 0 -falsify"; done
} | grep -E "${PART:-.}" | xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; prove "${a[@]}"'
