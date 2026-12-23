# Specification: ti_tms9918a

Functional model of the TI TMS9918A (NTSC). Source: TI *TMS9918A/TMS9928A/
TMS9929A Video Display Processors Data Manual*; points it leaves open are in
the ledger below.

## Scope

- Graphics I, Graphics II, Multicolor and Text modes, 256×192 (240 in Text).
- 32 sprites, four per line, 8×8/16×16, magnification, early clock.
- Status register (F, 5S, C, sprite number), interrupt output.
- CPU port with address latch, auto-increment and read-ahead.

Not modelled: the chip's exact VRAM slot schedule and CPU access windows,
RAS/CAS pins, external video input, composite output, TMS9928/9929 variants,
undocumented mixed-mode behaviour.

## Ports

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `clk` | in | 1 | 10.738635 MHz crystal |
| `rst_n` | in | 1 | synchronous reset |
| `cpu_rd_i`, `cpu_wr_i` | in | 1 | one-clock access strobes |
| `mode_i` | in | 1 | MODE pin: 0 data, 1 control/status |
| `cpu_wdata_i`, `cpu_rdata_o` | in/out | 8 | CPU data |
| `int_n_o` | out | 1 | low while F and IE are set |
| `vram_addr_o`, `vram_we_o`, `vram_wdata_o` | out | 14/1/8 | synchronous VRAM |
| `vram_rdata_i` | in | 8 | read data, one clock after the address |
| `pix_valid_o`, `hpos_o`, `vpos_o`, `active_o` | out | | pixel position |
| `color_o` | out | 4 | TMS palette index |
| `frame_o` | out | 1 | end of line 191 |

## Timing

Two clocks per pixel, 342 pixels per line, 262 lines per frame (59.92 Hz).
Each pixel has one display VRAM slot and one CPU slot, so a CPU access
completes within one pixel. Sprites for a line are evaluated during the
previous line's horizontal blanking.

## Assumption ledger

| Row | Assumption | Validation |
|---|---|---|
| `G2-MASK` | In Graphics II the pattern-table address mask takes its low eight bits from the colour-table mask (R3); the manual documents only the intended register values | MAME screen/VRAM comparison of the diagnostic cartridge and games |
| `STATUS-NUM` | A status read returns the sprite-number field to 31 | follows MAME; only meaningful while 5S is set |
| `CPU-SLOT` | No minimum CPU access spacing: every access is accepted (real chips can lose accesses made too fast) | software written for the real chip is unaffected; not testable against MAME |
| `COINC` | C is set for any two sprite pattern bits on one active pixel, including transparent sprites; sprite pixels outside the picture do not collide | simulation checks; off-screen collision not validated |
| `TEXT-X` | Text mode's 240 pixels start at x = 6 of the 256-pixel window | MAME comparison |
