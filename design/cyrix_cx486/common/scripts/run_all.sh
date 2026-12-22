#!/usr/bin/env bash
# Every Cx486 family check. CYRIX_MEMBERS limits the Linux boot to some of
# cx486slc, cx486dlc and cx486dx.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)
cd "$root"
common=design/cyrix_cx486/common/scripts

bash "$common/run_lint.sh"
bash "$common/run_sim.sh"
bash design/cyrix_cx486/cyrix_cx486dx/scripts/run_sim.sh
bash "$common/run_formal.sh"
bash "$common/run_synth.sh"
# Real software: needs LINUX12_BOOT_DISK and LINUX12_ROOT_DISK.
LINUX12_CPUS="${CYRIX_MEMBERS:-cx486slc cx486dlc cx486dx}" \
    bash system/linux_1_2_13/scripts/run_boot.sh
