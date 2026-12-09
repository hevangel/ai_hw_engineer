#!/bin/sh
# Build and run the self-checking M3 core testbench with Verilator.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/sim"

echo "=== ibm_s360 M13 core simulation (Verilator) ==="
verilator --binary --timing -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    -j 4 --top-module tb_ibm_s360_cpu \
    --Mdir "$HERE/work/sim/obj" \
    "$HERE/src/ibm_s360_alu.sv" \
    "$HERE/src/ibm_s360_addr.sv" \
    "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" \
    "$HERE/src/ibm_s360_channel.sv" \
    "$HERE/src/ibm_s360_cpu.sv" \
    "$HERE/tb/tb_ibm_s360_cpu.sv" \
    > "$HERE/work/sim/build.log" 2>&1

(cd "$HERE" && ./work/sim/obj/Vtb_ibm_s360_cpu > work/sim/verilator.log 2>&1)
cat "$HERE/work/sim/verilator.log"
grep -q 'IBM S360 M13 CORE TESTS PASSED' "$HERE/work/sim/verilator.log"
echo "=== ibm_s360 M13 core simulation passed ==="

echo "=== ibm_s360 M14 peripheral simulation (Verilator) ==="
verilator --binary --timing -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    -j 4 --top-module tb_ibm_s360_periph \
    --Mdir "$HERE/work/sim/obj_periph" \
    "$HERE/src/ibm_s360_alu.sv" \
    "$HERE/src/ibm_s360_addr.sv" \
    "$HERE/src/ibm_s360_psw.sv" \
    "$HERE/src/ibm_s360_fpu.sv" \
    "$HERE/src/ibm_s360_channel.sv" \
    "$HERE/src/ibm_s360_cpu.sv" \
    "$HERE/src/periph/ibm_s360_dev_mux.sv" \
    "$HERE/src/periph/ibm_s360_1052.sv" \
    "$HERE/src/periph/ibm_s360_2540.sv" \
    "$HERE/src/periph/ibm_s360_1403.sv" \
    "$HERE/src/periph/ibm_s360_2311.sv" \
    "$HERE/src/periph/ibm_s360_2400.sv" \
    "$HERE/src/periph/ibm_s360_2702.sv" \
    "$HERE/tb/tb_ibm_s360_periph.sv" \
    > "$HERE/work/sim/build_periph.log" 2>&1

(cd "$HERE" && ./work/sim/obj_periph/Vtb_ibm_s360_periph > work/sim/verilator_periph.log 2>&1)
cat "$HERE/work/sim/verilator_periph.log"
grep -q 'IBM S360 M16 PERIPHERAL TESTS PASSED' "$HERE/work/sim/verilator_periph.log"
echo "=== ibm_s360 M16 peripheral simulation passed ==="

echo "=== ibm_s360 M17 DAT simulation (Verilator) ==="
verilator --binary --timing -Wall -I"$HERE/src" -Wno-BLKSEQ -Wno-PROCASSINIT -Wno-UNUSEDSIGNAL \
    -j 4 --top-module tb_ibm_s360_dat \
    --Mdir "$HERE/work/sim/obj_dat" \
    "$HERE/src/ibm_s360_dat.sv" \
    "$HERE/tb/tb_ibm_s360_dat.sv" \
    > "$HERE/work/sim/build_dat.log" 2>&1

(cd "$HERE" && ./work/sim/obj_dat/Vtb_ibm_s360_dat > work/sim/verilator_dat.log 2>&1)
cat "$HERE/work/sim/verilator_dat.log"
grep -q 'IBM S360 M17 DAT TESTS PASSED' "$HERE/work/sim/verilator_dat.log"
echo "=== ibm_s360 M17 DAT simulation passed ==="
