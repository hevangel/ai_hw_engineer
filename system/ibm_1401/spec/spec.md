# IBM 1401 · 1959

[Issue 519](https://github.com/hevangel/ai_engineer/issues/519) · [Starting reference](https://ibm1401.computerhistory.org/)

Variable-length character fields and card-to-printer processing. Businesses replacing punched-card tabulators needed to print records without rewiring each job. On the 1401 a word mark identifies a field boundary. Data can occupy exactly as many characters as the job needs.

## Assumption ledger

Van Snyder’s one-card lister. SW, LCA, chained CS, read and write with branch. Fixed widths for the listed instruction forms. The host supplies the first card with its initial word mark. An empty hopper stops instead of waiting. No general decimal arithmetic.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #519](https://github.com/hevangel/ai_engineer/issues/519) · [Reference](https://ibm1401.computerhistory.org/) · [Program source](https://ibm-1401.info/80-80Lister.html)

The RTL allocates 4,096 locations of 7 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 1. The regression probes location 1. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

The listing comes from the 2009 correspondence preserved on the IBM 1401 restoration site. It is a later program for the original machine. Only column one starts with a word mark. The program sets its own marks, copies the loop to 333–373 and clears storage in chained operations. It reads into 1–80 and writes from 201–332. The model reserves three input buffers starting at 100, 1100 and 2100. Input preserves marks and LCA copies them. The seven-bit storage format is mark plus six-bit [BCD](https://github.com/simh/simh/blob/5e8db0018aaae10be045bb7165a212cdc85d9ceb/I1401/i1401_dat.h). The printer trims trailing spaces.
