# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `1988_29C509.pdf` | `0e91ea5d7cbfa676` (full: 0e91ea5d7cbfa67678ccb601024f8489e814ebc99e0e598b906bd770f61c4607) | Primary functional contract: the Am29C509 datasheet, AMD Publication # 04986 Rev E, Amendment /0, Issue Date January 1988 (16 scanned pages, no text layer; fetched from bitsavers `_dataSheets/`). Page renders `c509p01.png`–`c509p12.png`; the functional pages (block diagram, pin descriptions, functional description, Table 1 preload matrix, Table 2 accumulator function, input/output format tables) were read directly from the renders. The CMOS datasheet is the functional contract of record for the bipolar Am29509 (the family treats 29C derivatives as sharing the bipolar contract — am29323/am29325 precedent). |
| `1986_Am29500_Family_Handbook.pdf` | `ec1c8cfaee325b57` (full: ec1c8cfaee325b574a3e0b114aff216883ca25d73161a59c8b58c1a8391800aa) | Bipolar provenance: PDF page 133 carries the Am29509/L509 one-page chapter (ADVANCED INFORMATION): "12 x 12 Multiplier Accumulator" with the same architecture (X/Y input registers, TC/RND/ACC/SUB-ADD control register clocked whenever either input register is clocked, 27-bit accumulator/output register, P-port preload, independent clocks). |
| `hb1986_29516.txt` | — | Text extraction covering the 1986 handbook pages 133-139 (ignored artifact; includes the Am29509 chapter). |

Key contract facts (render-verified): 12 × 12 multiply → 24-bit
product, zero-filled (TC=0) or sign-extended (TC=1) to 27 bits; RND
adds a 2^11-weight bit; accumulator functions LOAD (PREL=0, ACC=0),
ADD (PREL=0, ACC=1, SUB/ADD=0), SUBTRACT (PREL=0, ACC=1, SUB/ADD=1),
PRELOAD (PREL=1, per-section gated by the respective LEx/OEx pin
HIGH), committed at the rising CLKp edge; the dual-function LEx/OEx /
LEM/OEM / LEL/OEL pins are active-LOW output enables when PREL=0 and
active-HIGH preload enables when PREL=1 (Table 1's Q/Z/PL rows); the
control register is clocked whenever either input register is clocked
(block-diagram OR gate of CLKX/CLKY); three bidirectional 3-state
ports (LSP P0-P11, MSP P12-P23, XTP P24-P26).
