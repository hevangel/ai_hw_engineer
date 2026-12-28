#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
capture=$(realpath "$1")
core=$capture/core
verilator=${VERILATOR:-verilator}
"$verilator" --cc --exe --build -j 2 --top-module sst1_pci --Mdir "$capture/live" \
    -CFLAGS "-DLIVE -I$core/libretro-common/include" \
    -LDFLAGS "-Wl,--export-dynamic $core/dosbox_pure_libretro.so" \
    src/*.sv fbi/src/*.sv tmu/src/*.sv "$PWD/tb/dosbox_host.cpp" "$PWD/tb/live.cpp"
run=$(mktemp -d "$capture/live-run.XXXXXX")
cd "$run"
"$capture/live/Vsst1_pci" "$capture/game/tomb3dem/TOMB.EXE"
