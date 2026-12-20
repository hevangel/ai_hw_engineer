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
#
# With a second argument "40", the listing is assembled as DEC wrote it
# (for the 11/34, 11/40 and 11/45) and run on the 11/40 build (--kt11,
# 124K words); the expected configuration is OPT.CP=101404 (memory
# management, KW11-L, console TTY, CPU type 04 = 11/40). With "40kj" the
# 11/40 build also has the KJ11-A stack limit register (--kj11) and the
# expected configuration is OPT.CP=105404 (stack limit option added). With
# "40eis" it has the KE11-E EIS (--eis): OPT.CP=141404.
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
REPO=https://github.com/jks-prv/MAINDEC-CQKC
COMMIT=834712b349bc205bcd3256467467e892ab4d669f
EXT=$SYSTEM/work/ext/MAINDEC-CQKC
W=$SYSTEM/work/cqkc
MICRO=${1:-12000000}
CPU=${2:-20}
if [ "$CPU" = 40 ]; then
  DEF=""; RUN="--kt11 --memk 124"; OPT=101404; W=$SYSTEM/work/cqkc40
elif [ "$CPU" = 40kj ]; then
  DEF=""; RUN="--kj11 --memk 124"; OPT=105404; W=$SYSTEM/work/cqkc40kj
elif [ "$CPU" = 40eis ]; then
  DEF=""; RUN="--eis --memk 124"; OPT=141404; W=$SYSTEM/work/cqkc40eis
else
  DEF="--def 11/20"; RUN=""; OPT=001402
fi
mkdir -p "$SYSTEM/work/ext" "$W"
if [ ! -d "$EXT" ]; then
  git clone -q "$REPO" "$EXT"
fi
git -C "$EXT" -c advice.detachedHead=false checkout -q "$COMMIT"
python3 -I "$SYSTEM/scripts/txt2abs.py" "$EXT/CQKC_D_34_40_45.txt" \
    "$W/cqkc$CPU.abs" "$W/cqkc$CPU.img" "$W/cqkc$CPU.lst" $DEF --start 200 >/dev/null
[ -x "$SYSTEM/work/obj/Vpdp11_am29xx" ] || sh "$SYSTEM/scripts/build_sim.sh"
"$SYSTEM/work/obj/Vpdp11_am29xx" --image "$W/cqkc$CPU.img" --sw 14300 --tty "$W/rtl.tty" \
    --tick-every 16667 --max-micro "$MICRO" $RUN > "$W/rtl.out"
tr -d '\000\r' < "$W/rtl.tty" | sed -e 's/ *$//' -e '/^$/d' > "$W/rtl.txt"
passes=$(grep -c '^ DCQKC DONE$' "$W/rtl.txt" || true)
other=$(grep -v -e '^ DCQKC DONE$' -e '^ THE QUICK BROWN FOX JUMPS OVER THE LAZY DOGS BACK 0123456789 PASS# 00[0-9][0-9]$' \
             -e "^OPT.CP= $OPT\$" "$W/rtl.txt" || true)
if grep -q "^OPT.CP= $OPT\$" "$W/rtl.txt" && [ "$passes" -ge 2 ] && [ -z "$other" ]; then
  echo "PASS MAINDEC-CQKC: OPT.CP=$OPT ($CPU), $passes passes, no errors"
else
  echo "FAIL MAINDEC-CQKC: $passes passes"
  printf '%s\n' "$other" | head -20
  exit 1
fi
