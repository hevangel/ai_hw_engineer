#!/bin/sh
# ATI Graphics Solution: Verilator frame-dump bench against the reference
# model (scripts/gs_model.py). Runs inside hevangel/ai-hw-engineer.
# Usage: run_sim.sh [RANDOM_TRACES]
# Environment: GS_WORK_DIR overrides the work directory, PYTHON the interpreter.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
SIM=$WORK/sim
SEEDS=${1:-24}
PY=${PYTHON:-python3}
S=$ROOT/scripts
SRC=${GS_SRC:-$ROOT/src}
FONT=$WORK/inputs/font_5788005

echo "== inputs: font ROM and ATI diskette"
"$PY" "$S/get_inputs.py" "$WORK"

echo "== build Verilator bench"
rm -rf "$SIM/obj" "$SIM/tests" "$SIM/out"
mkdir -p "$SIM/tests" "$SIM/out"
verilator --cc --exe --build -O2 -j 4 -Wall -Wno-fatal \
    --top-module ati_graphics_solution -GFONT_FILE="\"$FONT.hex\"" -Mdir "$SIM/obj" -I"$SRC" \
    "$SRC/ati_gs_crtc.sv" "$SRC/ati_gs_vram.sv" \
    "$SRC/ati_gs_font_rom.sv" "$SRC/ati_gs_pixel.sv" "$SRC/ati_graphics_solution.sv" \
    "$ROOT/tb/gs_tb.cpp" -o gs_tb >"$SIM/build.log" 2>&1 || { tail -30 "$SIM/build.log"; exit 1; }

echo "== generate traces ($SEEDS random)"
"$PY" "$S/gen_tests.py" "$SIM/tests" --seeds "$SEEDS"

rm -f "$SIM/coverage.txt"
pass=0
for trace in "$SIM"/tests/*.trace; do
    name=$(basename "$trace" .trace)
    out=$SIM/out/$name
    mkdir -p "$out"
    "$SIM/obj/gs_tb" "$trace" "$out"
    "$PY" "$S/gs_model.py" "$trace" "$out" --font "$FONT.bin" \
        --coverage "$SIM/coverage.txt" > "$out/check.log" || { cat "$out/check.log"; exit 1; }
    pass=$((pass + 1))
done

echo "== mode coverage"
missing=0
for m in mda hgc text80 text40 cga320 cga640 pl320 pl640 ati16; do
    if ! grep -qx "$m" "$SIM/coverage.txt"; then echo "FAIL: mode $m never checked"; missing=1; fi
done
[ "$missing" -eq 0 ]
echo "PASS: $pass traces, RTL frames equal the reference model in all 9 display modes"
