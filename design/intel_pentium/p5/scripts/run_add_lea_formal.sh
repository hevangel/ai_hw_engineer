#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
P5_DIR=$(pwd)
YOSYS=${YOSYS:-yosys}
if ! command -v "$YOSYS" >/dev/null 2>&1; then
    echo "error: Yosys not found; set YOSYS=/path/to/yosys" >&2
    exit 127
fi

OUT="$P5_DIR/work/add-lea-formal"
mkdir -p "$OUT/coverage" "$OUT/counterexamples" "$OUT/mutations"
rm -f "$OUT"/*.ys "$OUT"/*.log "$OUT/coverage"/* "$OUT/counterexamples"/* "$OUT/mutations"/*

PROOF_FAILURES=0
COVERAGE_FAILURES=0
PROOF_COUNT=0

run_proof() {
    name=$1
    lea=$2
    script="$OUT/$name.ys"
    log="$OUT/$name.log"
    vcd="$OUT/counterexamples/$name.vcd"
    cat > "$script" <<EOF
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv formal/p5_add_lea_props.sv
prep -top p5_add_lea_props -flatten
chformal -lower
log "Universal 22-cycle ADD/LEA packet and offset proof: $name"
sat -seq 22 -set-assumes -set packet_is_lea 1'b$lea -prove-asserts -dump_vcd "$vcd" -show packet_is_lea -show packet_modrm -show packet_disp -show packet_immediate -show packet_start_pc -show packet_gaps -show displacement_bytes -show expected_length -show accepted_bytes -show byte_ready -show valid -show unsupported -show pc -show op -show operand -show length -show stack -show offset -show address -show expected_stack -show expected_offset -show expected_address
EOF
    if ! "$YOSYS" -Q -s "$script" > "$log" 2>&1; then
        echo "ERROR: Yosys failed while running $name; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
    PROOF_COUNT=$((PROOF_COUNT + 1))
    if grep -q 'SAT proof finished - no model found: SUCCESS!' "$log"; then
        echo "PASS: $name"
        rm -f "$vcd"
    elif grep -q 'SAT proof finished - model found: FAIL!' "$log"; then
        PROOF_FAILURES=$((PROOF_FAILURES + 1))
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
    lea=$2
    target=$3
    extra=${4:-}
    script="$OUT/coverage/$name.ys"
    log="$OUT/coverage/$name.log"
    vcd="$OUT/coverage/$name.vcd"
    cat > "$script" <<EOF
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv formal/p5_add_lea_props.sv
prep -top p5_add_lea_props -flatten
chformal -lower
log "Reachable packet witness: $name"
sat -seq 22 -set-assumes -set packet_is_lea 1'b$lea $extra -set-at 18 $target 1 -dump_vcd "$vcd" -show packet_is_lea -show packet_modrm -show packet_disp -show packet_immediate -show packet_gaps -show expected_length -show accepted_bytes -show valid -show unsupported -show pc -show op -show operand -show length -show stack -show offset -show address
EOF
    if ! "$YOSYS" -Q -s "$script" > "$log" 2>&1; then
        echo "ERROR: Yosys failed while generating $name; see $log" >&2
        tail -60 "$log" >&2
        exit 2
    fi
    if ! grep -q 'SAT solving finished - model found:' "$log" || ! test -s "$vcd"; then
        COVERAGE_FAILURES=$((COVERAGE_FAILURES + 1))
        echo "GAP: cover $name is unreachable; see $log"
    else
        echo "PASS: cover $name"
    fi
}

run_proof add-83-0 0
run_proof lea-8d-r 1

# Named source witnesses. Each cover must reach the packet-complete checkpoint
# at cycle 18, after input gaps (where requested) and output backpressure.
run_cover add-bp-disp8-imm8 0 cover_add_bp_imm8 "-set packet_modrm 8'h46 -set packet_disp 16'h00e8 -set packet_immediate 8'h08 -set packet_start_pc 32'h0001d957 -set bp 16'h153e -set ss_base 32'h00015f30 -set ds_base 32'h00020000 -set packet_gaps 1'b0"
run_cover add-negative-imm8 0 cover_add_negative_imm8 "-set packet_modrm 8'h46 -set packet_disp 16'h00e8 -set packet_immediate 8'hff -set bp 16'h153e -set ss_base 32'h00015f30 -set ds_base 32'h00020000 -set packet_gaps 1'b1"
run_cover lea-bp-ea 1 cover_lea_bp_ea "-set packet_modrm 8'h46 -set packet_disp 16'h00ea -set bp 16'h14ea -set ss_base 32'h00015f30 -set ds_base 32'h00020000 -set packet_gaps 1'b1"
run_cover lea-bp-sp 1 cover_lea_bp_sp "-set packet_modrm 8'h46 -set packet_disp 16'h00f2 -set bp 16'h14ea -set ss_base 32'h00015f30 -set ds_base 32'h00020000 -set packet_gaps 1'b0"
run_cover lea-direct-disp16 1 cover_lea_direct "-set packet_modrm 8'h0e -set packet_disp 16'h1234 -set ds_base 32'h00015f30 -set ss_base 32'h00020000 -set packet_gaps 1'b0"
run_cover lea-offset-wrap 1 cover_lea_wrap "-set packet_modrm 8'h47 -set packet_disp 16'h0001 -set bx 16'hffff -set ds_base 32'h00015f30 -set ss_base 32'h00020000 -set packet_gaps 1'b1"
run_cover register-add-negative-imm8 0 cover_register_add "-set packet_modrm 8'hc0 -set packet_immediate 8'h80 -set packet_gaps 1'b0"
run_cover register-lea-rejected 1 cover_register_lea_rejected "-set packet_modrm 8'hc0 -set packet_gaps 1'b1"
run_cover contiguous-input 0 cover_contiguous_input "-set packet_modrm 8'hc0 -set packet_immediate 8'h7f -set packet_gaps 1'b0"
run_cover gapped-input 1 cover_gapped_input "-set packet_modrm 8'h46 -set packet_disp 16'h00ea -set bp 16'h14ea -set packet_gaps 1'b1"

# Mutation sources live only under ignored work/. The first removes every
# legal packet completion; the second zero-extends a negative disp8.
python3 - "$P5_DIR/src/p5_decode.sv" "$P5_DIR/src/p5_ea16.sv" "$OUT/mutations" <<'PY'
from pathlib import Path
import sys

decode_source = Path(sys.argv[1]).read_text()
ea_source = Path(sys.argv[2]).read_text()
out = Path(sys.argv[3])
mutations = {
    "drop-packet.sv": (decode_source, "assign valid = !byte_ready && known;", "assign valid = 1'b0;"),
    "unsigned-disp8.sv": (ea_source, "origin + {{8{disp[7]}}, disp[7:0]}", "origin + {8'b0, disp[7:0]}"),
}
for filename, (source, old, new) in mutations.items():
    if source.count(old) != 1:
        raise SystemExit(f"expected exactly one mutation point for {filename}: {old}")
    (out / filename).write_text(source.replace(old, new))
PY

run_mutation() {
    name=$1
    sources=$2
    lea=$3
    extra=$4
    script="$OUT/mutations/$name.ys"
    log="$OUT/mutations/$name.log"
    vcd="$OUT/mutations/$name.vcd"
    cat > "$script" <<EOF
read_verilog -formal -sv $sources formal/p5_add_lea_props.sv
prep -top p5_add_lea_props -flatten
chformal -lower
log "Expected counterexample: $name"
sat -seq 22 -set-assumes -set packet_is_lea 1'b$lea $extra -prove-asserts -dump_vcd "$vcd" -show packet_is_lea -show packet_modrm -show packet_disp -show packet_immediate -show expected_length -show accepted_bytes -show valid -show unsupported -show operand -show length -show expected_offset -show offset -show expected_address -show address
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

run_mutation drop-packet "src/p5_decode_length.sv $OUT/mutations/drop-packet.sv src/p5_ea16.sv" 0 "-set packet_modrm 8'hc0 -set packet_immediate 8'h80 -set packet_gaps 1'b0"
run_mutation unsigned-disp8 "src/p5_decode_length.sv src/p5_decode.sv $OUT/mutations/unsigned-disp8.sv" 1 "-set packet_modrm 8'h46 -set packet_disp 16'h00ff -set bp 16'h7416 -set ss_base 32'h00010000 -set ds_base 32'h00020000"

echo "Universal proofs: $PROOF_COUNT; counterexamples: $PROOF_FAILURES"
echo "Reachable witnesses: 10; unreachable: $COVERAGE_FAILURES; mutation counterexamples: 2"
echo "Artifacts: $OUT"
if [ "$PROOF_FAILURES" -ne 0 ] || [ "$COVERAGE_FAILURES" -ne 0 ]; then
    echo "FAIL: baseline ADD/LEA assertions or required witnesses failed."
    exit 1
fi
echo "PASS: ADD/LEA packet, offset, witness, and mutation checks"
