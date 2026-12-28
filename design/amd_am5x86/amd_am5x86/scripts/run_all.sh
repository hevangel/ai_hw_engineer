#!/usr/bin/env bash
# Release gate: lint, simulation, formal checks, synthesis, and a boot of
# Linux 1.2.13 in both cache modes. The boot needs LINUX12_BOOT_DISK and
# LINUX12_ROOT_DISK (see system/linux_1_2_13); SKIP_SOFTWARE=1 leaves it out.
set -eu
scripts=$(cd "$(dirname "$0")" && pwd)
"$scripts/run_lint.sh"
"$scripts/run_sim.sh"
"$scripts/../../../i486_reference/scripts/run_arbitration.sh" am5x86
"$scripts/run_formal.sh"
"$scripts/run_synth.sh" > /dev/null
echo "PASS: synthesis"
if [ -n "${SKIP_SOFTWARE:-}" ]; then
    echo "SKIPPED: Linux 1.2.13 boot (SKIP_SOFTWARE is set)"
else
    boot=$scripts/../../../../system/linux_1_2_13/scripts/run_boot.sh
    LINUX12_CPUS=am5x86 bash "$boot" & first=$!
    LINUX12_CPUS=am5x86wt bash "$boot" & second=$!
    wait "$first"
    wait "$second"
fi
echo "=== Am5x86 gate completed ==="
