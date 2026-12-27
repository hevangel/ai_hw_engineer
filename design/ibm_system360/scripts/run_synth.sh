#!/bin/sh
# Synthesis smoke test: the M1 core must be synthesizable without latches or
# undriven logic. Yosys reports the cell counts used in the design report.
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
mkdir -p "$HERE/work/synth"

echo "=== ibm_s360 M1 core synthesis (Yosys) ==="
# Run from src/ so the `include of ibm_s360_defs.svh resolves. Do not use -q:
# the cell statistics are the evidence this script exists to produce.
(cd "$HERE/src" && yosys -p "
    read_verilog -sv ibm_s360_alu.sv ibm_s360_addr.sv ibm_s360_psw.sv ibm_s360_fpu.sv ibm_s360_channel.sv ibm_s360_cpu.sv
    hierarchy -check -top ibm_s360_cpu
    synth -top ibm_s360_cpu -run begin:fine
    check
    stat
") > "$HERE/work/synth/yosys.log" 2>&1

echo "--- cell statistics (hierarchy and per module) ---"
grep -E '^=== [a-z_0-9]+ ===$|^[0-9]+ cells$' "$HERE/work/synth/yosys.log" | tail -12
echo "--- structural check ---"
grep -E 'Found and reported' "$HERE/work/synth/yosys.log" | tail -3
if grep -qE 'Latch inferred' "$HERE/work/synth/yosys.log"; then
    echo "ERROR: latches inferred:"
    grep -E 'Latch inferred' "$HERE/work/synth/yosys.log"
    exit 1
fi
echo "no latches inferred"
echo "=== CPU synthesis completed (log: work/synth/yosys.log) ==="

echo "=== ibm_s360 M16 peripheral synthesis (Yosys) ==="
for mod in ibm_s360_dev_mux ibm_s360_1052 ibm_s360_2540 ibm_s360_1403 ibm_s360_2311 ibm_s360_2400 ibm_s360_2702; do
    log="$HERE/work/synth/yosys_${mod}.log"
    (cd "$HERE/src" && yosys -p "
        read_verilog -sv periph/${mod}.sv
        hierarchy -check -top ${mod}
        synth -top ${mod} -run begin:fine
        check
        stat
    ") > "$log" 2>&1
    cells=$(grep -E '^[[:space:]]+[0-9]+ cells$' "$log" | tail -1 | tr -d ' ')
    probs=$(grep -E 'Found and reported' "$log" | tail -1)
    echo "  ${mod}: ${cells} (${probs})"
    if grep -qE 'Latch inferred' "$log"; then
        echo "ERROR: latches inferred in ${mod}:"
        grep -E 'Latch inferred' "$log"
        exit 1
    fi
done
echo "no peripheral latches inferred"

echo "=== ibm_s360 M17 DAT synthesis (Yosys) ==="
dat_log="$HERE/work/synth/yosys_ibm_s360_dat.log"
(cd "$HERE/src" && yosys -p "
    read_verilog -sv ibm_s360_dat.sv
    hierarchy -check -top ibm_s360_dat
    synth -top ibm_s360_dat -run begin:fine
    check
    stat
") > "$dat_log" 2>&1
dat_cells=$(grep -E '^[[:space:]]+[0-9]+ cells$' "$dat_log" | tail -1 | tr -d ' ')
dat_probs=$(grep -E 'Found and reported' "$dat_log" | tail -1)
echo "  ibm_s360_dat: ${dat_cells} (${dat_probs})"
if grep -qE 'Latch inferred' "$dat_log"; then
    echo "ERROR: latches inferred in ibm_s360_dat:"
    grep -E 'Latch inferred' "$dat_log"
    exit 1
fi
echo "no DAT latches inferred"

echo "=== ibm_s360 M18-M20 cache, Tomasulo FP, and Model 20 CPU synthesis (Yosys) ==="
for entry in "ibm_s360_cache:ibm_s360_cache.sv" "ibm_s360_tomasulo_fp:ibm_s360_fpu.sv ibm_s360_tomasulo_fp.sv" "ibm_s360_m20_cpu:ibm_s360_m20_cpu.sv"; do
    mod="${entry%%:*}"
    files="${entry#*:}"
    log="$HERE/work/synth/yosys_${mod}.log"
    (cd "$HERE/src" && yosys -p "
        read_verilog -sv ${files}
        hierarchy -check -top ${mod}
        synth -top ${mod} -run begin:fine
        check
        stat
    ") > "$log" 2>&1
    cells=$(grep -E '^[[:space:]]+[0-9]+ cells$' "$log" | tail -1 | tr -d ' ')
    probs=$(grep -E 'Found and reported' "$log" | tail -1)
    echo "  ${mod}: ${cells} (${probs})"
    if grep -qE 'Latch inferred' "$log"; then
        echo "ERROR: latches inferred in ${mod}:"
        grep -E 'Latch inferred' "$log"
        exit 1
    fi
done
echo "=== synthesis completed (logs: work/synth/yosys*.log) ==="
