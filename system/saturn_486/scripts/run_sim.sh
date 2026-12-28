#!/bin/sh
# Build the board and boot a BIOS on it. BIOS_ROM (64 KB) and VGA_ROM (32 KB)
# are the pinned Bochs images; see the README. BOOT_ROM, if set, is run instead
# of BIOS_ROM (run_dos.sh uses it for the patched copy). Extra arguments go to the model.
set -eu
cd "$(dirname "$0")/.."
: "${BIOS_ROM:?set BIOS_ROM to the pinned BIOS image}"
check() {
    actual=$(sha256sum -- "$1"); actual=${actual%% *}
    [ "$actual" = "$2" ] || { echo "$1: not the pinned image" >&2; exit 1; }
}
check "$BIOS_ROM" ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62
if [ -n "${VGA_ROM:-}" ]; then
    check "$VGA_ROM" 157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37
fi
. scripts/build.sh
# With no arguments: the whole self test, to the end of the boot attempt.
[ $# -gt 0 ] || set -- +cycles=400000000 "+debug=No bootable device" \
    ${VGA_ROM:+"+screen=Bochs 3.1.devel BIOS"}
./work/obj/saturn "+bios=${BOOT_ROM:-$BIOS_ROM}" ${VGA_ROM:+"+vga=$VGA_ROM"} "$@"
