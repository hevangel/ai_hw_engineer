#!/bin/sh
# Mutation controls for the native pin test: each mutant of the RTL must be
# caught by tb_native (non-zero exit). A surviving mutant fails the script.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
B="$ROOT/build/mutants"
rm -rf "$B"; mkdir -p "$B"
python3 "$ROOT/scripts/gen_native.py" "$ROOT/build/native" >/dev/null
N=0; KILLED=0
run_mutant() { # name file sed-expression
  N=$((N+1))
  d="$B/$1"; mkdir -p "$d"
  cp "$ROOT/src/intel_8008.sv" "$ROOT/src/intel_8008_native.sv" "$d/"
  sed -i "$3" "$d/$2"
  if cmp -s "$ROOT/src/$2" "$d/$2"; then echo "mutant $1 did not change the source"; exit 1; fi
  verilator --binary --timing -Wno-fatal --top-module tb_native --Mdir "$d/obj" \
    "$d/intel_8008.sv" "$d/intel_8008_native.sv" "$ROOT/tb/tb_native.sv" >"$d/build.log" 2>&1
  if (cd "$ROOT/../../.." && "$d/obj/Vtb_native") >"$d/run.log" 2>&1; then
    echo "SURVIVED: $1"; exit 1
  fi
  KILLED=$((KILLED+1)); echo "killed: $1 ($(grep -m1 'native:' "$d/run.log" | cut -c1-90))"
}
run_mutant ready_ignored       intel_8008_native.sv 's/S_T2, S_WAIT: ts <= ready ? S_T3 : S_WAIT;/S_T2, S_WAIT: ts <= S_T3;/'
run_mutant no_wait_hold        intel_8008_native.sv 's/S_T2, S_WAIT: ts <= ready ? S_T3 : S_WAIT;/S_T2: ts <= ready ? S_T3 : S_WAIT; S_WAIT: ts <= S_T3;/'
run_mutant int_mid_instruction intel_8008_native.sv 's/assign start_int = interrupt_i \&\& next_pci;/assign start_int = interrupt_i;/'
run_mutant int_ignored_stopped intel_8008_native.sv 's/if (interrupt_i) begin/if (1'"'"'b0) begin/'
run_mutant sync_phase          intel_8008_native.sv 's/assign sync = !phase;/assign sync = phase;/'
run_mutant lmr_two_exec        intel_8008.sv 's/pci_exec = c\[5:3\] == 3.d7 ? 2.d1/pci_exec = c[5:3] == 3'"'"'d7 ? 2'"'"'d2/'
run_mutant ret_cond_exec       intel_8008.sv 's/pci_exec = cond ? 2.d2 : 2.d0;/pci_exec = 2'"'"'d2;/'
run_mutant jump_not_taken_exec intel_8008.sv 's/exec_n = (op\[2\] || (op\[5\] == flag_bit(op\[4:3\]))) ? 2.d2 : 2.d0;/exec_n = 2'"'"'d2;/'
run_mutant pcw_data_late       intel_8008_native.sv 's/S_T3: if (cyc_type == 2.d3) begin/S_T3: if (cyc_type == 2'"'"'d3 \&\& phase) begin/'
run_mutant cc_swap             intel_8008_native.sv "s/2'd1: cc = 2'b10;/2'd1: cc = 2'b01;/"
run_mutant bus_contention_t3   intel_8008_native.sv "s/S_T3: if (cyc_type == 2'd3) begin/S_T3: if (1'b1) begin/"
echo "PASS: $KILLED of $N native mutants killed"
