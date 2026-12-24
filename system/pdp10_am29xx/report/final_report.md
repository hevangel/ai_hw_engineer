# Verification report — PDP-10 (KA10) Am29xx reconstruction

Date: 2026-12-10, DEC diagnostics added 2026-12-12, paper tape, READ IN, the
line printer, DECtape, the console address switches and the RP10 disk added 2026-12-14. Issue [hevangel/ai_engineer#469](https://github.com/hevangel/ai_engineer/issues/469).

## Reference

The behavioural reference is SIMH's KA10 (`kx10_cpu.c` built for the KA,
`kx10_cty.c`, `kx10_pt.c`, `kx10_lp.c`, `kx10_dt.c`), an independent C implementation
that shares no code with this RTL. The oracle is SIMH at a pinned commit
with one patch to its event queue (finding 16), built by
`scripts/build_simh_oracle.sh`. The floating-point microcode follows SIMH's algorithms step for step,
and a small Python port of SIMH's FMP/FDVL/fnorm code was used to check
intermediate values while debugging; SIMH itself remains the oracle for every
result in this report.

`scripts/oracle.py` runs a program on both machines and compares:

* the SIMH `show cpu history` rows (PC, C(AC), E, flags, instruction, and
  the second-part rows of byte instructions) with the RTL's instruction-start
  trace, row by row;
* the final PC and flags;
* the accumulators and every 64-word block of memory that the program image
  touches;
* with `--readin TAPE`, the program comes in by READ IN from a paper tape on
  both machines (SIMH `boot ptr`), and the punched tapes are compared byte for
  byte;
* with `--lpt`, the printed files are compared byte for byte;
* with `--dt TAPE`, both machines mount a copy of the DECtape image on unit
  0, and the images are compared byte for byte after the run;
* with `--dp DISK`, both machines mount a copy of the RP03 pack image on
  RP10 drive 0, and the packs are compared byte for byte after the run.

