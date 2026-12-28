# Card verification plan

* Prove FIFO occupancy, pointer consistency, head stability and first-word
  forwarding. Cover simultaneous enqueue and dequeue and multiple pending writes.
* Enumerate the PCI target, probe the BAR, exercise memory enable, negative
  decode, disconnect, retry, read parity, protected init and DAC readback.
* Compare LFB readback and byte arrays for packed, swapped and depth writes.
  Assert stable requests under independent stalls. Check full queue and reset.
* Upload a known texture, render two triangles with occlusion, then verify
  counters, every color, scan addresses, sync widths and both swap modes.
* Compare software workloads at the PCI interface against independent
  expected values. Separate isolated calls, captured writes and live drivers.
* Lint and synthesize the combined top, check the netlist before and after
  mapping, and record remaining physical and timing assumptions.
* Reconstruct TMU configuration from sixteen dithered samples. Exercise
  trilinear filtering with two bilinear passes, split chains, complementary
  LOD fraction factors and additive blending at four fractional phases.
* Check EDO row and column sequencing, refresh order and lane data from
  outside the wrapper. Read both halves of an EDO word and the rendered
  texture sample back over PCI with parity. Compare two full VGA scans
  with rendering active.
* Run the DOS demo with MMIO reads served by the RTL. Mirror writes to the
  software rasterizer and compare its back buffer at swaps. Check that
  register reads, LFB reads and textured draws occur before claiming a pass.
* Inject address and write data parity errors, check disabled reporting,
  command enables, pin release and byte-qualified status clearing.
  Queue more than seven swaps behind a stalled renderer and check saturation
  and retirement.
* Write distinct W starts and gradients to each chip. Verify simultaneous
  depth encoding and perspective texture addresses on adjacent pixels.
* Check the nine defined LFB formats in all four channel orders. Rotate
  three color pages and check all possible channel values with a programmed
  33-entry gamma ramp. Confirm scanout goes black during blanking.
* Isolate the title clear and first draw following swap 135. Match every
  replayed write between ordinary and half-open captures, classify all
  reference differences by position and compare every displayed RTL pixel.
