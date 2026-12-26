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
