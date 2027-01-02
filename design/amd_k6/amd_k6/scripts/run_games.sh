#!/usr/bin/env bash
# Boot PC DOS and run shareware Doom 1.9 or Quake 1.06 on the chip.
#
#   run_games.sh doom|quake OUTPUT_DIRECTORY [pc_board options]
#
# GEN=1 or GEN=2 takes the K6-2, Model 8/[7:0] or 8/[F:8], in place of the K6.
# Set PCDOS_DISK, DOOM_ARCHIVE or QUAKE_ARCHIVE, I486_POST_ROM and I486_VGA_ROM
# to the files named in the README of the Am5x86 design. The disk builder and the
# comparison with QEMU are those of that design. With qemu-system-i386 installed,
# the frames are compared with those that QEMU draws from the same disk; QEMU
# needs pixman, for its screendump. GAME_FRAMES sets the number of frames
# (default 30); expect hours per game.
set -euo pipefail
usage() { sed -n '2,12s/^# \{0,1\}//p' "$0" >&2; exit 2; }
[ $# -ge 2 ] || usage
game=$1
case "$game" in
    doom) archive=${DOOM_ARCHIVE:?Set DOOM_ARCHIVE to doom19s.zip} ;;
    quake) archive=${QUAKE_ARCHIVE:?Set QUAKE_ARCHIVE to quake106.zip} ;;
    *) usage ;;
esac
: "${PCDOS_DISK:?Set PCDOS_DISK to PCDOS330-WIN310-VGA.json}"
: "${I486_POST_ROM:?Set I486_POST_ROM to the pinned Bochs legacy BIOS}"
: "${I486_VGA_ROM:?Set I486_VGA_ROM to the pinned Bochs VGA BIOS}"
bios=$(realpath "$I486_POST_ROM")
vga=$(realpath "$I486_VGA_ROM")
pcdos=$(realpath "$PCDOS_DISK")
archive=$(realpath "$archive")
mkdir -p "$2"
output=$(realpath "$2")
if [ -e "$output/run.log" ]; then
    echo "$output already holds a run; choose a new directory" >&2
    exit 2
fi
shift 2

cd "$(dirname "$0")/.."
. scripts/common.sh
tools=../../amd_am5x86/amd_am5x86/scripts
printf '%s  %s\n' \
    ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62 "$bios" \
    157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37 "$vga" | sha256sum --check
python3 $tools/prepare_game_disk.py "$game" "$pcdos" "$archive" "$output/disk.img"
mkdir -p work/pc
verilator --cc --exe --build -j "$JOBS" -O3 -Wno-fatal -Wno-lint -Wno-style -MAKEFLAGS OPT_FAST=-O3 -y src -y ../amd_k6_2/src -GGEN="${GEN:-0}" --Mdir work/pc \
    --top-module tb_pc src/k6_pkg.sv tb/tb_pc.sv tb/pc_board.cpp > work/build_pc.log 2>&1 || { tail -n 30 work/build_pc.log; exit 1; }
work/pc/Vtb_pc "$bios" "$vga" "$output/disk.img" "$output" --frames "${GAME_FRAMES:-30}" "$@" | tee "$output/run.log"
if command -v qemu-system-i386 > /dev/null; then
    # One reference run can miss a picture that is shown briefly.
    captures=()
    for run in 1 2 3; do
        python3 $tools/capture_reference.py "$output/disk.img" "$output/reference$run" $((4 * ${GAME_FRAMES:-30} + 100)) &
        captures+=($!)
    done
    for capture in "${captures[@]}"; do wait "$capture"; done
    python3 $tools/compare_frames.py "$output" "$output"/reference[123]
else
    echo "qemu-system-i386 not found: frames were not compared"
fi
