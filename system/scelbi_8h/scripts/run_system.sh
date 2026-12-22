#!/bin/sh
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"
python3 "$SYSTEM/scripts/prepare_8h_image.py" flash "$SYSTEM/build/flash.hex"
python3 "$SYSTEM/scripts/prepare_8h_image.py" diag "$SYSTEM/build/diag_p01.hex" --page 01
# Shared SCELBI board built as the 4 KiB 8H profile; the host simulator
# and server are shared with the 8B system (presentation only in JS).
verilator --cc --exe --build -j 4 -Wno-fatal -GMEM_BYTES=4096 --top-module scelbi_8b \
    --Mdir "$SYSTEM/build/obj_dir" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" \
    "$ROOT/system/scelbi_8b/src/scelbi_8b.sv" "$ROOT/system/scelbi_8b/host/simulator.cpp" \
    >"$SYSTEM/build/system_build.log"
export SCELBI_SIMULATOR="$SYSTEM/build/obj_dir/Vscelbi_8b"
export SCELBI_IMAGE="$SYSTEM/build/flash.hex"
export SCELBI_LABEL="SCELBI 8H"
export SCELBI_MEM_BYTES=4096
# Inside the container the server must bind the container interface for the
# -p port mapping to reach it; exposure is gated by the host-side -p address
# (the documented command maps 127.0.0.1 only).
export SCELBI_HOST="${SCELBI_HOST:-0.0.0.0}"
exec python3 "$SYSTEM/host/server.py"
