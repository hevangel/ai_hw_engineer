#!/bin/sh
# Authentic-software regression: ATI's own GSDEMO1.COM (1986) and MS.COM
# MultiSwitch (1987) run on an 8086 (unicorn); their bus writes drive the
# RTL, whose frames are checked against the reference model and against
# expectations from ATI's source (scripts/check_software.py).
# Runs inside hevangel/ai-hw-engineer; needs network once for unicorn.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${GS_WORK_DIR:-$ROOT/work}
SW=$WORK/software
PY=${PYTHON:-python3}
S=$ROOT/scripts
FONT=$WORK/inputs/font_5788005
DISK=$WORK/inputs/ati_disk
VARIANTS=${GS_VARIANTS:-gs plus gssc}
for v in $VARIANTS; do
    [ -x "$WORK/sim/obj_$v/gs_tb" ] || { echo "FAIL: build the benches first (scripts/run_sim.sh)"; exit 1; }
done
"$PY" "$S/get_inputs.py" "$WORK" > /dev/null

echo "== unicorn 2.1.4 (pinned) in $WORK/pydeps"
if ! PYTHONPATH=$WORK/pydeps "$PY" -c "import unicorn" 2>/dev/null; then
    "$PY" -m pip install --quiet --root-user-action=ignore --target "$WORK/pydeps" unicorn==2.1.4
fi

rm -rf "$SW"
mkdir -p "$SW/traces"
# The 8086 run does not depend on the card variant: record each program's
# bus trace once, then replay it on every variant's bench.
record() {   # NAME PROGRAM run_dos-options...
    name=$1; prog=$2; shift 2
    PYTHONPATH=$WORK/pydeps "$PY" "$S/run_dos.py" "$DISK/$prog" "$SW/traces/$name.trace" "$@" \
        > "$SW/traces/$name.log"
    echo "$name: $(head -1 "$SW/traces/$name.log" | cut -c1-90)"
}

echo "== ATI GSDEMO1.COM"
record gsdemo_color GSDEMO1.COM --boot color --refresh-hz 60 --key-dump 2=boxes --exit-dump text
record gsdemo_emul  GSDEMO1.COM --boot color --mono-monitor --refresh-hz 50 --key-dump 2=boxes --exit-dump text

echo "== ATI MS.COM MultiSwitch"
for kw in C80 C132 MT MG1 MG2; do
    record "ms_$kw" MS.COM --boot color --exit-dump after -- "$kw" -nonresident -nowait
done

for v in $VARIANTS; do
    echo "== variant $v: replay and expectations from ATI's software"
    for trace in "$SW"/traces/*.trace; do
        name=$(basename "$trace" .trace)
        out=$SW/$v/$name
        mkdir -p "$out"
        "$WORK/sim/obj_$v/gs_tb" "$trace" "$out"
        "$PY" "$S/gs_model.py" "$trace" "$out" --font "$FONT.bin" --variant "$v" \
            > "$out/check.log" || { cat "$out/check.log"; exit 1; }
    done
    "$PY" "$S/check_software.py" "$SW/$v"
done
echo "PASS: ATI software frames equal the model and ATI's own expectations on: $VARIANTS"
