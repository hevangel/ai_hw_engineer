#!/bin/sh
# ATI VGA Wonder+ flow: inputs, lint, formal, synthesis, co-simulation and
# checks. usage: run_all.sh [WORK]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${1:-$ROOT/work}
PY=${PYTHON:-python3}
. "$ROOT/scripts/rtl_files.sh"
mkdir -p "$WORK/formal"
"$PY" "$ROOT/scripts/get_inputs.py" "$WORK"
"$PY" "$ROOT/../vga_wonder/scripts/get_tools.py" "$WORK"
echo "== lint"
# many register bytes have unused bits
verilator --lint-only -Wall -Wno-UNUSEDSIGNAL +define+ATI_VGA_EXT --top-module ati_vga_wonder_plus $VGA_SRCS $ATI_SRCS
for m in ati28800_regs ati_inport_mouse; do verilator --lint-only -Wall -Wno-UNUSEDSIGNAL --top-module $m "$ROOT/src/$m.sv"; done
echo "== formal"
if command -v yosys-abc >/dev/null 2>&1; then T="prove_pdr cover"; else T="prove_kind cover"; fi
(cd "$ROOT/formal" && sby -f --prefix "$WORK/formal/regs" ati28800_regs.sby $T) >"$WORK/formal/regs.log" 2>&1 || {
    tail -30 "$WORK/formal/regs.log"; exit 1; }
echo "PASS: $T, $(grep -c 'Reached cover statement' "$WORK/formal/regs.log") covers"
echo "== synthesis (memories black-boxed)"
M="$W/ati_vga_plane_ram.sv $V/vga_rom.sv $W/ati_vga_rom.sv"
R=$(for f in $VGA_SRCS $ATI_SRCS; do case " $(echo $M) " in *" $f "*) ;; *) echo "$f";; esac; done | tr '\n' ' ')
yosys -q -l "$WORK/synth.log" -p "
read_verilog -sv -DFORMAL $M
read_verilog -sv -DATI_VGA_EXT $R
blackbox *ati_vga_plane_ram* *vga_rom*
synth -flatten -top ati_vga_wonder_plus
check -assert
tee -o $WORK/synth_stat.txt stat
" >/dev/null
grep -E 'cells$|Number of cells' "$WORK/synth_stat.txt" | head -1
if grep -q 'Latch inferred' "$WORK/synth.log"; then echo "FAIL: latch inferred"; exit 1; fi
echo "== checks on the RTL card"
sh "$ROOT/scripts/build_cosim.sh" "$WORK"
"$PY" "$ROOT/scripts/check_card.py" "$WORK"
echo "== ATI DOS utilities on the RTL card"
"$PY" "$ROOT/scripts/check_dos.py" "$WORK"
echo "PASS: ATI VGA Wonder+ flow"
