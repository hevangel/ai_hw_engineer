#!/usr/bin/env bash
# Every Cyrix 5x86 check. The last step boots real software and needs
# LINUX12_BOOT_DISK and LINUX12_ROOT_DISK.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."
scripts=design/cyrix_cx5x86/cyrix_cx5x86/scripts

bash "$scripts/run_lint.sh"
bash "$scripts/run_sim.sh"
bash design/i486_reference/scripts/run_arbitration.sh cx5x86 cx5x86wt
bash "$scripts/run_formal.sh"
bash "$scripts/run_synth.sh"
LINUX12_CPUS="${LINUX12_CPUS:-cx5x86 cx5x86wt}" bash system/linux_1_2_13/scripts/run_boot.sh
