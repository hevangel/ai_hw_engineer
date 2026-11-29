# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `lma1010.pdf` | `d4d2c77bba604f9a` (full: d4d2c77bba604f9ac9239e66a7eb3528c5461c0d135083f706e4e65ab3f1cde7) | Primary functional contract: the LMA1010/2010 datasheet (Logic Devices Incorporated; 7 pages, rendered `lma1010p1..7.png`) — a 16 × 16-bit multiplier-accumulator listed by its manufacturer as replacing the Fairchild TMC2210, Cypress CY7C510, IDT 7210L, and **AMD Am29510**. Supplies the detailed contract: the Table 1 preload truth table (OUT/Z/PL rows), the input/output format tables (35-bit XTR+MSR+LSR), the block diagram (OR-gated control register, R = A − A / PASS R accumulator block, three bidirectional sections with dual-function LEX/OEX etc. pins), and the prose (RND adds 1 to the LSP MSB; ACC HIGH adds, ACC HIGH + SUB HIGH subtracts, ACC LOW loads; ACC LOW + SUB HIGH is undefined). |
| `1986_Am29500_Family_Handbook.pdf` | `ec1c8cfaee325b57` (full: ec1c8cfaee325b574a3e0b114aff216883ca25d73161a59c8b58c1a8391800aa) | AMD bipolar provenance: PDF page 134 carries the Am29510/L510 one-page PRELIMINARY chapter (page 131, Order # 03563C): "16 x 16 Multiplier Accumulator" — 35-bit product accumulator result (32-bit product + 3-bit extended product), TC/RND control register clocked whenever the X or Y input registers are clocked, ACC/SUB-ADD/PREL control, P-port preload, independent clocks. |
| `1986_Array_Processing_Handbook.pdf` | (same volume family; page 135 carries the Am29510/L510 chapter again) | Second bound provenance copy. |
| `hb1986_29510.txt`, `hb1986_29510_arr.txt` | — | Text extractions of the two one-page chapters (ignored artifacts). |

Key contract facts (cross-checked between the LMA1010 datasheet and
the AMD one-pager prose): 16 × 16 multiply → 32-bit product,
zero-filled (TC=0) or sign-extended (TC=1) to 35 bits; RND adds a
2^15-weight bit; accumulator functions LOAD (PREL=0, ACC=0), ADD
(PREL=0, ACC=1, SUB=0), SUBTRACT (PREL=0, ACC=1, SUB=1), PRELOAD
(PREL=1, per-section gated by the respective LEx/OEx pin HIGH),
committed at the rising CLKp edge; the dual-function LEx/OEx /
LEM/OEM / LEL/OEL pins are active-LOW output enables when PREL=0 and
active-HIGH preload enables when PREL=1 (Table 1's OUT/Z/PL rows);
the control register is clocked whenever either input register is
clocked (block-diagram OR gate of CLK A/CLK B); three bidirectional
3-state ports (LSR P15-0, MSR P31-16, XTR P34-32). ACC LOW with SUB
HIGH is undefined (LMA1010).
