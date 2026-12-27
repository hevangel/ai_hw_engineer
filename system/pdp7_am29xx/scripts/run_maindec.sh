#!/bin/sh
# DEC's PDP-7 paper-tape diagnostics on the RTL, loaded the way an operator
# loaded them: the RIM loader (tests/rim_loader.img, DEC DIGITAL-7-13) is
# toggled in at 17762-17776, started at 17770, and reads the real tape image
# through the paper-tape reader.
#
# The tapes are DEC software from the bitsavers archive and are not stored in
# this repository; each is fetched once into work/ext/pdp7tapes and checked
# against its SHA-256.
#
# MAINDEC 701 instruction test (DIGITAL-7-54-M, 3/11/66): the tape is a RIM
# bootstrap that pulls in DEC's "funny format" loader, which loads the test
# and halts at 17667. That load (753,914 instructions) is compared with SIMH
# instruction by instruction. The loaded memory is then started at 201 (past
# the console-light checks at 170-200, which need an operator) with the
# switches at 000002: non-zero, ACS 0 down (go on to the next test), ACS 17
# down (halt at 2623 after one series). Any failing test halts at its own
# address instead. The series (17.8 million instructions) is compared with
# SIMH: final state, all memory and the last 65,536 instructions.
#
# CONTEST II (DIGITAL-4-15A-M, 8K), switches 1, 2, 16 and 17 up: no reader,
# punch or teleprinter tests, and a halt at the FINAL STOP (17726) after the
# clock interrupt test. The RIM load and the instruction and checkerboard
# tests are compared with SIMH for 25,000,000 instructions. The clock test
# reads IORS with the clock on, where the RTL reports the clock-enable bit
# that SIMH leaves out (A7), and it needs line-clock ticks (A4), so the
# whole program also runs on the RTL alone with 60 Hz ticks and must reach
# the FINAL STOP.
#
# Usage: sh scripts/run_maindec.sh     (needs SIMH_PDP7)
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
URL=https://ftp.mirrorservice.org/sites/www.bitsavers.org/bits/DEC/pdp7/papertape
EXT=$SYSTEM/work/ext/pdp7tapes
W=$SYSTEM/work/maindec
SIM=$SYSTEM/work/obj/Vpdp7_am29xx
O="python3 $SYSTEM/scripts/oracle.py"
mkdir -p "$EXT" "$W"

fetch() {   # fetch NAME SHA256
  if [ ! -s "$EXT/$1" ]; then
    curl -sSf "$URL/$1" -o "$EXT/$1.part"
    mv "$EXT/$1.part" "$EXT/$1"
  fi
  echo "$2  $EXT/$1" | sha256sum -c --quiet
}
fetch digital-7-54-m-rim.bin c4a82375ae028becfa4da84fd89d024bc9b1cd3f201cc26c9113a915a1cd27a6
fetch digital-4-15a-m-rim.bin 18c60300f14b57e68c41e1e32f19f2cc852c6bd475f2e2243156ffbe4d9ea6ff
M701=$EXT/digital-7-54-m-rim.bin
C2=$EXT/digital-4-15a-m-rim.bin

m701() {
  ORACLE_WORK=m701_load $O "$SYSTEM/tests/rim_loader.img" --tape "$M701" --max 3000000
  { cat "$SYSTEM/work/m701_load/rtl.mem"; echo "start 000201"; } > "$W/m701.img"
  $O "$W/m701.img" --sr 2 --max 40000000 --max-micro 1000000000
}
# The three runs are independent: run them side by side.
m701 > "$W/m701.log" 2>&1 &
p1=$!
ORACLE_WORK=contest2 $O "$SYSTEM/tests/rim_loader.img" --tape "$C2" --sr 300003 \
  --max 25000000 --max-insts 25000000 --max-micro 1000000000 > "$W/contest2.log" 2>&1 &
p2=$!
"$SIM" --image "$SYSTEM/tests/rim_loader.img" --tape "$C2" --sr 300003 \
  --tick-every 16667 --max-micro 3000000000 > "$W/contest2_rtl.log" 2>&1 &
p3=$!
wait $p1 || true; wait $p2 || true; wait $p3 || true

ok=1
check() {   # check LOG PATTERN WHAT
  if grep -q "$2" "$1"; then echo "$3: PASS"; else echo "$3: FAIL"; cat "$1"; ok=0; fi
}
check "$W/m701.log" "rim_loader: PASS.*HALT pc=017670" "MAINDEC 701 RIM load vs SIMH"
check "$W/m701.log" "m701: PASS.*HALT pc=002624" "MAINDEC 701 instruction test vs SIMH (halt at 2623)"
check "$W/contest2.log" "PASS.*insts=25000000 " "CONTEST II load and instruction tests vs SIMH"
check "$W/contest2_rtl.log" "HALT pc=017727" "CONTEST II to FINAL STOP 17726 (RTL, clock ticks)"
grep -h "insts=" "$W/m701.log" "$W/contest2.log" "$W/contest2_rtl.log"
[ $ok = 1 ] && echo "DEC diagnostics: PASS" || { echo "DEC diagnostics: FAIL"; exit 1; }
