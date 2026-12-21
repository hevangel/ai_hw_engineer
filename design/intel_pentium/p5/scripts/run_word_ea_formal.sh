#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
P5_DIR=$(pwd)
YOSYS=${YOSYS:-yosys}
if ! command -v "$YOSYS" >/dev/null 2>&1; then
    echo "error: Yosys not found; set YOSYS=/path/to/yosys" >&2
    exit 127
fi

OUT="$P5_DIR/work/word-ea-formal"
mkdir -p "$OUT/coverage" "$OUT/mutations"
rm -f "$OUT"/*.vcd "$OUT"/*.log "$OUT"/*.ys "$OUT/coverage"/*.vcd "$OUT/mutations"/*.vcd

cat > "$OUT/formal.ys" <<EOF
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv src/p5_ea16.sv formal/p5_word_ea_props.sv
prep -top p5_word_ea_props -flatten
chformal -lower
log "Universal assertions: 16-cycle bounded decode-to-EA proof"
sat -seq 16 -set-assumes -prove-asserts -verify
EOF

# Reach all 32 ModR/M encodings (mode/rm, with reg=0) for each opcode. The
# assertions above quantify over every ModR/M byte, including every reg field.
for opcode in 01 29; do
    for mode in 0 1 2 3; do
        for rm in 0 1 2 3 4 5 6 7; do
            modrm=$((mode * 64 + rm))
            hex=$(printf '%02x' "$modrm")
            cat >> "$OUT/formal.ys" <<EOF
log "Reachability opcode=$opcode mode=$mode rm=$rm ModR/M=0x$hex"
sat -seq 16 -set-assumes -set packet_opcode 8'h$opcode -set packet_modrm 8'h$hex -set-at 13 cover_packet_complete 1 -dump_vcd $OUT/coverage/op$opcode-mode$mode-rm$rm.vcd
EOF
        done
    done
done

# Named Sol 1 examples and edge cases, each with deliberately distinct bases.
cat >> "$OUT/formal.ys" <<EOF
log "Sol 1 ADD [BP+6],SI: SS:741c -> 1741c"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h76 -set packet_disp 16'h0006 -set bp 16'h7416 -set si 16'h0030 -set ss_base 32'h00010000 -set ds_base 32'h00020000 -set-at 13 cover_add_bp_si 1 -dump_vcd $OUT/coverage/add-bp-si.vcd
log "Sol 1 ADD [11d0],SI: DS:11d0 -> 17100"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h36 -set packet_disp 16'h11d0 -set ds_base 32'h00015f30 -set ss_base 32'h00010000 -set-at 13 cover_add_direct 1 -dump_vcd $OUT/coverage/add-direct.vcd
log "Sol 1 SUB [BP+8],SI: SS:741e -> 1741e"
sat -seq 16 -set-assumes -set packet_opcode 8'h29 -set packet_modrm 8'h76 -set packet_disp 16'h0008 -set bp 16'h7416 -set ss_base 32'h00010000 -set-at 13 cover_sub_bp_disp 1 -dump_vcd $OUT/coverage/sub-bp-disp.vcd
log "Negative disp8 -1 from BP=7416 produces offset 7415"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h46 -set packet_disp 16'h00ff -set bp 16'h7416 -set ss_base 32'h00010000 -set-at 13 cover_negative_disp 1 -dump_vcd $OUT/coverage/negative-disp8.vcd
log "Effective offset BX+disp8 wraps ffff+1 to 0000 before DS-base addition"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h47 -set packet_disp 16'h0001 -set bx 16'hffff -set ds_base 32'h00010000 -set-at 13 cover_offset_wrap 1 -dump_vcd $OUT/coverage/offset-wrap.vcd
EOF

# Mutants live only in ignored work/. These checks prove that the reference
# assertions reject an incorrect BP segment and an unsigned disp8 expansion.
python3 - "$P5_DIR/src/p5_ea16.sv" "$OUT/mutations" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()
out = Path(sys.argv[2])
mutations = {
    "wrong-segment.sv": (
        "stack ? ss_base : ds_base",
        "stack ? ds_base : ss_base",
    ),
    "unsigned-disp8.sv": (
        "{{8{disp[7]}}, disp[7:0]}",
        "{8'b0, disp[7:0]}",
    ),
}
for filename, (old, new) in mutations.items():
    if source.count(old) != 1:
        raise SystemExit(f"expected exactly one mutation point: {old}")
    (out / filename).write_text(source.replace(old, new))
PY

cat >> "$OUT/formal.ys" <<EOF
design -reset
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv $OUT/mutations/wrong-segment.sv formal/p5_word_ea_props.sv
prep -top p5_word_ea_props -flatten
chformal -lower
log "Expected counterexample: wrong BP segment selection"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h76 -set packet_disp 16'h0006 -set bp 16'h7416 -set ss_base 32'h00010000 -set ds_base 32'h00020000 -prove-asserts -dump_vcd $OUT/mutations/wrong-segment.vcd -show packet_opcode -show packet_modrm -show packet_disp -show bp -show ss_base -show ds_base -show stack -show offset -show address -show expected_stack -show expected_offset -show expected_address
design -reset
read_verilog -formal -sv src/p5_decode_length.sv src/p5_decode.sv $OUT/mutations/unsigned-disp8.sv formal/p5_word_ea_props.sv
prep -top p5_word_ea_props -flatten
chformal -lower
log "Expected counterexample: zero-extended negative disp8"
sat -seq 16 -set-assumes -set packet_opcode 8'h01 -set packet_modrm 8'h46 -set packet_disp 16'h00ff -set bp 16'h7416 -set ss_base 32'h00010000 -set ds_base 32'h00020000 -prove-asserts -dump_vcd $OUT/mutations/unsigned-disp8.vcd -show packet_opcode -show packet_modrm -show packet_disp -show bp -show ss_base -show ds_base -show stack -show offset -show address -show expected_stack -show expected_offset -show expected_address
EOF

if ! "$YOSYS" -Q -s "$OUT/formal.ys" > "$OUT/run.log" 2>&1; then
    tail -80 "$OUT/run.log" >&2
    exit 1
fi

if ! grep -q 'SAT proof finished - no model found: SUCCESS!' "$OUT/run.log"; then
    echo "error: universal assertion proof did not report success" >&2
    exit 1
fi
coverage_count=$(find "$OUT/coverage" -maxdepth 1 -name 'op*.vcd' -type f | wc -l | tr -d ' ')
if [ "$coverage_count" -ne 64 ]; then
    echo "error: expected 64 reachable opcode/mode/rm witnesses, found $coverage_count" >&2
    exit 1
fi
for witness in add-bp-si add-direct sub-bp-disp negative-disp8 offset-wrap; do
    test -s "$OUT/coverage/$witness.vcd" || {
        echo "error: missing reachable witness $witness" >&2
        exit 1
    }
done
mutation_failures=$(grep -c 'SAT proof finished - model found: FAIL!' "$OUT/run.log" || true)
if [ "$mutation_failures" -ne 2 ]; then
    echo "error: expected both deliberate mutants to fail, observed $mutation_failures" >&2
    tail -80 "$OUT/run.log" >&2
    exit 1
fi
test -s "$OUT/mutations/wrong-segment.vcd"
test -s "$OUT/mutations/unsigned-disp8.vcd"

echo "PASS: bounded decode/EA assertions, 64 opcode/mode/rm witnesses, 5 named witnesses, 2 mutation counterexamples"
echo "Artifacts: $OUT"
