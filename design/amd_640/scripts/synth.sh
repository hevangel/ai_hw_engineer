#!/bin/sh
# Generic Yosys synthesis of both chips and the stand-alone units.
# Usage: synth.sh [amd_640|amd_645]   (default: both)
# YOSYS overrides the binary; the repository pins Yosys 0.72 (see Dockerfile).
# -nofsm: Yosys 0.72 asserts inside fsm_expand on amd640_top.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$HERE/.." && pwd)
W=$HERE/work
mkdir -p "$W"
run() {
    top=$1; shift
    ${YOSYS:-yosys} -q -l "$W/synth_$top.log" -p "read_verilog -sv $*; synth -top $top -flatten -nofsm; check -assert; stat" ||
        { echo "synthesis of $top failed: $W/synth_$top.log" >&2; exit 1; }
    printf '%-18s %s cells, %s latches\n' "$top" \
        "$(awk '/Number of cells:/ {n=$4} / cells$/ {n=$1} END {print n}' "$W/synth_$top.log")" \
        "$(grep -c '\$_DLATCH_' "$W/synth_$top.log" || true)"
}
case ${1:-all} in
all|amd_640)
    N=$HERE/amd_640/src
    run amd640_top "$N"/*.sv
    run amd640_l2 "$N/amd640_l2.sv"
    ;;
esac
case ${1:-all} in
all|amd_645)
    S=$HERE/amd_645/src
    run amd645_top "$S"/*.sv "$D"/intel_8259/src/intel_8259.sv \
        "$D"/intel_8237/src/intel_8237.sv \
        "$D"/intel_8253_8254/src/intel_8253_8254.sv \
        "$D"/motorola_mc146818/src/motorola_mc146818.sv
    run amd645_udma_crc "$S/amd645_udma_crc.sv"
    ;;
esac
case ${1:-all} in
all)
    run amd640_socket7 "$HERE/src/amd640_socket7.sv"
    run amd640_chipset "$HERE"/src/*.sv "$HERE"/amd_640/src/*.sv \
        "$HERE"/amd_645/src/*.sv "$D"/intel_8259/src/intel_8259.sv \
        "$D"/intel_8237/src/intel_8237.sv \
        "$D"/intel_8253_8254/src/intel_8253_8254.sv \
        "$D"/motorola_mc146818/src/motorola_mc146818.sv
    ;;
esac
