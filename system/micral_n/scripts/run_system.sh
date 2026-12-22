#!/bin/sh
# Build and run the Micral N virtual platform (web, tui, or cli).
#
# Environment:
#   MICRAL_UI     web (default), tui, or cli
#   MICRAL_PORT   HTTP port (default 8080)
#   MICRAL_HOST   HTTP bind address in web mode (default 0.0.0.0)
#   MICRAL_ROM    mo5 (default) or monitor (selects image when MICRAL_IMAGE unset)
#   MICRAL_IMAGE  explicit .hex memory image path
set -eu
SYSTEM=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ROOT=$(dirname "$(dirname "$SYSTEM")")
mkdir -p "$SYSTEM/build"

python3 "$SYSTEM/scripts/prepare_image.py" \
    "$SYSTEM/src/rom/mo5_input_output.bin" "$SYSTEM/build/mo5_input_output.hex"
python3 "$SYSTEM/scripts/prepare_rom_image.py" \
    "$SYSTEM/src/rom/micral_bootloader.bin" "$SYSTEM/src/rom/micral_monitor.bin" \
    "$SYSTEM/build/micral_rom.hex"

verilator --cc --exe --build -j 4 -Wno-fatal --trace-fst --trace-depth 2 \
    --top-module micral_n \
    --Mdir "$SYSTEM/build/obj_dir" \
    "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008.sv" "$ROOT/design/intel_mcs8/intel_8008/src/intel_8008_native.sv" "$ROOT/design/intel_mcs8/intel_8008/board/intel_8008_bus.sv" \
    "$SYSTEM/src/micral_n.sv" "$SYSTEM/host/simulator.cpp" \
    >"$SYSTEM/build/system_build.log"

export MICRAL_SIMULATOR="$SYSTEM/build/obj_dir/Vmicral_n"
if [ -z "${MICRAL_IMAGE:-}" ]; then
    if [ "${MICRAL_ROM:-mo5}" = "monitor" ]; then
        export MICRAL_IMAGE="$SYSTEM/build/micral_rom.hex"
    else
        export MICRAL_IMAGE="$SYSTEM/build/mo5_input_output.hex"
    fi
fi

UI_MODE="${MICRAL_UI:-web}"
PORT="${MICRAL_PORT:-8080}"
export MICRAL_PORT="$PORT"

case "$UI_MODE" in
    web)
        # Inside the container the server binds the container interface so -p
        # port mapping can reach it; host-side -p gates exposure.
        export MICRAL_HOST="${MICRAL_HOST:-0.0.0.0}"
        exec python3 "$SYSTEM/host/server.py"
        ;;
    tui|cli)
        export MICRAL_HOST="${MICRAL_HOST:-127.0.0.1}"
        export MICRAL_QUIET=1
        python3 "$SYSTEM/host/server.py" >"$SYSTEM/build/server.log" 2>&1 &
        SERVER_PID=$!
        trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT INT TERM
        python3 - "$PORT" <<'PY'
import sys, time, urllib.request
url = f"http://127.0.0.1:{sys.argv[1]}/api/health"
deadline = time.monotonic() + 15.0
while time.monotonic() < deadline:
    try:
        with urllib.request.urlopen(url, timeout=2) as r:
            if r.status == 200:
                sys.exit(0)
    except Exception:
        time.sleep(0.1)
sys.exit("Timed out waiting for Micral N server")
PY
        if [ "$UI_MODE" = tui ]; then
            python3 "$SYSTEM/host/panel_tui.py" --url "http://127.0.0.1:$PORT"
        else
            python3 "$SYSTEM/host/panel_cli.py" --url "http://127.0.0.1:$PORT" repl
        fi
        ;;
    *)
        echo "Unknown MICRAL_UI: $UI_MODE (expected web, tui, or cli)" >&2
        exit 2
        ;;
esac
