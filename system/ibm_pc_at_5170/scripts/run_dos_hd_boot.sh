#!/bin/sh
# End-to-end IBM PC DOS 3.00 fixed-disk test on the VGA AT 5170 machine:
#   Phase 1: boot PC DOS 3.00 from 360 KB floppy (A:), run FDISK to create an
#            active 16-cylinder DOS partition on a blank Type 2 (20 MiB) fixed
#            disk (C:), reboot onto A:, run FORMAT C: /S, and write TESTHD.TXT.
#   Phase 2: cold-boot standalone from C: with NO floppy in A:, run DIR and
#            TYPE TESTHD.TXT, and verify "AT HD OK" on the VGA screen.
#
# Usage: scripts/run_dos_hd_boot.sh /path/to/atbios.bin
# Output: $IBM_PC_AT_WORK_DIR (default work)/dos_hd_boot/
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SYS_DIR=$(dirname "$SCRIPT_DIR")
WORK_DIR=${IBM_PC_AT_WORK_DIR:-$SYS_DIR/work}
if [ "$#" -ne 1 ]; then
    echo "usage: $0 /path/to/atbios.bin" >&2
    exit 2
fi

HOST_LINE=$(AT_HOST_CMOS="$SYS_DIR/tb/cmos_vga_hd2.hex" \
    AT_HOST_OBJ="$WORK_DIR/host/obj_hd2" \
    sh "$SCRIPT_DIR/build_host.sh" "$1" | tail -n 1)
set -- $HOST_LINE
SIM=$2 ROM=$3 VGA=$4
DOS_IMG=$(python3 "$SCRIPT_DIR/get_dos.py")
OUT=$WORK_DIR/dos_hd_boot
rm -rf "$OUT"
mkdir -p "$OUT"
cp "$DOS_IMG" "$OUT/fda.img"

# Blank Type 2 fixed-disk image: 615 cylinders * 4 heads * 17 sectors * 512 bytes = 21,411,840 bytes.
python3 -c "import pathlib, sys; pathlib.Path(sys.argv[1]).write_bytes(b'\x00' * (615 * 4 * 17 * 512))" "$OUT/hd.img"

cat > "$OUT/phase1.script" <<'EOF'
when "Enter new date" Enter
when "Enter new time" Enter
when "A>" "fdisk\n"
when "Enter choice:" "1\n"
when "entire fixed" "n\n"
when "partition size" "16\n"
when "starting cylinder" "0\n"
when "DOS partition created" Esc
wait 20000000
when "Enter choice:" "2\n"
when "want to make active" "1\n"
when "made active" Esc
wait 20000000
when "Enter choice:" Esc
when "Press any key when ready" Enter
when "Enter new date" Enter
when "Enter new time" Enter
when "A>" "format c: /s\n"
when "Proceed with Format" "y\n"
when "bytes available on disk"
wait 20000000 "echo AT HD OK>c:\\testhd.txt\n"
wait 50000000
EOF

cat > "$OUT/phase2.script" <<'EOF'
when "Enter new date" Enter
when "Enter new time" Enter
when "C>" "dir\n"
wait 50000000
when "C>" "type testhd.txt\n"
wait 50000000
EOF

echo "== Phase 1: FDISK (16 cyl) + FORMAT C: /S + write TESTHD.TXT"
start=$(date +%s)
rc=0
"$SIM" "$ROM" "$VGA" "--fda=$OUT/fda.img" "--hda=$OUT/hd.img" --hda-type=2 --write-back \
    --batch=2500000000 --save-every=20000000 --until-script "--script=$OUT/phase1.script" \
    "--out=$OUT/phase1" "--fst=$OUT/unused1.fst" 2> "$OUT/phase1.log" || rc=$?
echo "phase 1 wall time $(( $(date +%s) - start )) s (rc=$rc); $(tail -n 1 "$OUT/phase1.log")"
if [ "$rc" -ne 0 ]; then
    echo "FAIL: phase 1 exited with rc=$rc" >&2
    cat "$OUT/phase1/screen.txt" >&2 || true
    exit 1
fi

python3 - "$OUT/hd.img" <<'EOF'
import pathlib, struct, sys
img = pathlib.Path(sys.argv[1]).read_bytes()
if img[510:512] != b'\x55\xaa':
    raise SystemExit(f'FAIL: missing MBR 55 AA signature, got {img[510:512].hex()}')
active = []
for idx in range(4):
    part = img[446 + idx * 16:446 + (idx + 1) * 16]
    boot_ind, ptype, lba_start, sectors = struct.unpack('<B3xB3xII', part)
    if boot_ind == 0x80 and ptype in (1, 4) and sectors > 0:
        active.append((idx + 1, boot_ind, ptype, lba_start, sectors))
if len(active) != 1:
    raise SystemExit(f'FAIL: expected 1 active DOS partition in MBR, got {active}')
slot, boot_ind, ptype, lba_start, sectors = active[0]
print(f'PASS: MBR partition {slot} boot=0x{boot_ind:02x} type=0x{ptype:02x} start_lba={lba_start} sectors={sectors}')
EOF

echo "== Phase 2: standalone boot from C: (no floppy), DIR, TYPE TESTHD.TXT"
start=$(date +%s)
rc=0
"$SIM" "$ROM" "$VGA" "--hda=$OUT/hd.img" --hda-type=2 --write-back \
    --batch=1500000000 --save-every=20000000 --until-script "--script=$OUT/phase2.script" \
    "--out=$OUT/phase2" "--fst=$OUT/unused2.fst" 2> "$OUT/phase2.log" || rc=$?
echo "phase 2 wall time $(( $(date +%s) - start )) s (rc=$rc); $(tail -n 1 "$OUT/phase2.log")"
if [ "$rc" -ne 0 ]; then
    echo "FAIL: phase 2 exited with rc=$rc" >&2
    cat "$OUT/phase2/screen.txt" >&2 || true
    exit 1
fi

echo "== Phase 2 final screen"
sed 's/^/  | /' "$OUT/phase2/screen.txt" | grep -v '^  | $' || true

python3 - "$OUT/phase2/screen.txt" "$OUT/phase2/status.json" <<'EOF'
import json, sys
screen = open(sys.argv[1]).read()
status = json.load(open(sys.argv[2]))
for bad in ('1780', '1782', '1790', '1791', '301-', '601-', 'Non-System disk', 'Disk Boot failure'):
    if bad in screen:
        raise SystemExit(f'FAIL: unexpected {bad!r} in phase 2 screen:\n{screen}')
for want in ('Version 3.00', 'C>', 'TESTHD   TXT', 'AT HD OK'):
    if want not in screen:
        raise SystemExit(f'FAIL: missing {want!r} in phase 2 screen:\n{screen}')
s = status.get('state', {})
hd = s.get('fixedDisk', {})
fd = s.get('diskette', {})
if hd.get('present') != 1 or hd.get('sectorReads', 0) < 10 or hd.get('irq14', 0) < 10:
    raise SystemExit(f'FAIL: unexpected fixedDisk status: {hd}')
if fd.get('mediaReads', -1) != 0:
    raise SystemExit(f'FAIL: expected diskette mediaReads == 0 on standalone C: boot, got {fd}')
print(f"PASS: PC DOS 3.00 FDISK/FORMAT/C: boot verified (irq14={hd['irq14']}, reads={hd['sectorReads']}, writes={hd['sectorWrites']})")
EOF
