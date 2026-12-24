#!/usr/bin/env bash
# Proofs of the scheduler: its operand bus for any contents, and its invariants
# by induction. Each also needs a cover that can be reached.
set -eu
cd "$(dirname "$0")/.."
. scripts/common.sh
mkdir -p work/formal
prove() {   # name, top, files, prove or cover, options of sat
    local log=work/formal/$1.log good="proven: SUCCESS\|no model found: SUCCESS"
    [ "$4" = prove ] || good="model found: FAIL"
    if timeout "${LIMIT:-1500}" "$YOSYS" -Q -p "read_slang --threads 1 -D FORMAL --top $2 src/k6_pkg.sv $3;
            prep -flatten -top $2; async2sync; chformal -lower; memory_map; opt -full; opt_clean;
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
    "sched|$Q|prove|-verify -tempinduct -prove-asserts -seq 1 -maxsteps 2" \
    "sched-cover|$Q|cover|-seq ${COVER:-10} -prove cov 0 -falsify" \
    "operand|$O|prove|-seq 2 -verify -prove-asserts" \
    "operand-cover|$O|cover|-seq 1 -prove cov 0 -falsify" |
    xargs -P "$JOBS" -d '\n' -I{} bash -c 'IFS="|" read -r -a a <<< "{}"; prove "${a[@]}"'
