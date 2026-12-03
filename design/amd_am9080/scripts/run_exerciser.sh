#!/bin/sh
# Optional long regression: Frank Cringle/Ian Bartholomew 8080EXM instruction exerciser
# (2.9e9 instructions, tens of minutes). Not part of run_all.sh unless AM9080_LONG=1.
# Note: 8080EXM embeds Intel 8080 CRC32 signatures; because AMD Am9080A clears AC on
# ANA/ANI (handbook 3-10/3-11, Demin physical-chip tests), the aluop groups that exercise
# ANA/ANI report a CRC difference relative to Intel 8080, while the Am9080A RTL and the
# AMD-adapted oracle must agree byte-for-byte on console output and all checkpoints.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/software"
mkdir -p "$WORK_DIR"
if [ ! -f "$WORK_DIR/8080EXM.COM" ]; then
    curl --fail --location "https://altairclone.com/downloads/cpu_tests/8080EXM.COM" -o "$WORK_DIR/8080EXM.COM"
fi
echo "6e3286e11bb1a8f47b8ee1280b4a067be813193363e3223c99b0d21912f44aeb  $WORK_DIR/8080EXM.COM" | sha256sum -c -
echo '=== Am9080A 8080EXM exerciser (oracle/RTL console and checkpoint differential) ==='
start=$(date +%s)
RUN_TIMEOUT=${RUN_TIMEOUT:-14400} sh "$SCRIPT_DIR/run_console.sh" "$WORK_DIR/8080EXM.COM" 8080EXM "$WORK_DIR/exm"
CONSOLE="$WORK_DIR/exm/8080EXM.console"
grep -q 'Tests complete' "$CONSOLE"
echo "8080EXM: oracle and RTL console/checkpoints identical, total $(($(date +%s)-start)) s"
echo 'Am9080A 8080EXM exerciser differential PASSED'
