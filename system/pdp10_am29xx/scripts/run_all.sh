#!/bin/sh
# Full regression: lint, build, every directed test against SIMH (needs
# SIMH_PDP10: the oracle build from scripts/build_simh_oracle.sh), DEC's
# KA10 diagnostics (scripts/run_diags.sh), the random-program sweep, then
# synthesis.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work"
sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/build_sim.sh"
O="python3 $SYSTEM/scripts/oracle.py"
for t in smoke jrst uuo user fp; do
  $O "$SYSTEM/tests/$t.s" | tail -1 | tee /dev/stderr | grep -q PASS
done
$O "$SYSTEM/tests/pi.s" --max 200000 | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/lpt.s" --lpt --max 100000 | tail -1 | tee /dev/stderr | grep -q PASS
# Paper tape: the program comes in by READ IN from a RIM10 tape.
python3 "$SYSTEM/scripts/pdp10asm.py" "$SYSTEM/tests/ptape.s" "$SYSTEM/work/ptape.img"
python3 "$SYSTEM/scripts/mkptape.py" "$SYSTEM/work/ptape.img" "$SYSTEM/work/ptape.ptr" --spare \
  --text 'Paper tape\r\n' --words 123456654321,777000000777,1,400000000000
$O "$SYSTEM/work/ptape.img" --readin "$SYSTEM/work/ptape.ptr" --max 300000 | tail -1 \
  | tee /dev/stderr | grep -q PASS
# DECtape: search, read, write and reverse read on unit 0; the tape images
# are compared too.
python3 "$SYSTEM/scripts/mkdtape.py" "$SYSTEM/work/dtape.dt" >/dev/null
$O "$SYSTEM/tests/dtape.s" --dt "$SYSTEM/work/dtape.dt" --max 300000 | tail -1 \
  | tee /dev/stderr | grep -q PASS
# Console address switches at TGT (2000): ADDRESS BREAK on data fetch,
# write and instruction fetch; ADDRESS STOP on fetch and write (20 stops,
# then the HALT) and on data fetch (14 continues, ending in the repeated
# stop at ILDB's second pass, as SIMH).
for c in 11 05 21; do
  $O "$SYSTEM/tests/abrk.s" --as 2000 --acond $c | tail -1 | tee /dev/stderr | grep -q PASS
done
$O "$SYSTEM/tests/abrk.s" --as 2000 --acond 26 --cont 20 | tail -1 | tee /dev/stderr | grep -q PASS
$O "$SYSTEM/tests/abrk.s" --as 2000 --acond 12 --cont 14 | tail -1 | tee /dev/stderr | grep -q PASS
# RP10 disk on the DF10 channel, an RP03 pack on drive 0: seeks, transfers
# from channel programs, the error conditions and missing core (64K); the
# pack images are compared too.
python3 "$SYSTEM/scripts/mkdisk.py" "$SYSTEM/work/dpk.dp" >/dev/null
$O "$SYSTEM/tests/dpk.s" --dp "$SYSTEM/work/dpk.dp" --memk 64 --check 100-101 \
  --check 3000-3177 --check 4000-4377 --check 5000-6777 --max 25000 | tail -1 \
  | tee /dev/stderr | grep -q PASS
sh "$SYSTEM/scripts/run_diags.sh"
sh "$SYSTEM/scripts/run_fuzz.sh" 200 400
sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
