#!/bin/sh
# Build and run the chipset simulation: directed checks and PCI enumeration,
# then the differential comparison against 86Box.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$HERE/.." && pwd)
W=$HERE/work
mkdir -p "$W"
verilator --cc --exe --build -j 4 -O3 -CFLAGS -O2 -Wno-fatal --top-module tb_chipset \
    --Mdir "$W/obj" -o tb "$HERE"/tb/tb_chipset.sv \
    "$HERE"/amd_640/src/*.sv "$HERE"/amd_645/src/*.sv \
    "$D"/intel_8259/src/intel_8259.sv "$D"/intel_8237/src/intel_8237.sv \
    "$D"/intel_8253_8254/src/intel_8253_8254.sv \
    "$D"/motorola_mc146818/src/motorola_mc146818.sv \
    "$HERE"/tb/tb_main.cpp > "$W/verilator.log" 2>&1 ||
    { cat "$W/verilator.log"; exit 1; }
"$W/obj/tb" | tee "$W/sim.log"
grep -q '^PASS' "$W/sim.log"
sh "$HERE/oracle/build.sh" "$W/oracle"
# Both chips on one PCI bus.
verilator --cc --exe --build -j 4 -O3 -CFLAGS -O2 -Wno-fatal \
    --top-module amd640_chipset --Mdir "$W/obj_sys" -o sys \
    "$HERE"/src/*.sv "$HERE"/amd_640/src/*.sv "$HERE"/amd_645/src/*.sv \
    "$D"/intel_8259/src/intel_8259.sv "$D"/intel_8237/src/intel_8237.sv \
    "$D"/intel_8253_8254/src/intel_8253_8254.sv \
    "$D"/motorola_mc146818/src/motorola_mc146818.sv \
    "$HERE"/tb/tb_system.cpp > "$W/verilator_sys.log" 2>&1 ||
    { cat "$W/verilator_sys.log"; exit 1; }
"$W/obj_sys/sys" | tee "$W/sys.log"
grep -q '^PASS' "$W/sys.log"
python3 "$HERE/oracle/diff.py" "$W/oracle/oracle_86box" "$W/obj/tb" "$W/obj_sys/sys"
