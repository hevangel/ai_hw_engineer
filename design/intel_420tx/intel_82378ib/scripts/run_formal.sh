#!/bin/sh
# Arbiter, BIOS timer, PCI target and master, ISA controller, scatter/gather, buffer, ISA master and chip
# select proofs. SBY may name the sby command (default: sby).
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
W=$HERE/work/formal
mkdir -p "$W"
for n in sio_arbiter sio_bios_timer sio_pci_target sio_pci_master sio_isa sio_sg sio_lbuf sio_pwb sio_isamaster sio_ecs; do
    ( cd "$HERE/formal" && ${SBY:-sby} -f --prefix "$W/$n" "$n.sby" ) > "$W/$n.log" 2>&1 ||
        { echo "formal FAIL: $W/$n.log" >&2; exit 1; }
    echo "$n: prove and cover PASS"
done
