#!/bin/sh
# Build the 86Box oracle into <out>/oracle_86box.
# Usage: build.sh <out-dir> [86box-source-dir]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../../.." && pwd)
OUT=$1
BOX=${2:-${BOX86:-$ROOT/external/86box/86Box}}
if [ ! -f "$BOX/src/chipset/intel_sio.c" ]; then
    echo "86Box sources not found in $BOX" >&2
    echo "run: git submodule update --init --checkout --depth 1 external/86box/86Box" >&2
    exit 2
fi
mkdir -p "$OUT"
INC="-I $BOX/src/include -I $BOX/src/cpu -I $BOX/src"
for f in chipset/intel_sio port_92 dma; do
    ${CC:-gcc} -O1 -w $INC -c "$BOX/src/$f.c" -o "$OUT/$(basename $f).o"
done
${CC:-gcc} -O1 -Wall $INC -c "$HERE/oracle.c" -o "$OUT/oracle.o"
${CC:-gcc} -O1 -w -c "$HERE/stubs.c" -o "$OUT/stubs.o"
${CC:-gcc} "$OUT/oracle.o" "$OUT/intel_sio.o" "$OUT/port_92.o" "$OUT/dma.o" \
    "$OUT/stubs.o" -o "$OUT/oracle_86box"
echo "built $OUT/oracle_86box from $(git -C "$BOX" rev-parse HEAD 2>/dev/null || echo 'unknown commit')"
