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
TB=$WORK/sim/obj/gs_tb

[ -x "$TB" ] || { echo "FAIL: build the bench first (scripts/run_sim.sh)"; exit 1; }
"$PY" "$S/get_inputs.py" "$WORK" > /dev/null

echo "== unicorn 2.1.4 (pinned) in $WORK/pydeps"
if ! PYTHONPATH=$WORK/pydeps "$PY" -c "import unicorn" 2>/dev/null; then
    "$PY" -m pip install --quiet --root-user-action=ignore --target "$WORK/pydeps" unicorn==2.1.4
fi

rm -rf "$SW"
mkdir -p "$SW"
run() {   # NAME PROGRAM run_dos-options...
    name=$1; prog=$2; shift 2
    mkdir -p "$SW/$name"
    PYTHONPATH=$WORK/pydeps "$PY" "$S/run_dos.py" "$DISK/$prog" "$SW/$name.trace" "$@" \
        > "$SW/$name/run_dos.log"
    tail -1 "$SW/$name/run_dos.log" | cut -c1-100
    "$TB" "$SW/$name.trace" "$SW/$name"
    "$PY" "$S/gs_model.py" "$SW/$name.trace" "$SW/$name" --font "$FONT.bin" \
        > "$SW/$name/check.log" || { cat "$SW/$name/check.log"; exit 1; }
}

echo "== ATI GSDEMO1.COM"
run gsdemo_color GSDEMO1.COM --boot color --refresh-hz 60 --key-dump 2=boxes --exit-dump text
run gsdemo_emul  GSDEMO1.COM --boot color --mono-monitor --refresh-hz 50 --key-dump 2=boxes --exit-dump text

echo "== ATI MS.COM MultiSwitch"
for kw in C80 C132 MT MG1 MG2; do
    run "ms_$kw" MS.COM --boot color --exit-dump after -- "$kw" -nonresident -nowait
done

echo "== expectations from ATI's software"
"$PY" "$S/check_software.py" "$SW"
echo "PASS: ATI software frames equal the model and ATI's own expectations"
