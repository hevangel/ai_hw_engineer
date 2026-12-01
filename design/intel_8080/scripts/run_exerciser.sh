#!/bin/sh
# Optional long regression: Frank Cringle/Ian Bartholomew 8080EXM instruction exerciser
# (2.9e9 instructions, tens of minutes). Not part of run_all.sh unless I8080_LONG=1.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
sh "$SCRIPT_DIR/check_oracle.sh"
WORK_DIR="$DESIGN_DIR/work/software"
mkdir -p "$WORK_DIR"
if [ ! -f "$WORK_DIR/8080EXM.COM" ]; then
    curl --fail --location "https://altairclone.com/downloads/cpu_tests/8080EXM.COM" -o "$WORK_DIR/8080EXM.COM"
fi
echo "6e3286e11bb1a8f47b8ee1280b4a067be813193363e3223c99b0d21912f44aeb  $WORK_DIR/8080EXM.COM" | sha256sum -c -
echo '=== Intel 8080 8080EXM exerciser (oracle/RTL console and checkpoint differential) ==='
start=$(date +%s)
RUN_TIMEOUT=${RUN_TIMEOUT:-14400} sh "$SCRIPT_DIR/run_console.sh" "$WORK_DIR/8080EXM.COM" 8080EXM "$WORK_DIR/exm"
CONSOLE="$WORK_DIR/exm/8080EXM.console"
passes=$(grep -c 'PASS!' "$CONSOLE" || true)
if [ "$passes" != 25 ] || grep -q 'ERROR' "$CONSOLE"; then
    echo "FAIL: expected 25 PASS! groups and no ERROR, got $passes" >&2; tail -5 "$CONSOLE" >&2; exit 1
fi
echo "8080EXM: 25 groups PASS!, total $(($(date +%s)-start)) s"
echo 'Intel 8080 8080EXM exerciser PASSED'
