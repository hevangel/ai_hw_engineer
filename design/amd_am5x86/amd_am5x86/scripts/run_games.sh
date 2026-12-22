#!/usr/bin/env bash
# Boot PC DOS and run shareware Doom 1.9 or Quake 1.06 on the chip.
#
#   run_games.sh doom|quake OUTPUT_DIRECTORY [pc_board options]
#
# Set PCDOS_DISK, DOOM_ARCHIVE or QUAKE_ARCHIVE, I486_POST_ROM and I486_VGA_ROM
# to the files named in the README. With qemu-system-i386 installed, the frames
# are compared with those that QEMU draws from the same disk. GAME_FRAMES sets
# the number of frames (default 30); expect one to three hours per game.
set -euo pipefail
usage() { sed -n '2,11s/^# \{0,1\}//p' "$0" >&2; exit 2; }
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
. scripts/sources.sh
printf '%s  %s\n' \
    ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62 "$bios" \
    157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37 "$vga" | sha256sum --check
python3 scripts/prepare_game_disk.py "$game" "$pcdos" "$archive" "$output/disk.img"
verilator --cc --exe --build --savable -O3 --x-assign fast --x-initial fast --noassert \
    -Wno-fatal -Wno-lint -Wno-style -j 4 -CFLAGS "-O3 -std=c++17" -MAKEFLAGS OPT_FAST=-O3 \
    --top-module amd_am5x86 --Mdir "$output/obj" "${includes[@]}" "${shared[@]}" "${chip[@]}" \
    "$PWD/tb/pc_board.cpp" > "$output/build.log" 2>&1 || { tail -n 30 "$output/build.log"; exit 1; }
"$output/obj/Vamd_am5x86" "$bios" "$vga" "$output/disk.img" "$output" \
    --frames "${GAME_FRAMES:-30}" "$@" | tee "$output/run.log"
if command -v qemu-system-i386 > /dev/null; then
    # One reference run can miss a picture that is shown briefly.
    captures=()
    for run in 1 2 3; do
        python3 scripts/capture_reference.py "$output/disk.img" "$output/reference$run" \
            $((4 * ${GAME_FRAMES:-30} + 100)) &
        captures+=($!)
    done
    for capture in "${captures[@]}"; do wait "$capture"; done
    python3 scripts/compare_frames.py "$output" "$output"/reference[123]
else
    echo "qemu-system-i386 not found: frames were not compared"
fi
