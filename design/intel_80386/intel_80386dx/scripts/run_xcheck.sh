#!/bin/sh
# Second oracle: cross-check the Bochs traces of the lockstep scenarios
# against Unicorn (QEMU TCG), one instruction at a time.
#   run_xcheck.sh [scenario ...]      (default: the core scenarios)
# Each scenario's Bochs trace (the same skip and length as run_software.sh,
# capped at XCHECK_STEPS instructions, default 2000000) is saved as
# work/xcheck/<scenario>.gz, then scripts/xcheck_unicorn.py replays it.
# Results go to work/xcheck/<scenario>.txt. PYTHON selects an interpreter
# that has Unicorn 2 (pip install unicorn). JOBS=n runs n at a time.
# Scenarios with a finished result are kept unless XCHECK_FRESH=1.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
OUT=$DESIGN_DIR/work/xcheck
IMG=$DESIGN_DIR/work/software
PY=${PYTHON:-python3}
N=${XCHECK_STEPS:-2000000}
JOBS=${JOBS:-1}
LIST=${*:-dos-core jemm-core-skip dpmi-core-skip jemmdpmi-core-skip fpu-core-skip debug-core-skip cov-core arc-core}
mkdir -p "$OUT" "$IMG"
sink=$OUT/sink.sh
printf '#!/bin/sh\ngzip -1 < "$1" > "$XSAVE"\n' > "$sink"; chmod +x "$sink"
one() {
  sc=$1
  disk=${sc%%-*}
  [ -f "$IMG/$disk.img" ] || sh "$DESIGN_DIR/sw/disks/build_disk.sh" "$disk" "$IMG/$disk.img" > /dev/null
  skip=
  case $sc in
    *-skip)
      case $disk in
        jemm) skip=19893700 ;; dpmi) skip=27000000 ;; jemmdpmi) skip=31000000 ;;
        fpu) skip=24800000 ;; debug) skip=25000000 ;; *) skip=15000000 ;;
      esac ;;
  esac
  grep -q "^SUMMARY" "$OUT/$sc.txt" 2>/dev/null && [ -z "${XCHECK_FRESH:-}" ] && { grep -h "^SUMMARY" "$OUT/$sc.txt" | sed "s/^/$sc /"; return 0; }
  rm -f "$OUT/$sc.gz"
  TB=$sink XSAVE=$OUT/$sc.gz VARIANT=core TRACE_SKIP=$skip \
    sh "$SCRIPT_DIR/run_lockstep.sh" "$IMG/$disk.img" "$N" > "$OUT/$sc.bochs.log" 2>&1 || true
  "$PY" "$SCRIPT_DIR/xcheck_unicorn.py" "$OUT/$sc.gz" > "$OUT/$sc.txt" 2>&1 || true
  grep -h "^SUMMARY" "$OUT/$sc.txt" | sed "s/^/$sc /"
}
n=0
for sc in $LIST; do
  one "$sc" &
  n=$((n + 1))
  if [ "$n" -ge "$JOBS" ]; then wait; n=0; fi
done
wait
