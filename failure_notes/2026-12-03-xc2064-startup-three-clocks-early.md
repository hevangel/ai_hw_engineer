# XC2064 start-up released three configuration clocks early — 2026-12-03

## What broke and how it was found

An external code review of `design/xilinx_xc2000/xc2064` at `b851715e`
([ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343)) drove the
complete chip (`xc2064`) through its PLCC-68 pins with XACT's `TEST1.RBT` (12,048 bits,
length count 12,045) in slave mode and observed HDC release at CCLK 12,044 and DONE High at
CCLK 12,045.

Both the 1986 *Programmable Gate Array Design Handbook* (pp. 1-24, 1-25, 2-129), the 1988
*Data Book* (Fig. 19 note), and real-silicon measurements on an XC2064-70 in
`swittlich/prjfreeman` (`docs/development-stages.md` stage 14) place start-up three
configuration clocks later:

- `LC + 1` (12,046): internal logic becomes active in its reset state;
- `LC + 2` (12,047): configured I/O becomes active and HDC/LDC are released;
- `LC + 3` (12,048): DONE/PROG is released and the device enters user operation.

Because the model ran three clocks early, user logic, outputs and DONE each activated three
clocks ahead of a real XC2064, master-mode CCLK stopped three clocks early, and a loader
that supplied only `LC` clocks configured the model while leaving a real chip with DONE Low.

## Root cause and why verification missed it

In `src/xc2064_config.sv`, `stage` triggered on `cnt_next == len_q - 24'd2` (logic at
`LC - 2`, I/O at `LC - 1`, DONE at `LC`). The handbook sentence on p. 1-20 ("Two clocks
before completion, the internal logic becomes active") was read with "completion" meaning the
length-count match rather than the DONE clock. Read with "completion" as DONE (`LC + 3`),
p. 1-20 agrees with pp. 1-24, 1-25, 2-129, Fig. 19, `TEST1.RBT`'s 12,048-bit length, and
`prjfreeman`'s real-chip measurement.

Every layer of the design's own verification shared the early reading:

- `spec/spec.md` section 4.1 item 5 and assumption A14 specified `LC-2` / `LC-1` / `LC`;
- `tb/tb_top.sv` (`check_startup`) asserted `ev_gsr == lc - 2`, `ev_gts == lc - 1`,
  `ev_done == lc`;
- `plans/testplan.md` T1, `README.md`, and `report/final_report.md` all repeated
  `12,043 / 12,044 / 12,045`;
- no test stopped at `LC` clocks to require DONE Low, and no check compared the model's
  DONE clock against the handbook's "three more than the length count" or `prjfreeman`'s
  silicon count of 12,048.

## Fix and re-verification

In `src/xc2064_config.sv`, `stage` is widened to 3 bits so that the length-count compare
(`cnt_next == len_q`) checks `pstate == P_FULL && route_settled` at clock `LC`, and the
three subsequent configuration clocks release `logic_act` (`LC + 1`), `io_act` (`LC + 2`),
and `S_OPERATE` / `DONE` (`LC + 3`). The inline formal invariants in `xc2064_config.sv`
were updated for the 5-stage encoding.

`tb/tb_top.sv` now checks literal `lc + 1`, `lc + 2`, `lc + 3` in `check_startup` and adds
a directed scenario `startup_lc` (run by `scripts/run_sim.sh`) that stops after exactly
`LC` clocks, asserts `DONE` Low and `gsr`/`gts` High, and then clocks `LC + 1`, `LC + 2`,
and `LC + 3` individually. `startup_lc` fails on the previous RTL (`DONE rose after LC
clocks`) and passes on the fix. The full regression (`run_lint.sh`, `run_sim.sh`,
`run_formal.sh`, `run_synth.sh`) and the review's pin-level probe harness (P1–P5) were
re-run; results are recorded in `design/xilinx_xc2000/xc2064/report/final_report.md`.

## Prevention

- Check boundary timing against every independent figure in the primary manual (including
  application-brief worked examples such as handbook p. 2-129) and any available real-chip
  measurements, not a single isolated sentence.
- Include a negative boundary test that stops at the nominal count (`LC`) and verifies the
  completion signal (`DONE`) has not yet asserted, so an early off-by-N shift cannot pass
  silently when the testbench feeds a padded stream.
