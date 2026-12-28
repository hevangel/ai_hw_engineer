#!/bin/sh
# Boot a PC BIOS on the Pentium core through both chips.
#   BIOS=/path/to/BIOS-bochs-legacy VGABIOS=/path/to/vgabios.bin \
#       scripts/run_bios.sh [max clocks] [clocks per PIT input]
# The images are the open-source Bochs legacy BIOS and LGPL VGA BIOS (Debian
# and Ubuntu packages bochsbios and vgabios); they are not part of this
# repository. Three runs: the L1 snoop ROM, the BIOS alone, and the BIOS after
# tb/board_init.S with a boot disk. It takes about an hour.
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
D=$(cd "$HERE/.." && pwd)
W=$HERE/work
BIOS=${BIOS:-/usr/share/bochs/BIOS-bochs-legacy}
[ -r "$BIOS" ] || { echo "no BIOS image at $BIOS; set BIOS=" >&2; exit 1; }
VGABIOS=${VGABIOS:-/usr/share/vgabios/vgabios.bin}
[ -r "$VGABIOS" ] || { echo "no video BIOS at $VGABIOS; set VGABIOS=" >&2; exit 1; }
mkdir -p "$W"
P5=$D/intel_pentium/p5
. "$P5/scripts/core_sources.sh"
SRC=
for f in $P5_CPU_SRC; do SRC="$SRC $P5/$f"; done
# shellcheck disable=SC2086
verilator --cc --exe --build -j 4 -O3 -CFLAGS -O2 -Wno-fatal -Wno-lint \
    -Wno-style --unroll-count 1024 --top-module tb_p5 --Mdir "$W/obj_p5" -o p5 "$HERE"/tb/tb_p5.sv "$HERE"/tb/tb_vga_card.sv \
    $SRC "$HERE"/src/*.sv "$HERE"/amd_640/src/*.sv "$HERE"/amd_645/src/*.sv \
    "$D"/intel_8259/src/intel_8259.sv "$D"/intel_8237/src/intel_8237.sv \
    "$D"/intel_8253_8254/src/intel_8253_8254.sv \
    "$D"/motorola_mc146818/src/motorola_mc146818.sv \
    "$HERE"/tb/tb_p5.cpp > "$W/verilator_p5.log" 2>&1 ||
    { cat "$W/verilator_p5.log"; exit 1; }
asm() {  # <source> <output name>
    as --32 "$HERE/tb/$1.S" -o "$W/$1.o"
    ld -m elf_i386 -Ttext "$2" -e start --oformat binary "$W/$1.o" -o "$W/$1.bin"
}
# L1 snoop check with a ROM of our own
asm snoop_test 0
asm board_init 0xa000
asm boot_disk 0x7c00
"$W/obj_p5/p5" "$W/snoop_test.bin" "$VGABIOS" 200000 2 > "$W/snoop.log"
cat "$W/snoop.log"
# 10 MB disk: the boot record, then words 0, 1, 2 ... from sector 2
python3 -c 'import struct, sys
d = bytearray(20160 * 512)
d[:512] = open(sys.argv[1], "rb").read()
d[512:512 + 4096] = struct.pack("<2048H", *range(2048))
open(sys.argv[2], "wb").write(d)' "$W/boot_disk.bin" "$W/disk.img"
# BIOS alone, then board init and a boot from the disk
"$W/obj_p5/p5" "$BIOS" "$VGABIOS" "${1:-60000000}" "${2:-2}" | tee "$W/post.log"
"$W/obj_p5/p5" "$BIOS" "$VGABIOS" "${1:-60000000}" "${2:-2}" \
    "$W/board_init.bin" "$W/disk.img" | tee "$W/disk.log"
grep -q '^PASS' "$W/post.log" && grep -q '^PASS' "$W/disk.log"
