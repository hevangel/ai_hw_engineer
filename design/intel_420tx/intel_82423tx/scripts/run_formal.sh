#!/bin/sh
# Buffer order and the chip's pin rules. SBY may name the sby command.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"
for n in fifo dpu; do
    ( cd "$HERE/formal" && ${SBY:-sby} -f --prefix "$W/$n" "$n.sby" ) > "$W/$n.log" 2>&1 ||
        { echo "formal FAIL: $W/$n.log" >&2; exit 1; }
    echo "$n: prove and cover PASS"
done