The second reference is DEC's own **KA10 processor diagnostics**
(MAINDEC-10-DAKAA..DAKDB, January 1977, from the KLAD pack hosted at
[pdp-10.trailing-edge.com](https://pdp-10.trailing-edge.com/klad_sources/index.html)),
which check their own results and halt or print a fault report. Their
assembled MACRO-10 listings are fetched at test time (they are DEC
software and not stored here) and turned into memory images by
`scripts/lst10img.py`; the diagnostics from DAKAI on run under DEC's
Subroutine Program (MAINDEC-10-DDQDA, SUBRTN), loaded the same way.

## Results

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| Random integer programs vs SIMH | `sh scripts/run_fuzz.sh 200 400` | 200 / 200 identical (5 min 32 s) |
| Random floating-point instructions vs SIMH | `gen_fuzz.py SEED 1 --groups fp`, seeds 1-1800 | 1,800 / 1,800 identical |
| Random floating-point programs vs SIMH | `gen_fuzz.py SEED 200 --groups fp`, seeds 1-40 | 40 / 40 identical |
| Random mixed programs vs SIMH | all groups, 300 instructions, seeds 1-20 | 20 / 20 identical |
| DEC KA10 diagnostics | `sh scripts/run_diags.sh` | 21 / 21 PASS in 2 min 59 s (table below) |
| Mutation check | JFFO of zero made to store ones in AC+1 | DAKAM reports `C(AC+1) FAILED`, fault AM30101; microcode restored |
| Synthesis | `sh scripts/run_synth.sh` | 63,377 cells (the RP10 with its eight drives' state is 28,489 of them, the TD10 9,269), 648 latch bits (the nine slices' A/B latches), `check` clean, Yosys 0.33 |
| Front panel | `sh scripts/run_panel.sh`, LOAD DEMO, START, type `hi` | banner, 1!..12!, H(10) × 1000 = 2928 and the echo on the teletype |
| Waveform | `Vpdp10_am29xx --fst work/waveform.fst --fst-cycles 4000` | FST written |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `smoke` | MOVE/ADD, loops, PUSHJ/POPJ, PUSH/POP, LDB/ILDB/DPB, IMULI/IDIVI | 42 |
| `jrst` | overflow and carry flags, JFCL, JSP/JSR flag save, JRSTF restore, BLT, AOBJN, XCT, JSA/JRA, pushdown overflow | 44 |
| `uuo` | LUUOs with indexing and indirection, unassigned codes, MUUO | 26 |
| `user` | DATAO APR relocation, JRST 1 into user mode, relocated stores, user I/O trap, MUUO from user mode, return to user | 15 |
| `fp` | every FP opcode and mode, rounding ties, FSC, UFA, DFN, unnormalized operands, exponent overflow/underflow, divide check | 50 |
| `pi` (`--max 200000`) | interrupt-driven CTY output on channel 1: CONO/DATAO/CONSZ, JSR at 42, JEN, PI hold/restore | 14,328 |
| `ptape` (`--readin`) | READ IN from a RIM10 tape; reader ASCII polled, binary by BLKI on channel 2 with the pointer counting out; punch ASCII and binary; reading past the end of the tape; DATAI with DONE clear | 134,865 |
| `dtape` (`--dt`) | TD10 with a TU55 on unit 0: forward search with the block numbers by interrupt, READ of a block by BLKI, WRITE DATA of the next by BLKO, stop, reverse READ of a part block, job-done interrupts, select of a unit with no tape (ILLEGAL, SELECT ERROR), DATAI DTS | 151,365 |
| `abrk` (`--as 2000 --acond C`) | console address switches at 2000: ADDRESS BREAK on data fetch, write and instruction fetch, each logging 25 kinds of reference (MOVE/MOVEM/ADD/ADDM, AOS, SKIP, EXCH, HRRM, HLL, TDNE, indirect and indexed, XCT, JRST, ILDB/LDB/IBP/DPB, PUSH/POP, BLT, MOVES, FADM, CONI) and taking the flag as an APR interrupt; ADDRESS STOP on fetch and write (20 stops continued) and on data fetch (14) | 260 / 260 / 251 / 241 / 150 |
| `dpk` (`--dp`, `--memk 64`) | RP10 with an RP03 on drive 0, every operation ending in an interrupt on channel 4 that logs CONI and DATAI: attention at start, seek, write of 192 words from a channel program with a jump (a short sector zero-filled), read back with 8 words skipped, search error, sector error, a drive with no pack, DATAO while busy, stop by CONO, control word stored by CONO, missing core (NXM), recalibrate, a seek past cylinder 256, read and write across the end of the cylinder, read of sector 0, write header refused, no-op | 20,918 |
| `lpt` (`--lpt`) | LP10: clear, polled DATAO, tabs, CR/LF, form feed, DEL escape, a line past 132 columns, the vertical skip codes, DATAO while busy, clear mid-line, output by interrupt on channel 3 started by CONO with DONE set | 2,489 |

The random generator (`scripts/gen_fuzz.py`) draws from eleven instruction
groups (move, boolean, half-word, test, arithmetic, jumps, multiply/divide,
shifts, bytes, stack, misc) plus `fp`. Its floating-point operands are mostly
normalized numbers, with zeros, random words, unnormalized fractions, extreme
exponents and negative words with a zero fraction mixed in. `scripts/run_all.sh`
runs lint, the build, the directed tests, DEC's diagnostics, the fuzz sweep
and synthesis, and ends with "regression complete" (7 min 34 s on
2026-12-12).

The generator lays code out from 1000 to 1777, so a program holds at most
448 instructions; `gen_fuzz.py` now refuses larger counts. An earlier
regression asked for 2000, which ran code over the data block and the
indirect words. Separately, a direct data address (up to 2057) plus an
index (up to 037) could reach the indirect words at 2100-2117 and overwrite
one with a word whose indirect bit pointed back into the accumulators.
Either way the program could build an endless indirect chain, which hangs
SIMH, the RTL and a real KA10 alike. Direct data addresses now stay in
2000-2037. Both faults were in the generator, not the machine.

| Diagnostic | Content | Result |
| --- | --- | --- |
| DAKAA-DAKAG | basic instruction diagnostics 1-7 (stand-alone) | 3 iterations each, ending at the planted HALT; identical to SIMH instruction by instruction |
| DAKAH | basic instruction diagnostic 8: APR, PI, clock, non-existent memory, protection, user mode | 3 iterations with 128K words and host clock ticks (RTL only: SIMH's clock is wall time; SIMH also completes 3 iterations at 128K) |
| DAKAI-DAKAM | basic instruction diagnostics 9-13 (9 and 10: shift and rotate), under SUBRTN | 262-489 error-free passes each in 30 M microcycles |
| DAKBA-DAKBC | basic instruction reliability tests 1-3, under SUBRTN | 3-6 error-free passes |
| DAKCA, DAKCB | advanced instruction diagnostics (FSC, FAD/FSB, UFA; FMP/FDV, DFN) | 378 and 726 error-free passes |
| DAKDA | arithmetic reliability diagnostic | 2 error-free passes |
| DAKDB | random instruction reliability diagnostic | 406 error-free passes |
| DAKBD | reliability test 4 (memory and both modes) | stops in the Subroutine Program's memory sizing with "NON-EX MEMORY"; SIMH stops identically (teletype output equal line for line), so this is a configuration question shared with the reference, not an RTL difference |

The stand-alone diagnostics are started at 30000 with MONTEN set (as if
DIAMON had loaded them), three iterations, and RETURN pointed at a HALT at
27000. Under SUBRTN the programs run forever; errors are reported on the
teletype, so a pass is "at least two passes counted in PASCNT and nothing
printed after the banner". The diagnostics read the line clock (SIMH's runs
from wall time), so those under SUBRTN are compared by their own checks,
not in lockstep.

## Findings

These came up during bring-up. Each was found by the SIMH comparison or by a
tool, not by reading the RTL.

1. **Combinational loop through the sequencer.** The first build stopped
   with Verilator's "Active region did not converge": the Am2910's
   combinational microaddress fed the control store, whose condition select
   fed back into the Am2910. A control-word pipeline register (reset value
   decodes as a jump to zero) breaks the loop, as on most Am2910 boards.
2. **Fast memory and reset.** Host-loaded accumulators read back as zero
   because reset cleared fast memory. Fast memory now has no reset; under
   reset the pipeline register holds a no-op, so the CPU writes nothing.
3. **Carry of the previous microword.** Negative FMP products were off by
   one in the last place. `cn=CYQ` used the falling-edge carry copy, which
   is replaced in the middle of the word that consumes it, so the slice RAM
   write at the rising edge saw the new carry. A rising-edge copy (`cy0_p`)
   holds the previous word's carry for the whole cycle.
4. **Fraction-zero tests.** DFN, FMP and FDV tested "fraction is zero" on
   the sign-extended fraction source, which is never zero for a negative
   word. These tests now AND with a fraction-mask constant.
5. **FDVL low-word exponent.** FE = exponent − 26 was computed with SUBR and
   no carry-in, giving exponent − 27. The microcode now sets `cn=ONE`.
6. **FDVL with unnormalized dividends.** The quotient can have fewer than 27
   significant bits; the microcode normalizes it and handles a zero quotient
   as SIMH does.
7. **Shared oracle work directory.** Parallel sweeps reported spurious
   mismatches because every run wrote the same SIMH script and trace files.
   Each run now has its own directory.
8. **SIMH history formatting.** SIMH's result column widens past 12 digits
   for some byte instructions; the parser accepts any width.
9. **SIMH's first device event (superseded by 16).** The first report put
   a varying CTY interrupt down to SIMH's wall-clock calibration, made the
   PI test idle for 2,000 loop passes and let `run_all.sh` retry it three
   times. That explanation was wrong; finding 16 has the cause. The idle
   loop and the retries are gone.
10. **Random programs that never stop.** AOS/SOS aimed at code turned a jump
    into a jump to itself; the generator gives forward code targets only to
    jumps.
11. **Yosys 0.33.** The byte-mask loop's `int'()` cast was rejected; it now
    compares a sized cast of the loop index.

Found by DEC's diagnostics after the first report (post-mortem in
[failure_notes/2026-12-12-pdp10-ka10-nxm-and-parity-flag.md](../../../failure_notes/2026-12-12-pdp10-ka10-nxm-and-parity-flag.md)):

12. **Non-existent memory was not modelled.** Core was always 256K words and
    the NXM flag was never set; DAKAH's MOD53 halts. Memory size is now
    selectable (`mem_size_i`, `--memk`), and a reference above it sets the
    flag and abandons the instruction as SIMH does (A9). A failed read in
    user mode outside the relocation limits now aborts the same way (before,
    only failed writes were caught).
13. **Fetch failure skipped the interrupt.** With the abort going straight
    to LAST, a failed instruction fetch refetched forever instead of taking
    the APR interrupt (DAKAH MOD180). Fetch failures now go through FABORT,
    which takes a pending interrupt first, as SIMH's fetch does.
14. **CPA parity-interrupt enable missing from PI.** CONO PI bits 21/20 and
    CONI PI bit 20 (DAKAH MOD60) are now a flag (A10).
15. **Listing extraction.** Two first attempts failed in the tooling, not the
    machine: lines flagged with MACRO-10 error letters ("6298Q") were
    skipped, leaving zero words in DAKAC; and the Subroutine Program's
    listing holds a second, user-mode assembly that had to be cut off.

Found while adding the peripherals (post-mortem in
[failure_notes/2026-12-14-pdp10-device-timing-oracle.md](../../../failure_notes/2026-12-14-pdp10-device-timing-oracle.md)):

16. **SIMH drops counts when an event fires late.** SIMH processes its
    event queue only at the top of the instruction loop and after an
    effective-address step, but a core reference also counts down, so an
    event can fall due inside an instruction and run a few counts late.
    `sim_process_event` then sets the next event's countdown from the
    queue without keeping those counts, so every later event moves later
    by them. The KA10 always has its wall-clock-calibrated clock and the
    console poll in the queue; how late they run differs from run to run,
    and so did every device completion queued behind them (the paper-tape
    BLKI interrupts moved by an instruction in four runs out of four, the
    CTY interrupts now and then). `scripts/simh_event_catchup.py` keeps the
    late counts, so each event falls due at its own time; four runs are then
    identical, and the RTL matches them with no idle and no retry. The
    patch changes only SIMH's queue arithmetic, not any device or CPU code.
17. **DATAO started its device one count early.** SIMH's DATAO reads its
    word from core (one count) before it calls the device, and the
    completion counts from there; the RTL counted from before the read.
    The line printer's interrupt test caught it (an interrupt one
    instruction early); the CTY and punch had the same fault, hidden
    because their tests poll in two-instruction loops or happened to fall
    on the right side of a check point. DATAO now starts its unit from the
    time that includes the read (A15).
18. **Mode of a paper-tape read.** The reader first chose ASCII or binary
    when the read started; SIMH's `ptr_svc` looks at the status register
    when the read completes. The reader now prepares both answers while the
    read is in progress (A13).

19. **IBP's pointer read is a modify read.** The first address-break run
    classed IBP's read of its pointer as a data fetch; on the KA10 build
    SIMH's IBP falls through into the ILDB code, which reads the pointer
    with its modify argument set, so the read counts as a write. The
    microcode now tags that read `rmw=ONE` for all three byte-increment
    instructions. Found by the oracle while the feature was being built.

## SIMH behaviours reproduced, and ones avoided

* ASH and ASHC detect overflow with 64-bit C shifts, which lose bits for
  large counts. The random generator keeps their counts at 0-28.
* FADL/FSBL/FMPL store a low word whose exponent is SC − 27 without
  complementing it for negative results.
* FDV, FDVR and so on store nothing when the dividend fraction is zero
  (except the word 400000,,0); divide check sets OVR, FOV and DCK and stores
  nothing.
* After an address stop between ILDB's two passes, CONTINUE re-reads the
  pointer (SIMH clears BYF5 when it starts), so a data-fetch stop on the
  pointer stops again every time; the RTL does the same (A19).
* SIMH's FDV loops forever when a rounded quotient reaches exactly 2^27
  (dividend just under twice the divisor). The RTL behaves the same way; the
  case needs a quotient within one unit of 2^29 and has not come up in the
  random runs.

## Q-fill cleanup after the Am2901 model fix

The datapath used to feed some Q fills from falling-edge copies, because the
Am2901 model could clock Q after F had moved on to the next word (see
[the failure note](../../../failure_notes/2026-12-22-am2901-ramqd-q-shift-race.md)).
The model now holds Q's input in a master latch, so the Q fills take the
live slice outputs:

* `QF_NOTY0` (the three divide loops) and `QF_Y0` (no microword uses it) take
  `y_o[35]`. The `y0_q` register, which fed only these, is removed.
* `QF_RX` (multiply, shift, rotate and floating-point loops) takes the live
  RAM shift-out bits. `rmsb_q` and `rlsb_q` stay, because the `CC_RMSB` and
  `CC_RLSB` sequencer conditions are sampled at the rising edge outside the
  slices, which the model fix does not cover.

`run_all.sh` passes with Verilator 5.054, Yosys 0.71 and SIMH `45ccc784`:
lint, the directed tests against SIMH, the 21 KA10 diagnostics, the 200 x
400 fuzz run and synthesis. As a negative check, the new wiring on the
unfixed model fails the fuzz seeds against SIMH.

## Boundaries

* Devices: APR, PI, the console teletype, the paper-tape reader and punch
  (with READ IN), the LP10 line printer and the TD10 DECtape control with
  eight transports, the RP10 disk control with eight RP03 drives on a DF10
  channel, and the console address switches. No monitor has been run, and
  DEC's diagnostics are still loaded directly into memory from their
  listings rather than read in from tape or disk.
* The printer mechanism (132 columns, the 66-line form, the carriage-control
  codes) is modelled in the host bench, as SIMH models it in `lpt_svc`; the
  RTL is the LP10 controller and hands over seven-bit characters.
* The APR clock is tested functionally only (SIMH runs it from wall time).
* There is no formal property set for the system.
* Nothing claims timing fidelity to the 1967 machine. The microcycle count
  per instruction is a property of this microcode.

## Reproduction

The oracle is SIMH's KA10 at a pinned commit with the event-queue patch of
finding 16. `scripts/build_simh_oracle.sh DIR` clones, patches and builds
it; name the result through `SIMH_PDP10`:

```bash
sh system/pdp10_am29xx/scripts/build_simh_oracle.sh /tmp/simh
```

```bash
SIMH_PDP10=/tmp/simh/BIN/pdp10-ka sh system/pdp10_am29xx/scripts/run_all.sh
```

An unpatched SIMH still runs the tests, but the interrupt-driven ones
(`pi`, `ptape`, `lpt`) can then differ from run to run by an instruction.
