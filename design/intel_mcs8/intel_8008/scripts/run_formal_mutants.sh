#!/bin/sh
# Formal negative controls (issue #318): each RTL mutant must make a bounded
# SymbiYosys check FAIL. A mutant that passes means the properties cannot see
# that class of bug, so the script fails. Mutants run in parallel (CPU-bound).
# Usage: run_formal_mutants.sh [jobs]   (default: nproc)
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
B="$ROOT/build/formal_mutants"
JOBS=${1:-$(nproc 2>/dev/null || echo 4)}
rm -rf "$B"; mkdir -p "$B"

# name | file | top (core or native) | sed expression
cat >"$B/list.txt" <<'EOF'
ring_depth_ret|intel_8008.sv|core|0,/n_pc = ring\[sp - 3'd1\];/s//n_pc = ring[sp - 3'd2];/
ring_push_lost|intel_8008.sv|core|s/ring\[sp\] <= stk_wdata;/ring[sp] <= ring[sp];/
ring_sp_skip|intel_8008.sv|core|0,/n_sp = sp + 3'd1;/s//n_sp = sp + 3'd2;/
cal_ret_addr|intel_8008.sv|core|s/stk_wdata = pc + 14'd1;/stk_wdata = pc;/
pc_imm_skip|intel_8008.sv|core|0,/n_pc = pc + 14'd1;/s//n_pc = pc + 14'd2;/
flag_suppress|intel_8008.sv|core|s/{n_zero, n_sign, n_parity} = alu_q\[11:9\];/;/g
carry_suppress|intel_8008.sv|core|s/n_carry = alu_q\[12\];/n_carry = carry;/g
ready_ignored_core|intel_8008.sv|core|s/if (ready) begin/if (1'b1) begin/g
phase_sync_alter|intel_8008_native.sv|native|s/assign sync = !phase;/assign sync = phase;/
phase_commit_twice|intel_8008_native.sv|native|s/assign core_ready = ts == S_T3 \&\& phase;/assign core_ready = ts == S_T3;/
wait_ready_ignored|intel_8008_native.sv|native|s/S_T2, S_WAIT: ts <= ready ? S_T3 : S_WAIT;/S_T2, S_WAIT: ts <= S_T3;/
bus_contention_t3|intel_8008_native.sv|native|s/S_T3: if (cyc_type == 2'd3) begin/S_T3: if (1'b1) begin/
int_mid_instruction|intel_8008_native.sv|native|s/assign start_int = interrupt_i \&\& next_pci;/assign start_int = interrupt_i;/
stopped_deaf|intel_8008_native.sv|native|s/if (interrupt_i) begin/if (1'b0) begin/
int_dropped|intel_8008_native.sv|native|s/assign start_int = interrupt_i \&\& next_pci;/assign start_int = 1'b0;/
EOF

run_one() { # line
  name=$(echo "$1" | cut -d'|' -f1); file=$(echo "$1" | cut -d'|' -f2)
  top=$(echo "$1" | cut -d'|' -f3); expr=$(echo "$1" | cut -d'|' -f4-)
  d="$B/$name"; mkdir -p "$d"
  cp "$ROOT/src/intel_8008.sv" "$ROOT/src/intel_8008_native.sv" "$d/"
  sed -i "$expr" "$d/$file"
  if cmp -s "$ROOT/src/$file" "$d/$file"; then echo "NOCHANGE $name"; return; fi
  if [ "$top" = core ]; then
    defs="-D FORMAL"; srcs="intel_8008.sv"; t=intel_8008; depth=14
  else
    defs="-D FORMAL_NATIVE"; srcs="intel_8008.sv intel_8008_native.sv"; t=intel_8008_native; depth=30
  fi
  cat >"$d/m.sby" <<EOF
[options]
mode bmc
depth $depth
[engines]
abc bmc3
[script]
read -formal $defs $srcs
prep -top $t
[files]
intel_8008.sv
intel_8008_native.sv
EOF
  (cd "$d" && timeout 1500 sby -f m.sby >sby.log 2>&1) || true
  # Only an engine FAIL (a counterexample) kills a mutant; a parse or tool
  # error does not. (The yowasp witness converter can crash after the engine
  # has reported FAIL; the engine verdict is what counts.)
  if grep -q 'returned FAIL' "$d/sby.log"; then
    echo "killed $name: $(grep -m1 -o 'Assert failed in.*' "$d/sby.log" | cut -c1-100)"
  elif grep -q 'DONE (PASS' "$d/sby.log"; then
    echo "SURVIVED $name"
  else
    echo "NOCHANGE $name: tool error, see $d/sby.log"
  fi
}
export B ROOT
N=$(wc -l <"$B/list.txt")
while IFS= read -r line; do
  while [ "$(jobs -p | wc -l)" -ge "$JOBS" ]; do sleep 1; done
  run_one "$line" >"$B/$(echo "$line" | cut -d'|' -f1).result" &
done <"$B/list.txt"
wait
cat "$B"/*.result
K=$(cat "$B"/*.result | grep -c '^killed' || true)
if grep -q -E '^(SURVIVED|NOCHANGE)' "$B"/*.result; then
  echo "FAIL: $K of $N formal mutants killed"; exit 1
fi
echo "PASS: $K of $N formal mutants killed"
