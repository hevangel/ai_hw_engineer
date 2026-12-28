# Voodoo Graphics PCI card digital contract

Target the SST-1 0.5 µm chipset, device 1, FBI revision 2 and TMU
revision 1 per the [3dfx revision table](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L745-L754).
The [4 MiB configuration](https://fabiensanglard.net/3dfx_sst1/) gives
each chip an independent 2 MiB bank. PCB identification remains separate
from the chipset revision.

## Bus and memory

Use the SST-1 [3dfx register header](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h),
the [Linux framebuffer driver header](https://github.com/torvalds/linux/blob/master/include/video/sstfb.h)
and the MAME [PCI device](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo_pci.cpp)
and [SST-1 device](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo.cpp)
as independent programming references. Offsets are hexadecimal bytes.

* PCI configuration IDs 121a:0001, class 000000, revision 02. Command bit
  1 enables a 16 MiB prefetchable BAR0. Configuration 40 selects init
  register writes (bit 0), posting (bit 1) and DAC readback (bit 2).
* BAR 000000–3fffff selects registers with bits 13:10 selecting the
  chips. Zero broadcasts. Bit 20 plus fbiInit0 bit 3 byte-swaps writes.
  Bit 21 plus fbiInit3 bit 0 selects grouped parameter triplets.
* BAR 400000–7fffff selects the linear framebuffer (LFB). Software uses
  a 1024-pixel logical stride. Translate to 64 times fbiInit1[7:4] pixels
  per row in memory. Color buffers start at multiples of fbiInit2[19:11]
  4 KiB pages. The third plane is depth/alpha or a third color buffer.
* BAR 800000–9fffff uploads to TMU0. No other texture bank is populated.
  See the [TMU contract](../tmu/spec/spec.md) and [FBI contract](../fbi/spec/spec.md).
* Status 000 reports PCI space, retrace, busy bits, displayed buffer,
  memory FIFO space and pending swaps. 114 selects LFB mode. 128 swaps
  immediately or waits for vertical retrace. 200–230 covers initialization,
  scan timing, CLUT and DAC. Use hSync on+off+2, vSync on+off, horizontal
  back porch+2 and vertical back porch as the visible start relative to
  the end of sync.

## Assumptions

One rising clock, synchronous active-low reset. The host presents one
transaction until ready. MMIO writes may be posted. Reads fence older
transactions except status and retrace. The framebuffer and texture
interfaces transfer on valid and ready, with read data on the same edge.
The framebuffer port uses byte addresses and four byte enables. Scanout
reads a separate 16-bit view of the same framebuffer. Texture addresses wrap
at 2 MiB. These are logical EDO storage transactions. External timing,
pin drive, analog DAC, relay settling and signal integrity require board
models. A pixel enable represents the programmed clock. VGA pass-through
is a digital routing decision, with physical polarity a board property.

## Initialization details

The [vendor video routine](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/init/initvg/video.c#L380-L389)
writes height and width minus one (only X is decremented). The
[board mapper](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/init/initvg/sst1init.c#L257-L267)
uses a power-on strap to determine pass-through polarity. Model the
zero strap with init0 bit 0 low selecting VGA. The
[configuration probe](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/init/initvg/info.c#L168-L195)
selects trexInit1 bit 18 and reconstructs the configuration color
from a dithered 4 × 4 block. The low three bits give revision 1.
The [memory probe](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/init/initvg/info.c#L370-L420)
requires a 2 MiB card to reject writes beyond the end of the auxiliary
surface in 800 × 600 mode. Texture addresses wrap. Framebuffer accesses
beyond populated RAM read as ones and discard writes.

## Physical reference and analog boundary

Use the [Diamond Monster 3D photograph on Wikimedia Commons](https://commons.wikimedia.org/wiki/File:KL_Diamond_Monster3D_Voodoo_1.jpg)
as the board reference. The [original JPEG](https://upload.wikimedia.org/wikipedia/commons/3/33/KL_Diamond_Monster3D_Voodoo_1.jpg)
has SHA-256 `3997f16631c63aeaf2cd9a18b376dcccbc5a5ee8132cb04cf8903fe08a1db06b`.
It shows the following markings.

| Location | Observed marking |
| --- | --- |
| PCB near P1 | Diamond Multimedia © 1997 Rev A |
| U4 | 500-0003-03 BC2822.1 FBI 9721 |
| U12 | 500-0004-02 BC2801.1 TMU 9720 |
| U10 and Y1 | ICS5342-3 GENDAC and 14.31818 |
| U6–U9 and U13–U16 | EtronTech EM614163A-50 |

This is a 1997 board using the first-generation 1996 architecture.
Package suffixes are distinct from the software revision IDs in sst.h.
The software profile assumes FBI 2 and TMU 1. A photograph cannot confirm
the PCI revision readback or strap settings of this specimen. Use the
4 MiB profile with four 256K × 16 devices per bank. A 6 MiB variant is
outside this board target.

The digital boundary provides RGB888, display enable, sync, a pass-through
selection and DAC register behavior. The real monitor path includes an
external DAC, analog switch and VGA cabling. With pass-through selected,
route the other graphics adapter to the monitor externally. With it
deselected, route the DAC output. The model does not determine switch
technology from a photograph or simulate contact delays, RGB levels,
termination, clock jitter, bandwidth or monitor lock.

## EDO pin model

The optional board wrapper assumes four parallel 256K × 16 parts per
bank. Linear 64-bit addresses split into nine row and nine column bits.
Use one active-low CAS per byte, shared active-low RAS, WE and OE per
bank and separate input, output and drive enable for DQ. SST_EN_DRAM_REFRESH
in fbiInit2 enables RAS-only refresh. At an assumed 50 MHz memory clock,
refresh one of 512 rows every 512 cycles plus arbitration delay. Leave two
precharge cycles between accesses. Fetch the next display group 16 pixel
times early, with at least two clocks per pixel and 16 pixels of back
porch. The refresh interval, untiled row layout, clock enables and strobe
schedule are model assumptions. The real DRAM counter, 33 MHz PCI to
50 MHz clock crossings, PCB trace wiring and device setup/hold margins
are unverified. This model is for digital protocol validation.

Use the [DOSBox Pure reset words](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L8440-L8470)
for fbiInit0 through fbiInit4. Video remains blank and in reset until
the driver selects geometry, buffer pages and routing. These are
emulator reset assumptions pending measurements on Rev A.

## PCI error signals and queued swaps

Use the conventional PCI Command and Status fields in
[Linux pci_regs.h](https://github.com/torvalds/linux/blob/master/include/uapi/linux/pci_regs.h).
Assume even parity over AD and C/BE# one cycle later. Check claimed
addresses and accepted write phases. Latch detected parity in bit 31
of configuration dword 04 even with reporting disabled. Bit 6 enables
PERR# for write data. Address parity with bits 6 and 8 set asserts
the open-drain SERR# and sets bit 30. Bits 31 and 30 are write-one to
clear. A parity error does not roll back a completed data transfer.
These are conventional PCI target assumptions pending SST-1 bus traces.

Count each accepted swap until display rotation. Report at most seven
in the [three-bit status field](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L444-L458).
The model counts posted commands even while an older draw occupies the FBI.

## Linear writes and display color

Use [3dfx lfbMode fields](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L93-L130)
and the [reference unpacker](https://github.com/libretro/dosbox-pure/blob/e39497e7c2a32c67c26e6598dd14f6d58c384bfd/src/hardware/voodoo.cpp#L7369-L7557).
Formats 0, 1, 2 and 15 each carry two pixels (565, 555, 1555 or depth).
Formats 4 and 5 carry one 888 or 8888 color. Formats 12 through 14 pair
a low color word with a high depth word. Select ARGB, ABGR, RGBA or BGRA
with bits 10:9. The write buffer selector accepts front or back. Although
the header also names selector 2, the reference reserves it. Access depth
through the packed formats and read it with bits 7:6 set to 2. W-select,
partial 32-bit color merges and simultaneous depth and alpha are unverified.

[Triple buffering](https://github.com/sezero/glide/blob/a07014523a3a927996ef3393e921175fdeb16592/glide2x/sst1/incsrc/sst.h#L510-L518)
uses init2 bit 4. Rotate display indices 0, 1, 2 in order and suppress
auxiliary writes while the third page holds color. For scanout follow
[MAME's CLUT interpolation](https://github.com/mamedev/mame/blob/mame0280/src/devices/video/voodoo.cpp#L853-L879).
Expand RGB565 by bit replication. A write to 228 selects one of 33 RGB888
entries using bits 29:24. For each channel use the top five bits of its
expanded value as the interval and the low three bits as the weight.
Assume linear bypass until both endpoints are present. Ignore CLUT writes
while video timing is in reset.
