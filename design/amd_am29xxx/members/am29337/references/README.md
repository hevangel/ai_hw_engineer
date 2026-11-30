# Sources

All files in the ignored `work/am29xxx_refs/` directory of the task
worktree. SHA256s recorded at extraction time.

| File | SHA256 | Role |
| --- | --- | --- |
| `1988_Am29C300_29300_Data_Book.pdf` | `c125ee9170f75691` (full: c125ee9170f7569168cd342506154a3729cd00999c853e293b681731824e0d99) | Primary contract: the Am29337 chapter, data book pages 3-104..3-114 (PDF pages 230-241). Publication # 08546 Rev B, Amendment /0, Issue Date June 1987 (verified from the rendered publication box; the OCR text misreads it as 08548). |
| `db1988_29337.txt` | — | This task's PyMuPDF text extraction of the chapter (ignored artifact); the table columns are flattened, so the renders below are authoritative for Tables 1/2. |
| `b37p230.png`, `b37p234.png`, `b37p235.png`, `b37p239.png`, `b37p240.png` | — | 200-dpi renders used to verify the printed contract: the block diagram (OOB driven from a NAND of the comparator results), the pin list, Tables 1/2 verbatim, the WF023030 propagation waveforms, and the WF023040 "Loading the Limit Registers" waveform (ENL/ENU high across the sampled CP edge — active-HIGH enables). |
| `db1988_29337_38.txt` | — | The earlier OCR extraction shared with the Am29338 member; its Table 1/2 rows are column-shuffled and its publication number is wrong. |

Key values transcribed from the renders: Table 1 (CO_L = CI_L ? L≤D :
L<D; CO_U = CI_U ? D≤U : D<U), Table 2 (sixteen region rows; OOB = 1
for every (CO_L, CO_U) pair except (1, 1)), Figure 1 (32-bit cascade
wiring), and the switching table (D-to-output 21 ns, CI 13 ns, SIGNED
18 ns, CP 22 ns, D setup/hold 12/2 ns, EN setup/hold 12/0 ns).
