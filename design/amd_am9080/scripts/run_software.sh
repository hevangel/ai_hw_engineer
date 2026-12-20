#!/bin/sh
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/software"
mkdir -p "$WORK_DIR"
for program in TST8080 8080PRE CPUTEST; do
    if [ ! -f "$WORK_DIR/$program.COM" ]; then
        curl --fail --location "https://altairclone.com/downloads/cpu_tests/$program.COM" -o "$WORK_DIR/$program.COM"
    fi
done
printf '%s\n' \
    "9561c6fb6c99efe3de00eb77e4044fd102151058b39ac2d7bce10483838a08e7  $WORK_DIR/TST8080.COM" \
    "18eb3c79cba42c0718f160be6a1853cb64cdce7aa47d65780189a57bdd98c4e0  $WORK_DIR/8080PRE.COM" \
    "e61a9a75348c774486c2207080ea4effbf6c2367fdace31b0731081a4144030b  $WORK_DIR/CPUTEST.COM" | sha256sum -c -
gcc -std=c99 -O2 "$SCRIPT_DIR/oracle_trace.c" \
    "$DESIGN_DIR/references/superzazu/i8080.c" -o "$WORK_DIR/oracle_trace"
verilator --lint-only -Wall --timing --top-module tb_software \
    "$DESIGN_DIR/src/amd_am9080_alu.sv" "$DESIGN_DIR/src/amd_am9080.sv" \
    "$DESIGN_DIR/tb/tb_software.sv"
verilator --binary --timing --top-module tb_software -j 4 \
    --Mdir "$WORK_DIR/obj" -o am9080_software \
    "$DESIGN_DIR/src/amd_am9080_alu.sv" "$DESIGN_DIR/src/amd_am9080.sv" \
    "$DESIGN_DIR/tb/tb_software.sv" > "$WORK_DIR/build.log" 2>&1
for program in TST8080 8080PRE; do
    echo "=== Am9080A original historical software: $program ==="
    "$WORK_DIR/oracle_trace" "$WORK_DIR/$program.COM" "$WORK_DIR/$program"
    "$WORK_DIR/obj/am9080_software" "+PREFIX=$WORK_DIR/$program" > "$WORK_DIR/$program.log" 2>&1
    cat "$WORK_DIR/$program.log"
    if grep -Eq '%Fatal|%Error|Assertion failed' "$WORK_DIR/$program.log"; then
        echo 'ERROR: simulator reported a failure' >&2; exit 1
    fi
    grep -q 'TEST PASSED:' "$WORK_DIR/$program.log"
    cmp "$WORK_DIR/$program.console" "$WORK_DIR/$program.rtl-console"
done
grep -q 'CPU IS OPERATIONAL' "$WORK_DIR/TST8080.console"
grep -q '8080 Preliminary tests complete' "$WORK_DIR/8080PRE.console"
# CPUTEST (SuperSoft Diagnostics II, 3.38e7 instructions) is too long for a per-retirement trace:
# console bytes, retirement counts and rolling state checkpoints are compared instead.
# Because AMD Am9080A intentionally clears AC on ANA/ANI (handbook 3-10/3-11), CPUTEST reports
# its sole Intel-vs-AMD divergence at test 01A7H (opcode A0h = ANA B), matching the AMD-adapted
# oracle across all 33,814,738 retirements and all 33 checkpoints.
echo '=== Am9080A original historical software: CPUTEST (console and checkpoint differential) ==='
RUN_TIMEOUT=${RUN_TIMEOUT:-1800} sh "$SCRIPT_DIR/run_console.sh" "$WORK_DIR/CPUTEST.COM" CPUTEST "$WORK_DIR/cputest"
grep -q 'CPU IS 8080/8085' "$WORK_DIR/cputest/CPUTEST.console"
grep -q 'ERROR COUNT 0001H' "$WORK_DIR/cputest/CPUTEST.console"
grep -q 'INSTRUCTION SEQUENCE WAS A00000H' "$WORK_DIR/cputest/CPUTEST.console"
grep -q 'TEST NUMBER  01A7H' "$WORK_DIR/cputest/CPUTEST.console"
# Negative control: a flag-semantics mutant (inverted parity) must be caught by the same gate.
sh "$SCRIPT_DIR/run_negative_software.sh"
echo 'Am9080A historical-software differential regression PASSED'
