#!/bin/sh
# Download the third-party XC2064 reference files used by the generators and the oracles into
# work/refs (ignored by Git) and check their SHA-256 digests.
#   github.com/shirriff/xc2064 @ 4d35c218 (no license: bit map and the XACT TEST1 pair)
#   github.com/rates37/openxc2064 @ db348a02 (MIT: bitstreams generated with Xilinx XACT)
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DESIGN_DIR=$(dirname "$SCRIPT_DIR")
REFS="$DESIGN_DIR/work/refs"
SHIRRIFF="https://raw.githubusercontent.com/shirriff/xc2064/4d35c218f50c1e340158c19d877eaa078751f888"
OPENXC="https://raw.githubusercontent.com/rates37/openxc2064/db348a02ba11e38e903714e2475c296795f5925a"
mkdir -p "$REFS"
fetch() {  # fetch <url> <file>
    if [ ! -s "$REFS/$2" ]; then
        echo "fetch $2"
        curl -fsSL "$1" -o "$REFS/$2"
    fi
}
for f in html/XC2064-def.txt html/iob.js obsolete/test/TEST1.RBT obsolete/test/TEST1.LCA; do
    fetch "$SHIRRIFF/$f" "$(basename "$f")"
done
fetch "$OPENXC/hardware/bitstreams/AND_OR.BIT" AND_OR.BIT
for n in BIG BIG2 COUNTER LUT2 LUT3 LUT4 LUT_TEST PIN_FIND; do
    fetch "$OPENXC/bitstream/XACT_comparisons/$n.BIT" "$n.BIT"
done
cd "$REFS"
sha256sum -c --quiet <<SUMS
5c9d46660ada8476dfead4f40ec7c14cc36dc54e32bd65e84d90b2c7c8042933  XC2064-def.txt
5dcd740c124e09ea551f8aa81f3ad316d3d4dda717b0001a6af2f78f20bcb4f8  iob.js
2dcfe07eebb2bd8c82ba5b68a811045b6f495e10990336f8699ef6daa8a8d250  TEST1.RBT
02ecdde55250e3ccdf08bca1f47653c53ae8a0260bf6c1ea296779d53eee274d  TEST1.LCA
79512f30a021891ff481c6fd335771ab51b323ffd440432e8e91f8d9aaaf288b  AND_OR.BIT
fca3ac4d406f7adee24e637a2aa5c0179029248f38dd065b2c26e2c3a12bf5c5  BIG.BIT
e2c6a2c74a5cc0d3c114500bc3d0900a189113bcb97686d51d81bfdc5adfd268  BIG2.BIT
2845c6c1e043de9aae0493663fef15a59dcf8c98ff2fad2edd4d4606703343ee  COUNTER.BIT
497bb981f8fc3a0188642f7e578bca328cedd34f98285a877638e7ce5692a7da  LUT2.BIT
22ddfffce2ec421c3944818c74acced846e46c32c385d07075d3740c700c03a3  LUT3.BIT
538b0093b8c460c30435416974f2a66fa9282846128da00713a3edf4cbc7c4a8  LUT4.BIT
89e598e5383c711bb7bc928611fb61540efbf314c326d9ca55dfd714f8d6916e  LUT_TEST.BIT
1f70fd127d2542c3666cf9a8bc8b7f8ca37e0333e7f7a2089f46a13adb89256e  PIN_FIND.BIT
SUMS
echo "references verified"
