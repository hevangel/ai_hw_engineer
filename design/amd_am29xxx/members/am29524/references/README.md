# Sources

Primary documentation from Bitsavers in the ignored `work/am29xxx_pdfs/`
directory:

| Source | Document ID | Role |
| --- | --- | --- |
| `1986_Array_Processing_Handbook.pdf` (PDF p. 139 / handbook p. 134; also rendered `renders/arrfull-139.png`, `renders/arr139_top-139.png`) | AMD Publication # `07593A` (PRELIMINARY) | Primary source for Am29524/Am29525: pin list (`CLK`, `I0..1`, `D0..7`, `S0..3`, `OE#`, `Y0..7`), dual 7-deep (`BD006030`) and dual 8-deep (`BD006020`) datapath architecture, cascade MUX `D`/`A_last -> B0`, and left-to-right 16:1 output MUX ordering (`A0..A6, Zero, B0..B6, D` for Am29524; `A0..A7, B0..B7` for Am29525). |
| `1985_AMD_Bipolar_Microprocessor_Logic_and_Interface.pdf` / `HSP9520` (via `am29520`) | AMD Publication # `03569A` | Sibling Am29500 pipeline register family convention for 2-bit instruction encoding (`00` cascade push, `01` load/shift B, `10` load/shift A, `11` hold). |
