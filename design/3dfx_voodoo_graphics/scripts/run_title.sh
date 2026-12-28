#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
capture=$(realpath "$1")
adjusted=$(mktemp -d "$capture/title.XXXXXX")
(
    cd "$adjusted"
    "$capture/host" "$capture/game/tomb3dem/TOMB.EXE" --mame-clip
)
python3 - "$capture/game" "$adjusted" <<'PY'
from pathlib import Path
from hashlib import sha256
import struct
import sys

def title(folder):
    # Compare exactly what the PCI bench replays. The skipped intro can
    # vary between runs even when both title command streams are identical.
    data = (Path(folder) / "sst1.trace").read_bytes()
    swaps = 0
    for i, (address, _, _) in enumerate(struct.iter_unpack("<III", data)):
        if address != 0x128:
            continue
        swaps += 1
        if swaps == 136:
            first = i + 1
        elif swaps == 138:
            if i + 1 - first != 138787:
                raise SystemExit("Unexpected title write count")
            return data[first * 12 : (i + 1) * 12]
    raise SystemExit("Missing title swaps")

original, corrected = map(title, sys.argv[1:])
if original != corrected:
    raise SystemExit("MMIO writes differ in the title workload")
print("Matched 138787 title writes, SHA-256", sha256(original).hexdigest())

def pixels(folder):
    data = (Path(folder) / "reference_137.rgb565").read_bytes()
    return struct.unpack("<307200H", data)
original, corrected = map(pixels, sys.argv[1:])
changed = [i for i, (a, b) in enumerate(zip(original, corrected)) if a != b]
if changed != list(range(639, 640 * 480, 640)):
    raise SystemExit("Unexpected change outside the exclusive right clip edge")
print("Reference comparison changed all 480 pixels in column 639 only")
PY
TOMB_TRACE="$adjusted" LAST_SWAP=137 ./scripts/run_sim.sh
