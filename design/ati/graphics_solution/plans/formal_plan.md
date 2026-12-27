# ATI Graphics Solution formal plan

Two SymbiYosys runs (`scripts/run_formal.sh`), each with an unbounded
proof (`abc pdr`) and covers (`smtbmc yices`). Every property is inside
`` `ifdef FORMAL ``. The first cycle is in `rst_n` reset, and clocked
properties are guarded with `$past(rst_n) && rst_n`.

## `formal/ati_gs_crtc.sby` (CRT controller)

All inputs are free: register index and data writes at any time, and the
character-clock enable. Proved:
- a character step at the horizontal total wraps the counter to 0;
- the horizontal, address and row counters hold between character-clock
  enables;
- `field_start` follows a character step and begins a vsync (vsync active,
  count 0);
- vsync begins only at the start of a scan line.

Covers: a field start, vertical-adjust lines, the cursor during display and
an address/row position inside the display area.

## `formal/ati_graphics_solution.sby` (card top, one task per variant)

Tasks `prove_gs`/`cover_gs`, `prove_plus`/`cover_plus` and
`prove_gssc`/`cover_gssc` set `VARIANT` 0, 1 and 2 with `chparam`.

Display memory and the font ROM are black boxes under `FORMAL`: their read
data are free (`anyseq`). All bus inputs, switches and resets are free.
Proved (plus the CRTC properties, flattened):
- at most one personality decodes an I/O port; a colour-mapped card never
  answers 3Bxh and a mono-mapped card never answers 3Dxh;
- nothing outside B0000h-BFFFFh is decoded;
- a decoded CGA-window access aliases 16 KB (VRAM 8000h-BFFFh) unless the
  ATI 16-colour or a Plantronics mode is active;
- undecoded ports and the write-only mode register never drive the data
  bus; a memory read drives the bus only after a decoded memory read;
- the dot counter stays within a 16-dot character;
- VARIANT 0 only: no Plantronics mode is reachable (3DDh bits 6:4 stay 0).

Covers (depth 30): switching to the colour personality through 3BAh and
back through 3DFh, a decoded access in each window and personality, a
Plantronics swapped-plane access (VARIANT 1 and 2), a memory read driving the bus, and the
four CRTC covers in context.

Not formal: pixel values and frame geometry. Those are checked frame by
frame against the reference model in simulation (`plans/testplan.md`).
