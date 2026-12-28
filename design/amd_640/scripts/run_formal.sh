#!/bin/sh
# Unbounded proofs and cover reachability. Usage: run_formal.sh [amd_640|amd_645]
# SBY may name the sby command (default: sby).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"

# The SEC-DED proof is linear algebra that SMT solvers do badly on; Yosys's
# own SAT pass closes it (about two minutes).
case ${1:-amd_640} in
amd_640)
    ( cd "$HERE/amd_640/formal" && ${YOSYS:-yosys} -q -p "
        read_verilog -sv -formal ../src/amd640_ecc.sv amd640_ecc_props.sv
        prep -top amd640_ecc_props -flatten
        chformal -lower; chformal -cover -remove; opt -full
        sat -prove-asserts -set-assumes -verify" ) > "$W/ecc_sat.log" 2>&1 ||
        { echo "ECC proof FAILED: $W/ecc_sat.log" >&2; exit 1; }
    echo "amd640_ecc: SAT proof PASS"
    ;;
esac
for chip in ${1:-amd_640 amd_645}; do
    name=amd$(echo "${chip#amd_}")
    for cfg in "$name" "${name}_cover"; do
        ( cd "$HERE/$chip/formal" && ${SBY:-sby} -f --prefix "$W/$cfg" "$cfg.sby" ) |
            grep -E "DONE \(" | sed "s|^.*\[$W/||"
    done
    ! grep -L "^PASS" "$W/$name"*_*/status 2>/dev/null | grep -q . ||
        { echo "formal FAIL for $chip" >&2; exit 1; }
done
