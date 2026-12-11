#!/bin/sh
# Paper-tape regression for the PC11 reader and punch.
#
# 1. DEC's PDP-11 Absolute Loader (DEC-11-UABLA-A-LA, VA07.00) loads the
#    MAINDEC-CQKC absolute tape from the reader. The loader's listing is
#    taken from jaylogue/pdp11-absolute-loader at a pinned commit (it is DEC
#    code and is not stored here), relocated to 157400 for a 28K machine
#    with the reader as its device. The run is compared with SIMH
#    instruction by instruction, and the loaded memory with the tape image.
#    A correct load ends at the loader's HALT at 157710 (PC 157712), since
#    the CQKC tape gives no start address.
# 2. tests/ptcopy.s copies a 300-byte tape from reader to punch using
#    interrupts and WAIT; the punched tape must equal the input in both
#    the RTL and SIMH, and the traces must agree.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
REPO=https://github.com/jaylogue/pdp11-absolute-loader
COMMIT=12ddee6ebbb1d22b0594ad62dc6fa4a2be51bfdf
EXT=$SYSTEM/work/ext/pdp11-absolute-loader
W=$SYSTEM/work/ptload
mkdir -p "$SYSTEM/work/ext" "$W"
[ -f "$SYSTEM/work/cqkc/cqkc20.abs" ] || sh "$SYSTEM/scripts/run_cqkc.sh" >/dev/null
if [ ! -d "$EXT" ]; then
  git clone -q "$REPO" "$EXT"
fi
git -C "$EXT" -c advice.detachedHead=false checkout -q "$COMMIT"
python3 -I "$SYSTEM/scripts/lst2img.py" "$EXT/ABSLA7.LST" "$W/absl.img" \
    --reloc 140000 --set 157776=177550 --start 157500
cd "$SYSTEM"
check() {  # check NAME CMD...: run an oracle comparison, show its verdict
  name=$1; shift
  if "$@" > "$W/$name.log"; then tail -1 "$W/$name.log"
  else cat "$W/$name.log"; exit 1; fi
}
# Whole load: SIMH keeps the last 262144 instructions of history, which the
# oracle compares; a second run compares the first 262000 from the start.
check full python3 scripts/oracle.py "$W/absl.img" --tape work/cqkc/cqkc20.abs \
    --max 2000000 --check 20-32436
check prefix python3 scripts/oracle.py "$W/absl.img" --tape work/cqkc/cqkc20.abs \
    --max 262000
python3 -I - "$W/in.tape" <<'PY'
import random, sys
r = random.Random(11)
open(sys.argv[1], "wb").write(bytes(r.randrange(256) for _ in range(300)))
PY
ORACLE_PUNCH_OUT="$W/out.tape" check ptcopy python3 scripts/oracle.py tests/ptcopy.s \
    --tape "$W/in.tape" --punch --max 200000
cmp "$W/in.tape" "$W/out.tape"
echo "PASS ptcopy: punched tape equals the 300-byte input"
