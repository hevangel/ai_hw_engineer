#!/bin/sh
set -eu
: "${DOSBOX_PURE:?Set DOSBOX_PURE to an absolute DOSBox Pure checkout path}"
: "${TOMB_DEMO:?Set TOMB_DEMO to the absolute path of tr1_3dfx_demo.zip}"
cd "$(dirname "$0")/.."
root=$PWD
mkdir -p work
capture=$(mktemp -d "$root/work/capture.XXXXXX")
cd "$capture"
mkdir core
git -C "$DOSBOX_PURE" archive -o "$capture/core.tar" e39497e7c2a32c67c26e6598dd14f6d58c384bfd
tar -xf core.tar -C core
python3 "$root/tb/capture.py" "$TOMB_DEMO"
make -C core -j 2
c++ -std=c++17 -rdynamic -Icore/libretro-common/include "$root/tb/dosbox_host.cpp" \
    "$capture/core/dosbox_pure_libretro.so" -o host
cd game
../host "$PWD/tomb3dem/TOMB.EXE"
printf 'Replay with TOMB_TRACE=%s ./scripts/run_sim.sh\n' "$PWD"
printf 'Live test with ./scripts/run_live.sh %s\n' "$capture"
printf 'Title comparison with ./scripts/run_title.sh %s\n' "$capture"
