#!/usr/bin/env sh
set -eu
ROOT="$(cd "$(dirname "$0")/../../../../.." && pwd)"
DES="$ROOT/design/amd_am29xxx/members/am29050"
WORK="$DES/work/formal"
mkdir -p "$WORK"
cd "$DES/formal"
sby -f amd_am29050.sby
for d in amd_am29050_bmc amd_am29050_prove amd_am29050_cover; do
  rm -rf "$WORK/$d"
  mv "$d" "$WORK/$d"
done
echo "=== am29050: formal passed ==="
