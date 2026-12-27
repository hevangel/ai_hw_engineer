#!/usr/bin/env bash
# Bounded formal checks of the Cyrix configuration registers and cache with
# the Yosys built-in SAT engine. These are not unbounded proofs.
set -euo pipefail

common=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$common"
log=$(mktemp)
trap 'rm -f "$log"' EXIT
depth=${CYRIX_FORMAL_DEPTH:-12}

bmc() { # label depth sources-and-setup
    echo "=== $1: bounded to $2 cycles ==="
    if ! yosys -p "$3; flatten; memory -nordff; async2sync; dffunmap; \
            sat -seq $2 -prove-asserts -set-assumes -set-init-zero -verify" >"$log" 2>&1; then
        tail -60 "$log"
        exit 1
    fi
    grep -q "no model found: SUCCESS" "$log"
}

for variant in 0 1 2; do
    bmc "config VARIANT $variant" "$depth" \
        "read_verilog -sv -formal src/cyrix_cx486_config.sv formal/config_props.sv; \
         chparam -set VARIANT $variant config_props; prep -top config_props"
done
bmc "cache data integrity, 2 sets per way" "${CYRIX_CACHE_DEPTH:-10}" \
    "read_verilog -sv -formal src/cyrix_cx486_cache.sv formal/cache_props.sv; \
     prep -top cache_props"
echo "PASS: Cyrix Cx486 bounded formal checks"
