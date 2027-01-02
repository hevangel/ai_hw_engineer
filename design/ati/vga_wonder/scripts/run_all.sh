#!/bin/sh
# ATI VGA Wonder flow: inputs, lint, formal, synthesis, ROM mode checks,
# co-simulation build and frame checks. usage: run_all.sh [WORK]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${1:-$ROOT/work}
PY=${PYTHON:-python3}
. "$ROOT/scripts/rtl_files.sh"
mkdir -p "$WORK/formal"
"$PY" "$ROOT/scripts/get_inputs.py" "$WORK"
"$PY" "$ROOT/scripts/get_tools.py" "$WORK"
echo "== lint"
verilator --lint-only -Wall --top-module ati18800_regs "$ROOT/src/ati18800_regs.sv"
# many register bytes have unused bits
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL +define+ATI_VGA_EXT --top-module ati_vga_wonder $VGA_SRCS $ATI_SRCS
for m in ati_vga_scan ati_vga_mouse; do verilator --lint-only -Wall -Wno-UNUSEDSIGNAL --top-module $m "$ROOT/src/$m.sv"; done
echo "== formal"
if command -v yosys-abc >/dev/null 2>&1; then T="prove_pdr cover"; else T="prove_kind cover"; fi
(cd "$ROOT/formal" && sby -f --prefix "$WORK/formal/regs" ati18800_regs.sby $T) >"$WORK/formal/regs.log" 2>&1 || {
    tail -30 "$WORK/formal/regs.log"; exit 1; }
echo "PASS: $T, $(grep -c 'Reached cover statement' "$WORK/formal/regs.log") covers"
echo "== synthesis (memories black-boxed)"
M="$ROOT/src/ati_vga_plane_ram.sv $ROOT/../../ibm_vga/src/vga_rom.sv $ROOT/src/ati_vga_rom.sv"
R=$(for f in $VGA_SRCS $ATI_SRCS; do case " $(echo $M) " in *" $f "*) ;; *) echo "$f";; esac; done | tr '\n' ' ')
yosys -q -l "$WORK/synth.log" -p "
read_verilog -sv -DFORMAL $M
read_verilog -sv -DATI_VGA_EXT $R
blackbox ati_vga_plane_ram vga_rom ati_vga_rom
synth -flatten -top ati_vga_wonder
check -assert
tee -o $WORK/synth_stat.txt stat
" >/dev/null
grep -E 'cells$|Number of cells' "$WORK/synth_stat.txt" | head -1
if grep -q 'Latch inferred' "$WORK/synth.log"; then echo "FAIL: latch inferred"; exit 1; fi
echo "== ROM mode checks"
"$PY" "$ROOT/scripts/check_modes.py" "$WORK/inputs/vgawonder_v3.bin" | tail -1
echo "== frame checks on the RTL card"
sh "$ROOT/scripts/build_cosim.sh" "$WORK"
"$PY" "$ROOT/scripts/check_frames.py" "$WORK/inputs/vgawonder_v3.bin" "$WORK/cosim/libvgaw.so"
echo "== timing and bus mouse on the RTL card"
"$PY" "$ROOT/scripts/check_timing.py" "$WORK/inputs/vgawonder_v3.bin" "$WORK/cosim/libvgaw.so"
"$PY" "$ROOT/scripts/check_mouse.py" "$WORK/inputs/vgawonder_v3.bin" "$WORK/cosim/libvgaw.so"
echo "== ATI DOS utilities on the RTL card"
"$PY" "$ROOT/scripts/check_dos.py" "$WORK"
echo "== IBM VGA core tests with ATI_VGA_EXT"
sh "$ROOT/scripts/check_core_compat.sh" "$WORK" >"$WORK/compat.out" 2>&1 || {
    tail -30 "$WORK/compat.out"; exit 1; }
tail -1 "$WORK/compat.out"
echo "PASS: ATI VGA Wonder flow"
