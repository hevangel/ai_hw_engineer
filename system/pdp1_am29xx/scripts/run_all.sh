#!/bin/sh
# Full local regression: lint, rebuild, every directed test, synthesis.
# The SIMH oracle comparison runs in its own pinned container; see the report.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/work"
cd "$ROOT"

sh "$SYSTEM/scripts/run_lint.sh"
sh "$SYSTEM/scripts/build_sim.sh"

for test in smoke arith logic shift jumps skip index operate flags eac demo; do
  python3 "$SYSTEM/scripts/pdp1asm.py" "$SYSTEM/tests/$test.pdp1" \
      --hex "$SYSTEM/work/$test.hex" --listing "$SYSTEM/work/$test.lst" > /dev/null
  "$SYSTEM/work/obj/Vpdp1_am29xx" --batch \
      --image "$SYSTEM/work/$test.hex" \
      --trace "$SYSTEM/work/$test.trace" --max-micro 400 > "$SYSTEM/work/$test.state"
  echo "$test: $(wc -l < "$SYSTEM/work/$test.trace") instructions traced"
done

python3 "$SYSTEM/scripts/test_illegal.py"
python3 "$SYSTEM/scripts/test_sbs.py"
python3 "$SYSTEM/scripts/test_sbs16.py"
python3 "$SYSTEM/scripts/test_lpt.py"
python3 "$SYSTEM/scripts/test_cks.py"
python3 "$SYSTEM/scripts/test_ptr.py"
python3 "$SYSTEM/scripts/test_tty.py"
python3 "$SYSTEM/scripts/test_kbd.py"
python3 "$SYSTEM/scripts/test_ext.py"
python3 "$SYSTEM/scripts/test_clock.py"
python3 "$SYSTEM/scripts/test_drum.py"
python3 "$SYSTEM/scripts/test_drumsbs.py"
python3 "$SYSTEM/scripts/test_drp.py"
python3 "$SYSTEM/scripts/test_dectape.py"
python3 "$SYSTEM/scripts/test_spacewar.py"
python3 "$SYSTEM/scripts/test_pen.py"
python3 "$SYSTEM/scripts/test_console.py"
python3 "$SYSTEM/scripts/test_panel.py"

# Instruction proof on the real microcode and slices (about four minutes).
python3 "$SYSTEM/scripts/run_formal.py"

sh "$SYSTEM/scripts/run_synth.sh"
echo "regression complete"
