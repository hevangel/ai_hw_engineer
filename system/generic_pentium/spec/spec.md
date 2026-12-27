# Generic Pentium specification

Use Socket 7 profiles with PCI and ISA expansion. QEMU TCG's pc board
provides 32 MiB, PIT, interrupt controller, keyboard, floppy drive and
VGA aperture at A0000–BFFFF. Reset starts the packaged SeaBIOS firmware
at the x86 reset vector. BIOS loads the project diagnostic sector at 7C00
or a trusted user-supplied raw floppy. No ROMs are distributed here.

Only power-off permits selection. The shared catalog in
[server.py](../../_socket_pc/server.py) specifies CPU identity and feature
overrides, card buses and QEMU device names. Require one display, at most
one sound and one network adapter. No external network or audio output.

These are functional [QEMU PC models](https://www.qemu.org/docs/master/system/i386/pc.html).
The repository has no Pentium RTL core. Chipset, voltages, clock ratios, cache
timings and pin compatibility are outside scope. No HDL synthesis or formal claims.
