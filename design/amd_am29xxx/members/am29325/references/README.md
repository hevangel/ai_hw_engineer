# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `db1988_29325.txt` | `9ada1f0c62480cd0` (full: 9ada1f0c62480cd06bdf4b9f1d6fe504bea48e17a71cfc3347ecdfe34d12b33a) | Primary contract: extracted text of the Am29325 datasheet, AMD 1988 *Am29C300/29300 Data Book* pages 4-24..4-56 ("Publication Rate Amendment", Issue Date April 1987). Functional description, Tables 1-5, Figures 1-19, Appendices A/B/C. |
| `1988_Am29C300_29300_Data_Book.pdf` | `c125ee9170f75691` (full: c125ee9170f7569168cd342506154a3729cd00999c853e293b681731824e0d99) | The source PDF of the datasheet pages. |
| `1985_AM29300_Family_Handbook.pdf` | `80be2980…` | Family provenance: Am29325 advanced-information datasheet in the 1985 Am29300 Family Handbook. |
| `1987_Am29332_Instruction_Manual.pdf` | `21585095…` | Series context (the Am29325's companion ALU in the reference architecture). |

Worked-example expected values used by `scripts/generate_oracle.py
--check-table` are transcribed from the datasheet text (NAN examples 1-3
on data-book page 4-40, DEC-reserved examples 1-2 on page 4-50, the
format examples 3.5/−11.375 in Figures 6/17, the 2 MINUS S zero rule and
the FP-TO-INT rounding examples of Figures 10/12/14/16).
