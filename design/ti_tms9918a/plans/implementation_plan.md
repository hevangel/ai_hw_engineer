# Implementation plan: ti_tms9918a

One module, `src/ti_tms9918a.sv`:

1. Pixel and line counters; two-phase VRAM slot (display, then CPU).
2. CPU port: two-byte latch, register writes, read-ahead, status.
3. Background fetch (name, pattern, colour) one tile ahead, with a
   text-mode six-pixel variant, into a shared shifter.
4. Sprite evaluation and pattern fetch in horizontal blanking into four
   comparator units.
5. Priority mix, backdrop, flags and interrupt.
