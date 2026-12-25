#!/usr/bin/env bash
# Bounded formal checks with the Yosys built-in SAT engine. These are not
# unbounded proofs.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."
member=design/cyrix_cx5x86/cyrix_cx5x86
log=$(mktemp)
trap 'rm -f "$log"' EXIT

bmc() { # label depth sources-and-setup
    echo "=== $1: bounded to $2 cycles ==="
    if ! yosys -p "$3; flatten; memory -nordff; async2sync; dffunmap; opt -full; \
            sat -seq $2 -prove-asserts -set-assumes -set-init-zero -verify" >"$log" 2>&1; then
        tail -60 "$log"
        exit 1
    fi
    grep -q "no model found: SUCCESS" "$log"
}

bmc "instruction buffer contents" "${CX5X86_PREFETCH_DEPTH:-6}" \
    "read_verilog -sv -formal $member/src/cyrix_cx5x86_prefetch.sv $member/formal/prefetch_props.sv; \
     prep -top prefetch_props"
bmc "load bypass and forwarding" "${CX5X86_BUFFER_DEPTH:-10}" \
    "read_verilog -sv -formal design/intel_80486dx/src/intel_80486dx_write_buffer.sv \
     $member/formal/write_buffer_props.sv; prep -top write_buffer_props"
echo "PASS: Cyrix 5x86 bounded formal checks"
