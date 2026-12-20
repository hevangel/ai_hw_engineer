# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `hsp9520.pdf` | `7ba3a6e76eead42c` (full: 7ba3a6e76eead42c514f852ac57ca553ebf4b1974864f691d2943aedfe70a784) | Primary functional contract: the HSP9520/HSP9521 datasheet (Harris Semiconductor, February 1994, File Number 2811.4) — "pin for pin compatible replacements for the AM29520 and AM29521" per its own Description. 4 scanned pages (no text layer; fetched from Octopart), rendered `h9520p1..4.png`. Table 1 (Instruction Control) gives the per-instruction register-flow diagrams for both the '9520 and '9521 columns; Table 2 (Register Select) gives the output mux codes; the pin list documents the 24-pin interface (I0, I1, D0-D7, CLK, OE#, Y0-Y7, S0, S1). |
| `1986_Am29500_Family_Handbook.pdf` | `ec1c8cfaee325b57` (full: ec1c8cfaee325b574a3e0b114aff216883ca25d73161a59c8b58c1a8391800aa) | AMD bipolar provenance: PDF page 136 carries the Am29520/29521 one-page chapter (ADVANCED INFORMATION, page 133, Order # 03569A) — the logic diagram (four octal registers, instruction control, output mux) and the prose stating the '9520-vs-'9521 difference and the I=3 NO-OP. |
| `p520_137.png` | — | Render of the family-handbook chapter page (Am29520/29521). |

Key contract facts (cross-checked between the two documents): four 8-bit
positive-edge-triggered registers A1, A2, B1, B2; instruction I1 I0:
00 = single 4-level push (A1<-D, A2<-A1, B1<-A2, B2<-B1, both parts),
01 = B first level (B1<-D; the '9520 also moves B2<-B1, the '9521
overwrites), 10 = A first level (A1<-D; the '9520 also moves A2<-A1,
the '9521 overwrites), 11 = all registers hold; output mux S1 S0:
00->B2, 01->B1, 10->A2, 11->A1; OE (active LOW) gates the 8-bit Y
port without affecting the internal latching or transfer.
