#!/bin/sh
# Build and run the boot testbench (needs media/ staged by scripts/fetch_media.sh).
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
for f in "$SYSTEM/media/ROM6k.hex" "$SYSTEM/media/ROMs0-C.hex"; do
  if [ ! -f "$f" ]; then
    echo "ERROR: missing $f (run scripts/fetch_media.sh first)" >&2
    exit 1
  fi
done
mkdir -p "$SYSTEM/build"
verilator --binary --timing -Wno-fatal --top-module tb_boot \
  --Mdir "$SYSTEM/build/obj_boot" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" \
  "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" \
  "$SYSTEM"/src/*.sv \
  "$SYSTEM/tb/tb_boot.sv" \
  >"$SYSTEM/build/boot_build.log" 2>&1
(cd "$ROOT" && "$SYSTEM/build/obj_boot/Vtb_boot")
