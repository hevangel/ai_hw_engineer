# Sources

This member shares the sources with the sibling
[am29516](../am29516/references/README.md) member: the
Am29C516A/Am29C517A datasheet (Publication # 09130 Rev B, February
1988) is the functional contract of record for BOTH variants — the
Am29C517A half (single CLK with active-LOW ENX/ENY/ENP register
enables) is this member's architecture.

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `1988_29C516.pdf` | `fdf9acb61a5bd52a` (full: fdf9acb61a5bd52ad119bec8bbee8dfb0a05f772361271748c7db4392a674d5b) | Primary functional contract: the Am29C516A/Am29C517A datasheet, AMD Publication # 09130 Rev B, Amendment /0, Issue Date February 1987 [printed February 1988] (© AMD; 16 scanned pages, no text layer; fetched from bitsavers `_dataSheets/`). Page renders `c516p01.png`–`c516p16.png` were transcribed into `ds29c516.txt`. The CMOS datasheet is the functional contract of record for the bipolar Am29516(A)/29L516 and Am29517(A)/29L517 (same multiply/FA/RND/clocking architecture; the family treats 29C derivatives as sharing the bipolar contract — see am29323/am29325). |
| `1986_Am29500_Family_Handbook.pdf` | `ec1c8cfaee325b57` (full: ec1c8cfaee325b574a3e0b114aff216883ca25d73161a59c8b58c1a8391800aa) | Bipolar provenance: PDF page 135 carries the Am29516/17 Family one-page chapter (ADVANCED INFORMATION) with the same functional description — 17-bit input registers, XM/YM mode controls, FA format adjust, registered RND, MSP/LSP output registers with FT feedthrough, MSPSEL multiplexer (LOW = MPY16HJ-compatible MSP), LSP routed to the Y port via OEL, Am29516 independent clocks CLKX/CLKY/CLKM/CLKL, Am29517 single CLK with active-LOW ENX/ENY/ENP. |
| `ds29c516.txt` | — | This task's transcription of the 29C516A/29C517A datasheet (ignored artifact). |
| `hb1986_29516.txt` | — | Text extraction of the 1986 handbook chapter (ignored artifact). |

Key contract facts (render-verified): 17-bit input registers holding
the operand and its mode; XM/YM LOW = unsigned, HIGH = two's
complement; mixed operands give a two's-complement product; FA HIGH =
full 32-bit product, FA LOW = left-shifted 31-bit product with the
sign bit replicated in the LSP (FA must be HIGH for unsigned
operation); RND (registered, entered whenever either input register is
clocked) adds a binary one to the MSB of the LSP, with format adjust
taking place before rounding; MSP/LSP output registers transparent
under FT; MSPSEL LOW selects MSP (MPY16HJ compatibility), HIGH selects
LSP; the LSP is routed to the bidirectional Y port through a separate
three-state buffer controlled by OEL; data enters on positive clock
edges. Gate count 7300, die 256 x 253 mil — informational.
