# Verification report — PDP-10 (KA10) Am29xx reconstruction

Date: 2026-12-10. Issue [hevangel/ai_engineer#469](https://github.com/hevangel/ai_engineer/issues/469).

## Reference

The behavioural reference is SIMH's KA10 (`kx10_cpu.c` built for the KA,
`kx10_cty.c`), an independent C implementation that shares no code with this
RTL. The floating-point microcode follows SIMH's algorithms step for step,
and a small Python port of SIMH's FMP/FDVL/fnorm code was used to check
intermediate values while debugging; SIMH itself remains the oracle for every
result in this report.

`scripts/oracle.py` runs a program on both machines and compares:

* the SIMH `show cpu history` rows (PC, C(AC), E, flags, instruction, and
  the second-part rows of byte instructions) with the RTL's instruction-start
  trace, row by row;
* the final PC and flags;
* the accumulators and every 64-word block of memory that the program image
  touches.

## Results

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| Random integer programs vs SIMH | `sh scripts/run_fuzz.sh 200 400` | 200 / 200 identical (5 min 32 s) |
| Random floating-point instructions vs SIMH | `gen_fuzz.py SEED 1 --groups fp`, seeds 1-1800 | 1,800 / 1,800 identical |
| Random floating-point programs vs SIMH | `gen_fuzz.py SEED 200 --groups fp`, seeds 1-40 | 40 / 40 identical |
| Random mixed programs vs SIMH | all groups, 300 instructions, seeds 1-20 | 20 / 20 identical |
| Synthesis | `sh scripts/run_synth.sh` | 20,832 cells, 648 latch bits (the nine slices' A/B latches), `check` clean, Yosys 0.33 |
| Front panel | `sh scripts/run_panel.sh`, LOAD DEMO, START, type `hi` | banner, 1!..12!, H(10) × 1000 = 2928 and the echo on the teletype |
| Waveform | `Vpdp10_am29xx --fst work/waveform.fst --fst-cycles 4000` | FST written |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `smoke` | MOVE/ADD, loops, PUSHJ/POPJ, PUSH/POP, LDB/ILDB/DPB, IMULI/IDIVI | 42 |
| `jrst` | overflow and carry flags, JFCL, JSP/JSR flag save, JRSTF restore, BLT, AOBJN, XCT, JSA/JRA, pushdown overflow | 44 |
| `uuo` | LUUOs with indexing and indirection, unassigned codes, MUUO | 26 |
| `user` | DATAO APR relocation, JRST 1 into user mode, relocated stores, user I/O trap, MUUO from user mode, return to user | 15 |
| `fp` | every FP opcode and mode, rounding ties, FSC, UFA, DFN, unnormalized operands, exponent overflow/underflow, divide check | 50 |
| `pi` (`--max 200000`) | interrupt-driven CTY output on channel 1: CONO/DATAO/CONSZ, JSR at 42, JEN, PI hold/restore | 16,333 |

The random generator (`scripts/gen_fuzz.py`) draws from eleven instruction
groups (move, boolean, half-word, test, arithmetic, jumps, multiply/divide,
shifts, bytes, stack, misc) plus `fp`. Its floating-point operands are mostly
normalized numbers, with zeros, random words, unnormalized fractions, extreme
exponents and negative words with a zero fraction mixed in. `scripts/run_all.sh`
runs lint, the build, the directed tests, the fuzz sweep and synthesis, and
ends with "regression complete".

The generator lays code out from 1000 to 1777, so a program holds at most
448 instructions; `gen_fuzz.py` now refuses larger counts. An earlier
regression asked for 2000, which ran code over the data block and the
indirect words. Separately, a direct data address (up to 2057) plus an
index (up to 037) could reach the indirect words at 2100-2117 and overwrite
one with a word whose indirect bit pointed back into the accumulators.
Either way the program could build an endless indirect chain, which hangs
SIMH, the RTL and a real KA10 alike. Direct data addresses now stay in
2000-2037. Both faults were in the generator, not the machine.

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
9. **SIMH's first device event.** The first CTY completion after `step`
   lands up to about 80 counts later in SIMH than the same interval later in
   the run. The interval between later completions matches exactly. The
   offset shrinks to zero when the first DATAO comes about 2,000 loop passes
   into the run, so the PI test idles first. This is SIMH's start-of-run
   event-queue accounting, not CTY behaviour.
10. **Random programs that never stop.** AOS/SOS aimed at code turned a jump
    into a jump to itself; the generator gives forward code targets only to
    jumps.
11. **Yosys 0.33.** The byte-mask loop's `int'()` cast was rejected; it now
    compares a sized cast of the loop index.

## SIMH behaviours reproduced, and ones avoided

* ASH and ASHC detect overflow with 64-bit C shifts, which lose bits for
  large counts. The random generator keeps their counts at 0-28.
* FADL/FSBL/FMPL store a low word whose exponent is SC − 27 without
  complementing it for negative results.
* FDV, FDVR and so on store nothing when the dividend fraction is zero
  (except the word 400000,,0); divide check sets OVR, FOV and DCK and stores
  nothing.
* SIMH's FDV loops forever when a rounded quotient reaches exactly 2^27
  (dividend just under twice the divisor). The RTL behaves the same way; the
  case needs a quotient within one unit of 2^29 and has not come up in the
  random runs.

## Boundaries

* Devices: only APR, PI and the console teletype. The paper-tape reader and
  punch, line printer, DECtape and disks are not built, so no DEC diagnostic
  or monitor has been run; validation is against SIMH with directed and
  random programs.
* The APR clock is tested functionally only (SIMH runs it from wall time).
* There is no formal property set for the system.
* Nothing claims timing fidelity to the 1967 machine. The microcycle count
  per instruction is a property of this microcode.

## Reproduction

SIMH's KA10 must be built from the SIMH sources (`make pdp10-ka`) and named
through `SIMH_PDP10`:

```bash
SIMH_PDP10=/path/to/BIN/pdp10-ka sh system/pdp10_am29xx/scripts/run_all.sh
```
