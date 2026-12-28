#!/usr/bin/env bash
# Generic synthesis of the units that differ from the K6's and of the whole chip without its pads, as Model 8/[7:0] and
# 8/[F:8]. Needs a Yosys with read_slang. See ../../amd_k6/scripts/run_synth.sh for `check` and `scc`.
set -eu
cd "$(dirname "$0")/../.."                        # some builds of Yosys see nothing outside of the current folder
. amd_k6/scripts/common.sh
mkdir -p amd_k6_2/work
synth() {   # top, its parameters (- for none), command that checks it
    local file=amd_k6/src/$1.sv log=amd_k6_2/work/synth_$1${2//[^0-9]/}.log
    [ -f "$file" ] || file=amd_k6_2/src/$1.sv
    [ "$2" = - ] && set -- "$1" "" "$3"
    if "$YOSYS" -Q -p "read_slang --threads 1 --top $1 ${2:+-G $2} -y amd_k6/src -y amd_k6_2/src amd_k6/src/k6_pkg.sv $file;
            hierarchy -check -auto-top; proc; opt_expr; opt_clean; $3;
            select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr; stat" > "$log" 2>&1; then
        echo "PASS: synthesis of $1 $2"
    else
        tail -n 30 "$log"
        echo "FAIL: synthesis of $1 $2"
        return 1
    fi
}
export -f synth
export YOSYS
{
    for gen in 1 2; do
        echo "k6_chip|GEN=$gen|scc -expect 0"
        for top in k6_exec k6_sys k6_lsu k6_mem k6_fetch; do echo "$top|GEN=$gen|check -assert"; done
    done
    echo "k6_decode|M8=1|check -assert"
    echo "k6_tlb|GLOBAL=1|check -assert"
    for top in k6_wmb k6_mmx2 k6_3dnow_alu k6_3dnow_mul k6_2_bsr; do echo "$top|-|check -assert"; done
} | xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; synth "${a[@]}"'
echo "PASS: synthesis"
