#!/bin/sh
# RTL processor against the original board netlist, phase by phase.
#
#   git clone https://github.com/bread80/datapoint2200 DIR   (commit 40bf36de)
#   DP2200_NETLIST=DIR sh scripts/run_lockstep.sh [programs per seed]
#
# That repository has no licence: the flattened netlist stays in work/.
# Exit status 77 means the netlist is not available (skipped, not passed).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if [ -z "${DP2200_NETLIST:-}" ]; then echo "Lockstep: SKIPPED, DP2200_NETLIST is not set"; exit 77; fi
[ -f /opt/eda/env.sh ] && . /opt/eda/env.sh
OUT="$SYSTEM/work/lockstep"
mkdir -p "$OUT"
python3 -I "$SYSTEM/oracle/netlist/flatten.py" "$DP2200_NETLIST" "$OUT/flat.txt"
cd "$SYSTEM/src"
verilator --cc --exe --build -j "${JOBS:-4}" -O3 --public-flat-rw -Wno-fatal --top-module processor_dut -Mdir "$OUT/obj" \
    -CFLAGS "-O2 -std=c++17 -I$SYSTEM/oracle/netlist" \
    dp_scheduler.sv dp_processor.sv dp_decode.sv dp_alu.sv dp_registers.sv dp_address.sv dp_memory.sv dp_memory_card.sv \
    "$SYSTEM/tb/processor_dut.sv" "$SYSTEM/oracle/netlist/lockstep.cpp" -o lockstep >"$OUT/build.log" 2>&1 ||
    { tail -30 "$OUT/build.log"; exit 1; }
pids=""
for seed in 1 2 3 4; do
    "$OUT/obj/lockstep" "$OUT/flat.txt" "${1:-100}" "$seed" >"$OUT/seed$seed.log" 2>&1 &
    pids="$pids $!"
done
rc=0
for pid in $pids; do wait "$pid" || rc=1; done
tail -n 1 "$OUT"/seed?.log
[ $rc = 0 ] && echo "Lockstep: OK" || { echo "Lockstep: FAILED"; exit 1; }
