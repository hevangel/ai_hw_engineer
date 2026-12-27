#!/bin/sh
# End-to-end IBM PC AT 5170 fixed-disk POST + INT 13h boot test on the VGA
# machine (AT_HOST_CMOS=tb/cmos_vga_hd2.hex, Type 2 615/4/17 drive C:).
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SYS_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=${IBM_PC_AT_WORK_DIR:-$SYS_DIR/work}
OUT_DIR=$WORK_DIR/hd_boot
if [ "$#" -ne 1 ]; then
    echo "usage: $0 /path/to/atbios.bin" >&2
    exit 2
fi
ROM=$1
mkdir -p "$OUT_DIR"

echo "== build test Type 2 fixed-disk image"
python3 "$SCRIPT_DIR/make_test_hd.py" "$OUT_DIR/hd.img"

echo "== build AT VGA host simulator with tb/cmos_vga_hd2.hex"
HOST_LINE=$(AT_HOST_CMOS="$SYS_DIR/tb/cmos_vga_hd2.hex" \
    AT_HOST_OBJ="$WORK_DIR/host/obj_hd2" \
    sh "$SCRIPT_DIR/build_host.sh" "$ROM" | tail -n 1)
set -- $HOST_LINE
shift
SIM=$1 ROM=$2 VGA=$3

echo "== run: POST + boot from C: (halts on HD PASS)"
"$SIM" "$ROM" "$VGA" --batch=600000000 --out="$OUT_DIR" \
    --hda="$OUT_DIR/hd.img" --hda-type=2 --write-back \
    --save-every=100000000 > "$OUT_DIR/run.log" 2>&1 || rc=$?
rc=${rc:-0}
if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
    cat "$OUT_DIR/run.log" >&2
    exit "$rc"
fi
cat "$OUT_DIR/screen.txt"

python3 - "$OUT_DIR/screen.txt" "$OUT_DIR/status.json" "$OUT_DIR/hd.img" <<'EOF'
import json, sys

screen = open(sys.argv[1]).read()
status = json.load(open(sys.argv[2]))
img = open(sys.argv[3], 'rb').read()

for bad in ('1780', '1782', '1790', '1791', '301-', '601-', 'BAD', 'FAIL'):
    if bad in screen:
        raise SystemExit(f'FAIL: unexpected {bad!r} in screen:\n{screen}')
for want in ('AT HD BOOT TEST', 'HD PARAM OK', 'HD READ OK',
             'HD WRITE OK', 'HD VERIFY OK', 'HD PASS'):
    if want not in screen:
        raise SystemExit(f'FAIL: missing {want!r} in screen:\n{screen}')

state = status.get('state', {})
if not state.get('stopped', '').startswith('halt at=0000:'):
    raise SystemExit(f'FAIL: expected halt in 0000:xxxx, got stopped={state.get("stopped")!r}')
hd = state.get('fixedDisk', {})
if hd.get('present') != 1 or hd.get('irq14', 0) < 5 or hd.get('sectorReads', 0) < 5 or hd.get('sectorWrites', 0) < 1:
    raise SystemExit(f'FAIL: unexpected fixedDisk status: {hd}')

# Verify written sector at C=1, H=0, S=2 -> LBA = (1*4 + 0)*17 + (2-1) = 69
off = 69 * 512
exp = bytes(((i & 0xff) ^ 0x5a) + (i >> 8) & 0xff for i in range(512))
if img[off:off + 512] != exp:
    raise SystemExit('FAIL: written-back sector at LBA 69 (C=1,H=0,S=2) mismatch')

print(f"PASS: AT fixed-disk POST + INT 13h boot + write-back verified (irq14={hd['irq14']}, reads={hd['sectorReads']}, writes={hd['sectorWrites']})")
EOF
