# Generic Pentium specification

## QEMU execution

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
Chipset, voltages, clock ratios, cache
timings and pin compatibility are outside scope.

## RTL execution

Each compiled top uses one native CPU with synchronous reset and one
simulation clock. The P5 uses uncacheable 64-bit transfers with BRDY# in
T2. The 486 uses 32-bit word transactions with byte enables. Host RAM is
16 MiB for the 486 and 32 MiB for the P5. A local 64 KiB test ROM
aliases F0000 and FFFF0000. B8000 is a host-observed text buffer. Byte
I/O connects a polled keyboard (60h, 64h), optional ISA 8255 loopback
(300h–303h) and AdLib (388h–389h). No PC BIOS, interrupts or disk controller
in this mode. The included assembly ROM is original to this project.

Memory writes use active-high byte lanes. The board ties cacheability low.
Unused interrupts and snoops are inactive. The P5 wrapper acknowledges
one beat per address strobe. The 486 adapters use the word transaction
ports and the DX gives memory priority over I/O. Capture uses a nominal
two nanoseconds per cycle for display only. Read data is valid on the
enabled lanes immediately before the rising edge. Use io_data for port
traffic and memory_data for RAM or ROM.
