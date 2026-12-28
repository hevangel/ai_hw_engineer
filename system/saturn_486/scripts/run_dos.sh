#!/bin/sh
# Boot FreeDOS on the board from an ATA disk. BIOS_ROM and VGA_ROM are the
# pinned Bochs images, DOS_DISK the pinned FreeDOS 1.4 LiteUSB image
# (FD14LITE.img), as the 486 reference uses it. Takes a long time.
# With CACHED=1 the BIOS gets a boot stub (fw/stub.s) that configures the chip
# set first, so DOS runs with the caches and posting on.
set -eu
cd "$(dirname "$0")/.."
: "${DOS_DISK:?set DOS_DISK to FD14LITE.img}"
: "${VGA_ROM:?set VGA_ROM to the pinned VGA BIOS}"
mkdir -p work
# a copy whose startup files print a marker; the script checks the image's hash
python3 -I ../../design/i486_reference/scripts/prepare_dos_disk.py \
    "$DOS_DISK" work/freedos.img
extra=
if [ -n "${CACHED:-}" ]; then
    as --32 -o work/stub.o fw/stub.s
    ld -m elf_i386 -Ttext=0xFA400 --oformat binary -o work/stub.bin work/stub.o
    python3 -I scripts/patch_bios.py "${BIOS_ROM:?}" work/stub.bin work/bios_cached.rom
    BOOT_ROM=$PWD/work/bios_cached.rom
    export BOOT_ROM
    extra=+cached
fi
sh scripts/run_sim.sh $extra +disk=work/freedos.img +cycles=4000000000 +trace \
    "+screen=I486 DOS BOOT OK"
