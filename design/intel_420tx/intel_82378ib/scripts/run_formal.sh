#!/bin/sh
# Arbiter, BIOS timer and PCI target proofs. SBY may name the sby command (default: sby).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"
for n in sio_arbiter sio_bios_timer sio_pci_target; do
    ( cd "$HERE/formal" && ${SBY:-sby} -f --prefix "$W/$n" "$n.sby" ) > "$W/$n.log" 2>&1 ||
        { echo "formal FAIL: $W/$n.log" >&2; exit 1; }
    echo "$n: prove and cover PASS"
done
