# Am29C332 final report

## Result

All verification gates pass via the shared `Am29332` verification suite
([`scripts/run_all.sh`](../scripts/run_all.sh), delegating to
`../../am29332/scripts/run_all.sh`). `Am29C332` shares identical logical,
pin, 64-bit funnel shifter, field-extract/insert, mask/priority-encode,
and byte/word/double-word ALU behavior with [`Am29332`](../../am29332/README.md)
in CMOS (Pub `#09288` Rev. C Amendment `/0`, January 1988; 1988 *Am29C300/29300
Data Book*, pp. 2-37..2-93).

As part of reproducing the shared suite on this branch, a working-directory
path bug in [`am29332/scripts/run_formal.sh`](../../am29332/scripts/run_formal.sh)
was fixed (`cd "$DESIGN_DIR/formal"` before invoking `sby -d "$WORK_DIR/..."`,
fixing a `FileNotFoundError` for `../src/amd_am29332.sv`).

| Gate | Command | Result |
| --- | --- | --- |
| Transcription guard | `python3 ../../am29332/scripts/generate_oracle.py --check-table` | PASS |
| Lint | `verilator --lint-only -Wall --top-module amd_am29332` | PASS |
| Formal bmc | `sby -d ... -f amd_am29332.sby bmc` (`smtbmc z3`, depth 8) | PASS (`PASS 0 935`) |
| Formal prove | `sby -d ... -f amd_am29332.sby prove` (`smtbmc z3`, k-induction) | PASS (`PASS 0 823`) |
| Formal cover | `sby -d ... -f amd_am29332.sby cover` (`smtbmc z3`) | PASS (`PASS 0 25`) |
| Lockstep simulation | `sh ../../am29332/scripts/run_sim.sh` | PASS — `cases=17537 checks=105202 failures=0` |
| Synthesis | `sh ../../am29332/scripts/run_synth.sh` (`yosys synth -top amd_am29332; check -assert`) | PASS — 0 problems, 19,562 cells (`60.93s`, Yosys 0.71) |

## What is verified

- Complete shared RTL [`amd_am29332.sv`](../../am29332/src/amd_am29332.sv)
  across all ALU/funnel-shifter/field-manipulation/multiply-step/divide-step/CRC
  instructions, data widths (8/16/32-bit), carry/overflow/parity/zero/sign
  flags, and multi-bit parity/master-slave checking.
- Complete pin and functional parity between bipolar `Am29332` and CMOS
  `Am29C332`; electrical/AC/power limits remain out of digital RTL scope.
