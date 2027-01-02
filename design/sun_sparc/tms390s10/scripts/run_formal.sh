#!/bin/sh
# Run all 4 formal verification proofs for TI TMS390S10 (microSPARC / Tsunami)
# Uses SymbiYosys (sby) if installed, otherwise drives yosys + yosys-smtbmc -s z3 directly.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
FORMAL_DIR="$DESIGN_DIR/formal"
WORK_DIR="$DESIGN_DIR/work/formal"
mkdir -p "$WORK_DIR"

run_smtbmc() {
    name="$1"
    depth="$2"
    shift 2
    echo "=== Formal [$name] (depth=$depth) ==="
    smt2="$WORK_DIR/${name}.smt2"
    yosys -q -p "
        read_verilog -sv -formal -DSYNTHESIS -I$DESIGN_DIR/src $*;
        prep -top $name;
        flatten;
        async2sync;
        opt -fast;
        dffunmap;
        write_smt2 -wires $smt2
    "
    yosys-smtbmc -s z3 --unroll -t "$depth" "$smt2"
    yosys-smtbmc -s z3 -c --unroll -t "$depth" "$smt2"
    echo "PASS formal [$name] (bmc + cover)"
}

if command -v sby >/dev/null 2>&1; then
    for cfg in tms390s10_formal_alu tms390s10_formal_regfile tms390s10_formal_srmmu_perm tms390s10_formal_muldiv; do
        echo "=== SymbiYosys [$cfg] ==="
        sby -f -d "$WORK_DIR/$cfg" "$FORMAL_DIR/${cfg}.sby"
    done
else
    run_smtbmc tms390s10_formal_alu        2  "$DESIGN_DIR/src/tms390s10_alu.sv"     "$FORMAL_DIR/tms390s10_formal_alu.sv"
    run_smtbmc tms390s10_formal_srmmu_perm 2  "$FORMAL_DIR/tms390s10_formal_srmmu_perm.sv"
    run_smtbmc tms390s10_formal_regfile    5  "$DESIGN_DIR/src/tms390s10_regfile.sv" "$FORMAL_DIR/tms390s10_formal_regfile.sv"
    run_smtbmc tms390s10_formal_muldiv     70 "$DESIGN_DIR/src/tms390s10_muldiv.sv"  "$FORMAL_DIR/tms390s10_formal_muldiv.sv"
fi

echo "ALL 4 FORMAL SUITES PASSED"
