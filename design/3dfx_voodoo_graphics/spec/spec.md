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
reads a separate 16-bit view of the same framebuffer. Addresses wrap
at 2 MiB. These are logical EDO storage transactions. External timing,
pin drive, analog DAC, relay settling and signal integrity require board
models. A pixel enable represents the programmed clock. VGA pass-through
is a digital routing decision, with physical polarity a board property.
