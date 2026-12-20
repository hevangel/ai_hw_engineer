#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29240"
WORK="$DES/work/formal"
mkdir -p "$WORK"
cd "$DES/formal"
sby -f amd_am29240.sby
for d in amd_am29240_bmc amd_am29240_prove amd_am29240_cover; do
  rm -rf "$WORK/$d"
  mv "$d" "$WORK/$d"
done
echo "=== am29240: formal passed ==="
