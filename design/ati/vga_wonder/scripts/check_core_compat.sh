#!/bin/sh
# Run design/ibm_vga's own lockstep tests (directed and random, against its
# reference model) on the core built WITH ATI_VGA_EXT and the new inputs
# unconnected (0): the extension must not change standard VGA behaviour.
# usage: check_core_compat.sh [WORK] [SEEDS] [OPS]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${1:-$ROOT/work}
V=$(CDPATH= cd -- "$ROOT/../../ibm_vga" && pwd)
mkdir -p "$WORK/compat/scripts"
cp "$V"/scripts/*.py "$WORK/compat/scripts/"
sed -e 's/--x-assign 0 --x-initial 0 -Wno-fatal/--x-assign 0 --x-initial 0 -Wno-fatal +define+ATI_VGA_EXT/' \
    -e "s#\"\$SRC/vga_plane_ram.sv\"#\"$ROOT/src/ati_vga_plane_ram.sv\"#" \
    -e "s#^ROOT=.*#ROOT=$V#" -e "s#^S=\$ROOT/scripts#S=$WORK/compat/scripts#" \
    -e "s#^FW=.*#FW=$WORK/compat/firmware#" -e "s#\"\$ROOT/work\"#\"$WORK/compat\"#g" \
    "$V/scripts/run_sim.sh" >"$WORK/compat/scripts/run_sim.sh"
mkdir -p "$WORK/compat/firmware"
VGA_WORK_DIR="$WORK/compat" VGA_SKIP_BIOS=1 VGA_NO_COVERAGE_GATE=1 \
    sh "$WORK/compat/scripts/run_sim.sh" "${2:-8}" "${3:-600}"
