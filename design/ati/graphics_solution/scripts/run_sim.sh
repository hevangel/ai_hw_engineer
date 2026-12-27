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

# Variants (spec 1.1): gs = CW16800-A, plus = CW16800-B, gssc = 18700 GS-SC.
VARIANTS=${GS_VARIANTS:-gs plus gssc}
vnum() { case $1 in gs) echo 0;; plus) echo 1;; gssc) echo 2;; esac; }

rm -rf "$SIM"
mkdir -p "$SIM/tests"
echo "== generate traces ($SEEDS random)"
"$PY" "$S/gen_tests.py" "$SIM/tests" --seeds "$SEEDS"

total=0
for v in $VARIANTS; do
    echo "== variant $v: build Verilator bench (VARIANT=$(vnum "$v"))"
    obj=$SIM/obj_$v
    verilator --cc --exe --build -O2 -j 4 -Wall -Wno-fatal \
        --top-module ati_graphics_solution -GFONT_FILE="\"$FONT.hex\"" -GVARIANT="$(vnum "$v")" \
        -Mdir "$obj" -I"$SRC" \
        "$SRC/ati_gs_crtc.sv" "$SRC/ati_gs_vram.sv" \
        "$SRC/ati_gs_font_rom.sv" "$SRC/ati_gs_pixel.sv" "$SRC/ati_graphics_solution.sv" \
        "$ROOT/tb/gs_tb.cpp" -o gs_tb >"$SIM/build_$v.log" 2>&1 || { tail -30 "$SIM/build_$v.log"; exit 1; }

    cov=$SIM/coverage_$v.txt
    pass=0
    for trace in "$SIM"/tests/*.trace; do
        name=$(basename "$trace" .trace)
        out=$SIM/out_$v/$name
        mkdir -p "$out"
        "$obj/gs_tb" "$trace" "$out"
        "$PY" "$S/gs_model.py" "$trace" "$out" --font "$FONT.bin" --variant "$v" \
            --coverage "$cov" > "$out/check.log" || { cat "$out/check.log"; exit 1; }
        pass=$((pass + 1))
    done

    # Mode gate: every mode the variant has must be checked; the CW16800-A
    # has no Plantronics modes, so they must never appear for it.
    if [ "$v" = gs ]; then want="mda hgc text80 text40 cga320 cga640 ati16"; absent="pl320 pl640"
    else want="mda hgc text80 text40 cga320 cga640 pl320 pl640 ati16"; absent=""; fi
    for m in $want; do
        grep -qx "$m" "$cov" || { echo "FAIL: variant $v: mode $m never checked"; exit 1; }
    done
    for m in $absent; do
        if grep -qx "$m" "$cov"; then echo "FAIL: variant $v: mode $m must not exist"; exit 1; fi
    done
    echo "variant $v: $pass traces equal the model; modes: $(sort -u "$cov" | tr '\n' ' ')"
    total=$((total + pass))
done
echo "PASS: $total trace runs, RTL frames equal the reference model for variants: $VARIANTS"
