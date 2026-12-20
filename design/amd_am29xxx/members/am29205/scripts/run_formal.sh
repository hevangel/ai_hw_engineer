#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29205"
WORK="$DES/work/formal"
mkdir -p "$WORK"
cd "$DES/formal"
sby -f amd_am29205.sby
for d in amd_am29205_bmc amd_am29205_prove amd_am29205_cover; do
  rm -rf "$WORK/$d"
  mv "$d" "$WORK/$d"
done
echo "=== am29205: formal passed ==="
