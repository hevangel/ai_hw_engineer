#!/bin/sh
# Core, processor bus, PCI master, DRAM, PCI target and cache invariants. SBY may name the sby command (default: sby).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"
for n in cdc host pci dram target l2 mpost; do
    ( cd "$HERE/formal" && ${SBY:-sby} -f --prefix "$W/$n" "$n.sby" ) > "$W/$n.log" 2>&1 ||
        { echo "formal FAIL: $W/$n.log" >&2; exit 1; }
    echo "$n: prove and cover PASS"
done
