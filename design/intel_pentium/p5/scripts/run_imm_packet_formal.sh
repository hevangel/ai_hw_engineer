#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
P5_DIR=$(pwd)
YOSYS=${YOSYS:-yosys}
if ! command -v "$YOSYS" >/dev/null 2>&1; then
    echo "error: Yosys not found; set YOSYS=/path/to/yosys" >&2
    exit 127
fi

OUT="$P5_DIR/work/imm-packet-formal"
mkdir -p "$OUT/coverage" "$OUT/counterexamples" "$OUT/mutations"
rm -f "$OUT"/*.ys "$OUT"/*.log "$OUT/coverage"/* "$OUT/counterexamples"/* "$OUT/mutations"/*

BASELINE_FAILURES=0
BASELINE_PROOFS=0
COVERAGE_FAILURES=0
F7_TEST_BASELINE_PASS=0

run_proof() {
    name=$1
    decoder=$2
    family=$3
    group_mode=$4
    extra=${5:-}
    log="$OUT/$name.log"
    vcd="$OUT/counterexamples/$name.vcd"
    script="$OUT/$name.ys"
    cat > "$script" <<EOF
read_verilog -formal -sv "$decoder" src/p5_decode.sv formal/p5_imm_packet_props.sv
prep -top p5_imm_packet_props -flatten
chformal -lower
log "Universal packet proof: $name"
sat -seq 22 -set-assumes -set packet_family 2'b$family -set packet_group_mode 1'b$group_mode $extra -prove-asserts -dump_vcd "$vcd" -show packet_family -show packet_modrm -show packet_disp -show packet_immediate -show packet_start_pc -show packet_gaps -show packet_group_mode -show expected_length -show received -show byte_ready -show valid -show unsupported -show pc -show operand -show op -show length
EOF
    if ! "$YOSYS" -Q -s "$script" > "$log" 2>&1; then
        echo "ERROR: Yosys failed while running $name; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
    BASELINE_PROOFS=$((BASELINE_PROOFS + 1))
    if grep -q 'SAT proof finished - no model found: SUCCESS!' "$log"; then
        echo "PASS: $name"
        rm -f "$vcd"
    elif grep -q 'SAT proof finished - model found: FAIL!' "$log"; then
        BASELINE_FAILURES=$((BASELINE_FAILURES + 1))
        test -s "$vcd" || {
            echo "ERROR: $name failed without a counterexample VCD" >&2
            exit 2
        }
        echo "FAIL: $name (counterexample: $vcd)"
    else
        echo "ERROR: $name did not produce a recognized SAT result; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
}

run_cover() {
    name=$1
    family=$2
    group_mode=$3
    target=$4
    extra=$5
    log="$OUT/coverage/$name.log"
    vcd="$OUT/coverage/$name.vcd"
    script="$OUT/coverage/$name.ys"
    cat > "$script" <<EOF
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv formal/p5_imm_packet_props.sv
prep -top p5_imm_packet_props -flatten
chformal -lower
log "Named packet witness: $name"
sat -seq 22 -set-assumes -set packet_family 2'b$family -set packet_group_mode 1'b$group_mode $extra -set-at 18 $target 1 -dump_vcd "$vcd" -show packet_family -show packet_modrm -show packet_disp -show packet_immediate -show packet_gaps -show expected_length -show received -show valid -show unsupported -show pc -show operand -show length
EOF
    if ! "$YOSYS" -Q -s "$script" > "$log" 2>&1; then
        echo "ERROR: Yosys failed while generating $name; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
    if ! grep -q 'SAT solving finished - model found:' "$log" || ! test -s "$vcd"; then
        COVERAGE_FAILURES=$((COVERAGE_FAILURES + 1))
        echo "GAP: cover $name is unreachable with the current decoder; see $log"
    else
        echo "PASS: cover $name"
    fi
}

run_proof es-c6 src/p5_decode_length.sv 00 0
run_proof es-c7 src/p5_decode_length.sv 01 0
run_proof f6-test src/p5_decode_length.sv 10 0
run_proof f7-test src/p5_decode_length.sv 11 0
if grep -q 'SAT proof finished - no model found: SUCCESS!' "$OUT/f7-test.log"; then
    F7_TEST_BASELINE_PASS=1
fi
run_proof f6-valid-groups src/p5_decode_length.sv 10 1
run_proof f7-valid-groups src/p5_decode_length.sv 11 1
run_proof f6-not-memory-no-displacement src/p5_decode_length.sv 10 1 "-set packet_modrm 8'h10"
run_proof f7-not-memory-no-displacement src/p5_decode_length.sv 11 1 "-set packet_modrm 8'h10"
run_proof illegal-es-c6-extension src/p5_decode_length.sv 00 0 "-set packet_modrm 8'h0f -set packet_immediate 16'h0001"
run_proof illegal-es-c7-extension src/p5_decode_length.sv 01 0 "-set packet_modrm 8'h0f -set packet_immediate 16'h1234"

# Concrete witnesses keep the requested examples easy to inspect. Universal
# properties above still quantify over all r/m forms, displacements and data.
run_cover es-c6-07 00 0 cover_es_c6_07 "-set packet_modrm 8'h07 -set packet_disp 16'h0000 -set packet_immediate 16'h0001 -set packet_gaps 1'b0"
run_cover es-c7-seven-byte 01 0 cover_es_c7_seven "-set packet_modrm 8'h87 -set packet_disp 16'h1234 -set packet_immediate 16'h5678 -set packet_gaps 1'b1"
run_cover f6-test-memory 10 0 cover_f6_test_memory "-set packet_modrm 8'h06 -set packet_disp 16'h11eb -set packet_immediate 16'h0040 -set packet_gaps 1'b0"
run_cover f7-test-register 11 0 cover_f7_test_register "-set packet_modrm 8'hc6 -set packet_immediate 16'h000f -set packet_gaps 1'b1"
run_cover f6-negative-disp8 10 0 cover_negative_disp8 "-set packet_modrm 8'h46 -set packet_disp 16'h00ff -set packet_immediate 16'h0040 -set packet_gaps 1'b1"
run_cover illegal-c6-extension 00 0 cover_illegal_c6_extension "-set packet_modrm 8'h0f -set packet_immediate 16'h0001 -set packet_gaps 1'b0"
run_cover illegal-c7-extension 01 0 cover_illegal_c7_extension "-set packet_modrm 8'h0f -set packet_immediate 16'h1234 -set packet_gaps 1'b1"
run_cover f6-other-valid-group 10 1 cover_f6_other_group "-set packet_modrm 8'h10 -set packet_gaps 1'b0"
run_cover f7-other-valid-group 11 1 cover_f7_other_group "-set packet_modrm 8'h10 -set packet_gaps 1'b1"

# Mutation sources stay in ignored work/. The F7 /0 baseline is a control for
# both mutations, so any mutant failure has a known-good baseline reference.
python3 - "$P5_DIR/src/p5_decode.sv" "$P5_DIR/src/p5_decode_length.sv" "$OUT/mutations" <<'PY'
from pathlib import Path
import sys

decode = Path(sys.argv[1]).read_text()
length = Path(sys.argv[2]).read_text()
out = Path(sys.argv[3])
mutations = {
    "drop-packet.sv": (
        decode,
        "assign valid = !byte_ready && known;",
        "assign valid = 1'b0;",
    ),
    "wrong-f7-immediate-length.sv": (
        length,
        "else if (op == 8'hf7 && (operand[5:3] == 4 || operand[5:3] == 6))",
        "else if (op == 8'hf7 && (operand[5:3] == 0 || operand[5:3] == 4 || operand[5:3] == 6))",
    ),
}
for filename, (source, old, new) in mutations.items():
    if source.count(old) != 1:
        raise SystemExit(f"expected exactly one mutation point for {filename}: {old}")
    (out / filename).write_text(source.replace(old, new))
PY

run_mutation() {
    name=$1
    sources=$2
    script="$OUT/mutations/$name.ys"
    log="$OUT/mutations/$name.log"
    vcd="$OUT/mutations/$name.vcd"
    cat > "$script" <<EOF
read_verilog -formal -sv $sources formal/p5_imm_packet_props.sv
prep -top p5_imm_packet_props -flatten
chformal -lower
log "Expected counterexample: $name"
sat -seq 22 -set-assumes -set packet_family 2'b11 -set packet_group_mode 1'b0 -set packet_modrm 8'hc6 -set packet_immediate 16'h000f -prove-asserts -dump_vcd "$vcd" -show packet_family -show packet_modrm -show packet_immediate -show expected_length -show received -show valid -show unsupported -show operand -show length
EOF
    if ! "$YOSYS" -Q -s "$script" > "$log" 2>&1; then
        echo "ERROR: Yosys failed while running mutation $name; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
    if grep -q 'SAT proof finished - model found: FAIL!' "$log" && test -s "$vcd"; then
        echo "PASS: mutation rejected: $name ($vcd)"
    else
        echo "ERROR: mutation escaped the assertions: $name" >&2
        tail -60 "$log" >&2
        exit 2
    fi
}

if [ "$F7_TEST_BASELINE_PASS" -ne 1 ]; then
    echo "ERROR: cannot claim mutation sensitivity because the F7 /0 baseline control did not prove" >&2
    exit 2
fi
run_mutation drop-packet "src/p5_decode_length.sv $OUT/mutations/drop-packet.sv"
run_mutation wrong-f7-immediate-length "$OUT/mutations/wrong-f7-immediate-length.sv src/p5_decode.sv"

echo "Baseline universal proofs: $BASELINE_PROOFS; counterexamples: $BASELINE_FAILURES"
echo "Coverage goals: 9; unreachable goals: $COVERAGE_FAILURES; mutation counterexamples: 2"
echo "Artifacts: $OUT"
if [ "$BASELINE_FAILURES" -ne 0 ] || [ "$COVERAGE_FAILURES" -ne 0 ]; then
    echo "FAIL: decoder does not satisfy the immediate-packet assertions; inspect counterexamples above."
    exit 1
fi
echo "PASS: all immediate-packet proofs and mutation checks"
