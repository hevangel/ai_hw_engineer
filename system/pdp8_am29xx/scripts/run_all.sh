#!/bin/sh
# Complete PDP-8 reconstruction verification: lint, build, instruction-set
# agreement against the independent reference model, front-panel and
# interrupt tests, and a synthesis check.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$SYSTEM/work"

echo "== Microcode"
python3 "$SYSTEM/scripts/gen_microcode.py" --source "$SYSTEM/src/pdp8_microcode.asm" \
    --out "$SYSTEM/src/pdp8_ucode.sv" --listing "$SYSTEM/work/ucode.lst"

echo "== Build"
sh "$SYSTEM/scripts/build.sh"

echo "== Instruction-set agreement (RTL vs independent ISS)"
python3 "$SYSTEM/scripts/run_isa_tests.py" --binary "$SYSTEM/work/obj_tb_top/Vtb_top" \
    --seeds 40

echo "== Front panel and interrupt"
"$SYSTEM/work/obj_tb_panel/Vtb_panel"

if [ -n "${SIMH_PDP8:-}" ] && [ -n "${SIMH_DIAGS:-}" ]; then
    echo "== MAINDEC-8E diagnostics vs SIMH"
    python3 "$SYSTEM/scripts/run_maindec.py" d0ab d0bb d0cc d0db d0eb d0fc d0gc
fi

echo "== Peripherals (line printer, clock, RX8E, RK8E, TM8E; vs SIMH when SIMH_PDP8 is set)"
TB="$SYSTEM/work/obj_tb_top/Vtb_top" python3 "$SYSTEM/scripts/test_periph8.py"

echo "== TC08 DECtape (vs SIMH when SIMH_PDP8 is set)"
TB="$SYSTEM/work/obj_tb_top/Vtb_top" python3 "$SYSTEM/scripts/test_dt8.py"
TB="$SYSTEM/work/obj_tb_top/Vtb_top" python3 "$SYSTEM/scripts/test_dt8_units.py"

echo "== DEC RIM and binary loaders through the ASR-33 and high-speed readers"
python3 "$SYSTEM/scripts/test_loaders.py"
python3 "$SYSTEM/scripts/test_punch.py"

if [ -n "${SIMH_PDP8:-}" ] && [ "${PDP8_FOCAL:-1}" != 0 ]; then
    # About 25 minutes: the typist types at Teletype speed. PDP8_FOCAL=0 skips it.
    echo "== FOCAL, 1969 and the Lunar Module game vs SIMH"
    rc=0; python3 "$SYSTEM/scripts/run_focal.py" > "$SYSTEM/work/focal.log" 2>&1 || rc=$?
    tail -3 "$SYSTEM/work/focal.log"; [ "$rc" = 0 ]
fi

echo "== Synthesis"
sh "$SYSTEM/scripts/run_synth.sh"

echo "PASS: PDP-8 reconstruction verification complete"
