#!/usr/bin/env bash
# Proofs of SCAN and ALIGN1 (formal plan). Each also needs a cover that can be reached.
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
} | xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; prove "${a[@]}"'
