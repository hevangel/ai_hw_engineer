#!/bin/sh
# Native-top software and oracle-unit regression: the 8192-case oracle bundle (all 256
# encodings x 32 flag states), TST8080, 8080PRE and CPUTEST run on intel_8080_native through
# a pin-level transaction monitor (tb_software.sv -DNATIVE) with an 8228-style memory/I/O
# fixture and pseudo-random READY stalls. Console, retirement counts and state must equal
# the independent C oracle. Negative controls: sequencer mutants and an ALU mutant must fail.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
sh "$SCRIPT_DIR/check_oracle.sh"
WORK_DIR=${NATIVE_SW_WORK_DIR:-$DESIGN_DIR/work/native_sw}
SW_DIR="$DESIGN_DIR/work/software"
mkdir -p "$WORK_DIR" "$SW_DIR"
for program in TST8080 8080PRE CPUTEST; do
    if [ ! -f "$SW_DIR/$program.COM" ]; then
        curl --fail --location "https://altairclone.com/downloads/cpu_tests/$program.COM" -o "$SW_DIR/$program.COM"
    fi
done
printf '%s\n' \
    "9561c6fb6c99efe3de00eb77e4044fd102151058b39ac2d7bce10483838a08e7  $SW_DIR/TST8080.COM" \
    "18eb3c79cba42c0718f160be6a1853cb64cdce7aa47d65780189a57bdd98c4e0  $SW_DIR/8080PRE.COM" \
    "e61a9a75348c774486c2207080ea4effbf6c2367fdace31b0731081a4144030b  $SW_DIR/CPUTEST.COM" | sha256sum -c -
ALU="$DESIGN_DIR/src/intel_8080_alu.sv"
CORE="$DESIGN_DIR/src/intel_8080.sv"
NAT="${NATIVE_RTL:-$DESIGN_DIR/src/intel_8080_native.sv}"
DEF=+define+NATIVE

build() { # $1 dir, $2 native rtl, $3 alu, $4 optimisation flags
    mkdir -p "$1"
    verilator --binary --timing --top-module tb_software -j 4 -Wno-fatal -Wno-WIDTH $4 \
        -MAKEFLAGS CFG_CXXFLAGS_PCH_I=-include $DEF --Mdir "$1/obj" -o native_sw \
        "$3" "$CORE" "$2" "$DESIGN_DIR/tb/tb_software.sv" > "$1/build.log" 2>&1 \
        || { tail -30 "$1/build.log"; exit 1; }
}
gcc -std=c99 -O2 "$SCRIPT_DIR/oracle_units.c" \
    "$DESIGN_DIR/../amd_am9080/references/superzazu/i8080.c" -o "$WORK_DIR/oracle_units"
gcc -std=c99 -O2 "$SCRIPT_DIR/oracle_trace.c" \
    "$DESIGN_DIR/../amd_am9080/references/superzazu/i8080.c" -o "$WORK_DIR/oracle_trace"
"$WORK_DIR/oracle_units" "$WORK_DIR/units.bundle"

build "$WORK_DIR/main" "$NAT" "$ALU" ""
echo '=== Intel 8080 native top: oracle unit bundle ==='
"$WORK_DIR/main/obj/native_sw" "+UNITFILE=$WORK_DIR/units.bundle" > "$WORK_DIR/units.log" 2>&1 || true
grep 'TEST PASSED' "$WORK_DIR/units.log" || true
grep -q 'TEST PASSED: 8192 cases, all 256 opcodes' "$WORK_DIR/units.log"
for program in TST8080 8080PRE; do
    echo "=== Intel 8080 native top: $program ==="
    "$WORK_DIR/oracle_trace" "$SW_DIR/$program.COM" "$WORK_DIR/$program"
    "$WORK_DIR/main/obj/native_sw" "+PREFIX=$WORK_DIR/$program" > "$WORK_DIR/$program.log" 2>&1 || true
    grep 'TEST PASSED' "$WORK_DIR/$program.log" || true
    if grep -Eq '%Fatal|%Error|Assertion failed' "$WORK_DIR/$program.log"; then
        echo 'ERROR: native simulation reported a failure' >&2; exit 1
    fi
    grep -q 'TEST PASSED:' "$WORK_DIR/$program.log"
    cmp "$WORK_DIR/$program.console" "$WORK_DIR/$program.rtl-console"
done
grep -q 'CPU IS OPERATIONAL' "$WORK_DIR/TST8080.console"
grep -q '8080 Preliminary tests complete' "$WORK_DIR/8080PRE.console"

echo '=== Intel 8080 native top: CPUTEST (console and checkpoint differential) ==='
NATIVE=1 RUN_TIMEOUT=${RUN_TIMEOUT:-3000} sh "$SCRIPT_DIR/run_console.sh" "$SW_DIR/CPUTEST.COM" CPUTEST "$WORK_DIR/cputest"
grep -q 'CPU IS 8080/8085' "$WORK_DIR/cputest/CPUTEST.console"
grep -q 'CPU TESTS OK' "$WORK_DIR/cputest/CPUTEST.console"
if grep -Eq 'ERROR|FAIL|BAD' "$WORK_DIR/cputest/CPUTEST.console"; then
    echo 'ERROR: native CPUTEST reported a failure' >&2; exit 1
fi

if [ "${NATIVE_SW_NEGATIVE:-1}" = 1 ]; then
    NEG="$WORK_DIR/negative"
    mkdir -p "$NEG"
    # N1: native sequencer mutant (read data latch corrupted for fetch bytes) must fail the
    # per-retirement oracle trace and the unit bundle.
    sed 's/rdata_q <= d_i;/rdata_q <= d_i ^ {7'"'"'b0, m1_cyc \&\& d_i[7]};/' "$NAT" > "$NEG/native_mut.sv"
    cmp -s "$NEG/native_mut.sv" "$NAT" && { echo 'ERROR: N1 mutation did not apply' >&2; exit 1; }
    build "$NEG/n1" "$NEG/native_mut.sv" "$ALU" ""
    "$NEG/n1/obj/native_sw" "+PREFIX=$WORK_DIR/TST8080" > "$NEG/n1_tst.log" 2>&1 && \
        { echo 'ERROR: native software gate accepted a corrupted read latch' >&2; exit 1; }
    "$NEG/n1/obj/native_sw" "+UNITFILE=$WORK_DIR/units.bundle" > "$NEG/n1_units.log" 2>&1 && \
        { echo 'ERROR: native unit gate accepted a corrupted read latch' >&2; exit 1; }
    # N2: ALU parity mutant must fail the native console/checkpoint gate (TST8080 console-only).
    sed 's/flags_o\[2\] = ~^result;/flags_o[2] = ^result;/' "$ALU" > "$NEG/alu_mut.sv"
    cmp -s "$NEG/alu_mut.sv" "$ALU" && { echo 'ERROR: N2 mutation did not apply' >&2; exit 1; }
    if NATIVE=1 RUN_TIMEOUT=300 sh "$SCRIPT_DIR/run_console.sh" "$SW_DIR/TST8080.COM" TST8080 "$NEG/n2" "$NEG/alu_mut.sv" > "$NEG/n2.log" 2>&1; then
        echo 'ERROR: native console gate accepted parity-inverted ALU' >&2; exit 1
    fi
    echo "NATIVE software negative controls rejected (read-latch mutant on trace and units, parity mutant on console gate)"
fi
echo 'Intel 8080 native software and oracle-unit regression PASSED'
