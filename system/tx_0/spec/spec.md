# MIT TX-0 · 1956

[Issue 517](https://github.com/hevangel/ai_engineer/issues/517) · [Starting reference](https://opensimh.org/simdocs/tx0_doc.html)

18-bit core store and a point-addressed display. MIT engineers built TX-0 to try transistor circuits and a large magnetic core store. A program could put points on a screen directly. No framebuffer remembered the picture.

## Assumption ledger

1956 STO, ADD, TRN, OPR subset with 64K words. R3C consumes prepared 18-bit groups. DIS drives the scope. Pen detection is approximate and separate from the historical input routine. Other I/O and operate combinations are incomplete.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #517](https://github.com/hevangel/ai_engineer/issues/517) · [Reference](https://opensimh.org/simdocs/tx0_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/mit/tx-0/6M-4789-1_TX0_funcDescr.pdf#page=20)

The RTL allocates 65,536 locations of 18 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 65508. The regression probes location 12. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

MIT memorandum 6M-4789-1, printed pp. 18–19, gives the input routine at octal 177741–177777. Execution enters at 177744. Location 177756 changes as the routine stores successive words. The prepared R3C input at decimal 80–90 contains a block header, seven new plotting orders, a check word and a direct transfer. The plot itself is an original test. Locations 126–127 hold the simulated pen position and enable. Detection uses a six-unit tolerance per axis. The tape timing and physical phosphor are omitted.
