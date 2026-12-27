#!/bin/sh
# Device tests on the RTL alone. SIMH times keyboard input and the line
# clock from the host, so these are checked against expected results
# instead of run in lockstep.
#   echo.s   keyboard interrupts while WAITing, polled output
#   clock.s  KW11-L ticks held off by priority 6, then counted at priority 0
#   console  HALT switch, CONTINUE and START through the server interface
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
W=$SYSTEM/work/t
SIM=$SYSTEM/work/obj/Vpdp11_am29xx
mkdir -p "$W"
python3 "$SYSTEM/scripts/pdp11asm.py" "$SYSTEM/tests/echo.s" "$W/echo.img"
"$SIM" --image "$W/echo.img" --tty "$W/echo.out" --kbd "Hello pdp.x" --kbd-every 3000 \
    --max-micro 2000000 > /dev/null
[ "$(cat "$W/echo.out")" = "HELLO PDP1" ] || { echo "FAIL echo: $(cat "$W/echo.out")"; exit 1; }
echo "PASS echo"
python3 "$SYSTEM/scripts/pdp11asm.py" "$SYSTEM/tests/clock.s" "$W/clock.img"
"$SIM" --image "$W/clock.img" --tick-every 5000 --regout "$W/clock.reg" --max-micro 2000000 > /dev/null
grep -q "^R0 000005$" "$W/clock.reg" || { echo "FAIL clock"; cat "$W/clock.reg"; exit 1; }
echo "PASS clock"
python3 "$SYSTEM/scripts/console_test.py"
