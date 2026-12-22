#!/usr/bin/env bash
# Generic Yosys synthesis of the Cyrix-specific modules. The device tops also
# contain the shared Intel 386/486 cores, which these Yosys builds reject, so
# they are not synthesized here (see the member final reports).
set -euo pipefail

common=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
yosys=${CYRIX_YOSYS:-yosys}
sources="src/cyrix_cx486_config.sv src/cyrix_cx486_cache.sv src/cyrix_cx486_m05.sv"
cd "$common"

for top in ${CYRIX_SYNTH_TOPS:-cyrix_cx486_config cyrix_cx486_cache cyrix_cx486_m05}; do
    echo "=== Synthesizing $top ==="
    out=$("$yosys" -p "read_verilog -sv $sources; hierarchy -check -top $top; \
        synth -noshare -flatten -top $top; check -assert; stat" 2>&1) || { echo "$out" | tail -20; exit 1; }
    echo "$out" | grep -E "Number of cells|[0-9]+ cells$" | tail -1
done
echo "PASS: synthesis of the Cyrix modules"
