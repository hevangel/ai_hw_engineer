# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time (full values in the
series survey, `work/am29xxx_refs/_survey/README.md`).

| File | SHA256 (prefix) | Role |
| --- | --- | --- |
| `1990_AMD_29K_Family_Data_Book.pdf` | `81edb8df4b8d6c6` (full: 81edb8df4b8d6c6422a38796ca8967408100113ad2ff129bbe6b507eacad80eb) | Primary contract: the Am29027 datasheet, Publication # 09114 Rev. C Amendment /0 (October 1989), pages 1-111..1-183 = PDF pages 117-189. Rendered `a27p117..190.png`; text extracted `am29027_ds.txt`. Key tables verified against page renders: Table 1 (transactions), Table 2 (operation codes), Tables 3-6 (sign-change), Table 7 (mux selects), Table 8 (constants), Table 11 (flag organization). |
| `1988_Am29C300_29300_Data_Book.pdf` | (in work/am29xxx_refs since the Am29325/29332 members) | Cross-reference for the Reciprocal Seed algorithm via the predecessor Am29325 datasheet (the Am29027 datasheet does not define the exact seed mantissa table). |
| `1987_Am29000_Users_Manual.pdf` | `6028d51c39f16cb5` | Am29000-side interface context (bus timing, SYSCLK) for the harness. |
| `chipdb_29kprog.pdf` | `6650f99cd84b844b` | "Evaluating and Programming the 29K RISC Family" — programming-context cross-reference for the accelerator's use model. |

Key contract facts (cross-checked against page renders):
transaction validity gate DREQT1·BINV·¬DREQ; 13 transaction requests
(Table 1); the write-transaction DREQT0/operation-in-progress tables;
save-state 30-word order; mode register bit map (Figure 3); status
register (Figure 4); flag register (Figure 5); precision register
(Figure 6); instruction word (Figure 7); base operation codes (Table
2); sign-change selects (Tables 3-6); mux selects and on-chip
constants (Tables 7-8); flag organization per format (Table 11);
flow-through/pipeline sequencing and invalidation; IEEE/DEC/IBM data
formats (Appendix A); six rounding modes (Appendix B); IEEE trapped
operation, IBM BU/BS deviations (Appendix C); reset behavior.
