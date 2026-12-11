#!/bin/sh
# Run DEC's MAINDEC-11-DCQKC-D instruction exerciser on the RTL.
#
# The program text is the jks-prv/MAINDEC-CQKC transcription of the
# revision D listing (with its 11/20 adaptations, #define 11/20). It is not
# stored in this repository (it carries no licence); this script clones it
# at a pinned commit into work/ext and converts it with scripts/txt2abs.py.
#
# Switches 014300: inhibit relocation, inhibit subtest iteration, print at
# end of pass, inhibit clock interrupts. Passes if the program reports the
# expected configuration (OPT.CP=001402: KW11-L, console TTY, CPU type
# 02 = 11/20), completes at least two full passes ("DCQKC DONE") and prints
# nothing else (no error reports).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
REPO=https://github.com/jks-prv/MAINDEC-CQKC
COMMIT=834712b349bc205bcd3256467467e892ab4d669f
EXT=$SYSTEM/work/ext/MAINDEC-CQKC
W=$SYSTEM/work/cqkc
MICRO=${1:-12000000}
mkdir -p "$SYSTEM/work/ext" "$W"
if [ ! -d "$EXT" ]; then
  git clone -q "$REPO" "$EXT"
fi
git -C "$EXT" -c advice.detachedHead=false checkout -q "$COMMIT"
python3 -I "$SYSTEM/scripts/txt2abs.py" "$EXT/CQKC_D_34_40_45.txt" \
    "$W/cqkc20.abs" "$W/cqkc20.img" "$W/cqkc20.lst" --def 11/20 --start 200 >/dev/null
[ -x "$SYSTEM/work/obj/Vpdp11_am29xx" ] || sh "$SYSTEM/scripts/build_sim.sh"
"$SYSTEM/work/obj/Vpdp11_am29xx" --image "$W/cqkc20.img" --sw 14300 --tty "$W/rtl.tty" \
    --tick-every 16667 --max-micro "$MICRO" > "$W/rtl.out"
tr -d '\000\r' < "$W/rtl.tty" | sed -e 's/ *$//' -e '/^$/d' > "$W/rtl.txt"
passes=$(grep -c '^ DCQKC DONE$' "$W/rtl.txt" || true)
other=$(grep -v -e '^ DCQKC DONE$' -e '^ THE QUICK BROWN FOX JUMPS OVER THE LAZY DOGS BACK 0123456789 PASS# 000[01]$' \
             -e '^OPT.CP= 001402$' "$W/rtl.txt" || true)
if grep -q '^OPT.CP= 001402$' "$W/rtl.txt" && [ "$passes" -ge 2 ] && [ -z "$other" ]; then
  echo "PASS MAINDEC-CQKC: OPT.CP=001402 (11/20), $passes passes, no errors"
else
  echo "FAIL MAINDEC-CQKC: $passes passes"
  printf '%s\n' "$other" | head -20
  exit 1
fi
