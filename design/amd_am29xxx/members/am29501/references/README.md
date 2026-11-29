# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `1987_29501A.pdf` | `80d0a798e47fc6d0` (full: 80d0a798e47fc6d0fe52ee6d44fc87cefef07ee47bd0e6ec0f23fc753c4b07c5) | Primary contract: the Am29501A datasheet, AMD publication 03564 Rev B / Amendment /0, Issue Date May 1987 (© 1987 AMD; 16 scanned pages, no text layer). Page renders `a01p001.png`–`a01p016.png` were transcribed by hand into `ds29501a.txt` (in this ignored directory); the Control Input Function Tables 2 and 9 encodings were re-verified against zoomed crops. |
| `1986_Am29500_Family_Handbook.pdf` | `ec1c8cfaee325b57` (full: ec1c8cfaee325b574a3e0b114aff216883ca25d73161a59c8b58c1a8391800aa) | Family provenance: page 129 (PDF page 132, `hb1986_29501a.txt`) carries the Am29501A as ADVANCED INFORMATION and identifies it as a "speed improved version of the Am29501"; the Chapter 4 array-processor design (`hb1986_29501.txt`, PDF page 33) shows four Am29501s as REAL LSB/REAL MSB/IMAG LSB/IMAG MSB slices cascaded through CIN/PG. |
| `ds29501a.txt` | — | This task's hand transcription of the 16 datasheet pages (ignored artifact). |
| `hb1986_29501a.txt`, `hb1986_29501.txt` | — | Text extractions of the handbook pages above (ignored artifacts). |

The bound sources document the Am29501 only through the Am29501A
(speed-improved revision); no separate original-Am29501 datasheet exists
in the collected evidence, so the A datasheet is the implemented
contract for both the member folder and issue #231's A revision.
