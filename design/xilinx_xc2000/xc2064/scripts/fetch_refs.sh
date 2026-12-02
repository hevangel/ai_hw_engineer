#!/bin/sh
# Download the third-party XC2064 reference files used by the generator and the oracle into
# work/refs (ignored by Git; the files carry no license that permits redistribution here).
# Source: https://github.com/shirriff/xc2064 at a pinned commit.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
REFS="$DESIGN_DIR/work/refs"
COMMIT=4d35c218f50c1e340158c19d877eaa078751f888
BASE="https://raw.githubusercontent.com/shirriff/xc2064/$COMMIT"
mkdir -p "$REFS"
for f in html/XC2064-def.txt obsolete/test/TEST1.RBT obsolete/test/TEST1.LCA; do
    out="$REFS/$(basename "$f")"
    if [ ! -s "$out" ]; then
        echo "fetch $f"
        curl -fsSL "$BASE/$f" -o "$out"
    fi
done
# Expected SHA-256 digests of the pinned files.
cd "$REFS"
sha256sum -c <<SUMS
5c9d46660ada8476dfead4f40ec7c14cc36dc54e32bd65e84d90b2c7c8042933  XC2064-def.txt
2dcfe07eebb2bd8c82ba5b68a811045b6f495e10990336f8699ef6daa8a8d250  TEST1.RBT
02ecdde55250e3ccdf08bca1f47653c53ae8a0260bf6c1ea296779d53eee274d  TEST1.LCA
SUMS
