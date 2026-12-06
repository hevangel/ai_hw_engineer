# Linux 1.2.13 PC boot fixture

The regression drives the i386DX pin interface with READY# always available and
NA# inactive, and the i486DX word transaction interface with uncached memory.
The fixture supplies 8 MiB of RAM, the low and high aliases of a 64 KiB reset
ROM, a VGA text aperture at `B8000h`, a primary ATA master, and port models
for the two PICs, PIT, RTC, keyboard controller and VGA cursor registers.

At reset, the ROM enters protected mode with the selectors documented in the
Linux 1.2.13 source and transfers to `00100000h`. The fixture loads the
uncompressed image extracted from Slackware 3.0's boot disk and fills the
Linux boot parameter block at `90000h`. Linux sets up its own GDT, IDT,
paging, interrupt handlers and device drivers from that point onward.
The test uses a direct boot handoff with A20 enabled.

The primary ATA master exposes the archived **color** root filesystem on
a read-only Minix partition at `/dev/hda1`. The fixture replaces the archived init executable
within its original Minix file allocation. The kernel, shell and shared
libraries come from the archive. The PIT generates accelerated ticks for
simulation and the PIC model supplies timer and primary IDE interrupts.

The fixture covers the ports and interrupt behavior exercised by the boot
test. It expects a single disk, text output, no x87 workload, and no
external input. [Linux 1.2.13 source](https://cdn.kernel.org/pub/linux/kernel/v1.2/linux-1.2.13.tar.gz)
