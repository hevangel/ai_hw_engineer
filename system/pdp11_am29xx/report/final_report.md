# Verification report — PDP-11/20 (KA11) Am29xx reconstruction

Date: 2026-12-11. Issue [hevangel/ai_engineer#470](https://github.com/hevangel/ai_engineer/issues/470).

## Reference

Two independent references:

* **SIMH** `PDP11` (`set cpu 11/20`; `pdp11_cpu.c`, `pdp11_stddev.c`,
  `pdp11_pt.c`), a C implementation sharing no code with this RTL.
  `scripts/oracle.py` runs a program on both and compares SIMH's
  `show cpu history` rows (PC, SP, PSW at each instruction) with the RTL's
  instruction trace row by row, then R0-R7, the PSW, every 64-word block of
  memory the image touches, and, with `--punch`, the punched tape. SIMH's
  history holds 262,144 rows; longer runs compare the last 262,144 and are
  repeated with a shorter limit to compare the beginning.
* **DEC's MAINDEC-11-DCQKC** instruction exerciser (revision D, the
  [jks-prv/MAINDEC-CQKC](https://github.com/jks-prv/MAINDEC-CQKC)
  transcription at commit `834712b`, assembled for the 11/20 by
  `scripts/txt2abs.py`), which checks its own results and reports errors on
  the teletype. It is fetched at test time, not stored here.

DEC's PDP-11 Absolute Loader (DEC-11-UABLA-A-LA, VA07.00) is taken from the
listing in [jaylogue/pdp11-absolute-loader](https://github.com/jaylogue/pdp11-absolute-loader)
at commit `12ddee6`, also fetched at test time.

## Results

`SIMH_PDP11=.../BIN/pdp11 sh scripts/run_all.sh` ran every row below and
ended with "regression complete" in 4 min 47 s (wall clock).

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| Random programs vs SIMH | `sh scripts/run_fuzz.sh 200 300` | 200 / 200 identical |
| MAINDEC-CQKC | `sh scripts/run_cqkc.sh` | PASS: OPT.CP = 001402 (KW11-L, console, CPU type 11/20), 3 error-free passes in 12 M microcycles; a separate 200 M-microcycle run completed 56 passes |
| Absolute Loader loads CQKC from tape vs SIMH | `sh scripts/run_ptload.sh` | 1,741,907 instructions; last 262,144 identical, first 262,000 identical; 6,920 memory words identical; halts at the loader's 157710 HALT |
| Tape copy vs SIMH | `sh scripts/run_ptload.sh` | 6,929 instructions identical; 300-byte punched tape equals the input |
| Keyboard, clock, console | `sh scripts/run_devices.sh` | echo, clock, console PASS |
| Synthesis | `sh scripts/run_synth.sh` | 7,403 cells, 288 latch bits (the four slices' A/B latches), 542 flip-flops, `check` clean, Yosys 0.33 |
| Mutation check | SWAB made to leave V unchanged | CQKC reports an error at VPC 011144; RTL restored |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `traps` | 18 traps: odd address, unanswered address and JMP to a register (004), illegal instruction (010), BPT and trace (014), IOT, EMT, TRAP, yellow-zone stack, trace set by RTI, odd PC fetch | 118 |
| `ttyint` | interrupt-driven KL11 output, WAIT, priority | 147 |
| `rsv` | SOB, SXT, XOR, MARK, RTT, MUL trap through 010 on the 11/20 | 22 |

The random generator (`scripts/gen_fuzz.py`) builds programs from blocks:
double and single operand instructions in all modes (byte and word), branch
chains, subroutines through JSR/RTS with every link register, JMP in every
legal mode, stack operations, EMT/TRAP/BPT/IOT with handlers, PSW writes and
T-bit traps. Data lives at 20000, a pointer table at 21000 feeds the
deferred modes, and an odd-address or timeout trap resumes at a recorded
address so the program continues.

## Differences from SIMH (by design)

* **Condition codes on an aborted write (A2).** SIMH sets N/Z/V/C before the
  write that takes the bus error; the RTL commits them only after the write.
  CQKC's trap tests fail on SIMH's behaviour, so the RTL follows the
  diagnostic. The random generator never inspects the codes after an
  aborting write.
* **Byte reference to 177777 (A3).** SIMH answers it; on the 11/20 it times
  out, which CQKC uses to recognize the processor. Hence the RTL's OPT.CP
  is 001402 while SIMH reports 005406.

## Defects found during bring-up

All of these were caught by the regression above before the system was
declared complete.

* The microcode honoured START only from its idle loop, so START while
  running was ignored; the harness halts first. CONTINUE with HALT down did
  not single-step; a FETCHC entry now runs one instruction.
* WAIT checked for device completion one count early relative to SIMH. The
  tape-copy comparison caught it: with two completions due close together
  the RTL took the punch interrupt one instruction before SIMH. WAIT now
  idles one count per pass with the service check placed as in the fetch.
* Generator faults, not RTL faults: a subroutine body could overwrite its
  own link register, JSR/JMP with (R)+ jumped two bytes off, mid-instruction
  trap returns hit the A2 difference, and SUB was classed as a byte
  operation (it ends in B). Each was fixed in `gen_fuzz.py`.

## Coverage limits

* Keyboard and line-clock timing are host-driven; they are checked against
  expected results, not in lockstep with SIMH (A6).
* Double bus errors during a trap push are not tested (A8).
* Microcycle counts are not KA11 timing (A9).
