#!/bin/sh
# Run Frank Cringle's ZEXDOC and ZEXALL to completion, 67 test groups each.
#
# Usage: sh design/zilog_z80/scripts/run_zex.sh [zexdoc] [zexall]
# JOBS sets how many parts run at once (default 4). Each program is about
# 5.8 billion instructions, or one and a half hours of processor time.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR="$DESIGN_DIR/work/cpm"
JOBS=${JOBS:-4}
PARTS=12
[ "$#" -gt 0 ] || set -- zexdoc zexall

# This also builds the harness and proves that it works.
sh "$SCRIPT_DIR/run_cpm.sh"
for name in "$@"; do sh "$SCRIPT_DIR/check_image.sh" "$WORK_DIR/$name.com"; done

result=0
for name in "$@"; do
    part=0
    while [ "$part" -lt "$PARTS" ]; do echo "$name $part"; part=$((part + 1)); done
done | xargs -P "$JOBS" -L 1 sh -c '
    "$0/obj_dir/cpm_harness" "$0/$2.com" 100000000000 "Tests complete" "$3" "$1" > "$0/$2.$3.log" 2>&1
' "$WORK_DIR" "$PARTS" || result=1

for name in "$@"; do
    ok=$(cat "$WORK_DIR/$name".[0-9]*.log | grep -c "  OK" || true)
    grep -h "ERROR\|^FAIL" "$WORK_DIR/$name".[0-9]*.log || true
    echo "$name: $ok of 67 groups pass"
    [ "$ok" -eq 67 ] || result=1
done
[ "$result" -eq 0 ] && echo "PASS: $*" || echo "FAIL: $*"
exit "$result"
