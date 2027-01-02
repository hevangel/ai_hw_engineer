# Verification report — PDP-1 Am29xx reconstruction

Date: 2026-11-04. Issue [#184](https://github.com/hevangel/ai_engineer/issues/184).

## What was verified

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented local waivers) |
| Build | `sh scripts/build_sim.sh` | `work/obj/Vpdp1_am29xx` built |
| Instruction-level oracle | `oracle_simh.sh` + `oracle_compare.py` | **100 / 100 instructions match SIMH exactly** (PC, AC, IO, OV) on the directed programs; the two early defect reproducers (`smoke`, `demo`) now match too |
| Synthesis | `sh scripts/run_synth.sh` | 67,467 cells with all peripherals (6,350 for the original CPU-only build); 360 latch bits, all inside the five Am2901 slices |
| Console keys | `python3 scripts/test_console.py` | 17 checks: START (up, down, extension bank, EXTEND), STOP (also in a device wait), CONTINUE, EXAMINE, DEPOSIT, READ IN (short, wrong and historic tapes); READ IN of Spacewar! 3.1 leaves 2,524 nonzero words and start address 4, identical to SIMH's `boot ptr` |
| Panel server | `python3 scripts/test_panel.py` | tape uploaded, read in and run through the web server; EXAMINE matches memory |
| Panel demo | `run_panel.sh`, LOAD DEMO | 64 display points, typewriter codes `P D P 1 CR`, machine halts |

Per-program oracle results (RTl vs SIMH PDP-1, commit `698dc8a1`):

| Program | Instructions compared | Result |
| --- | --- | --- |
| `smoke` | 11 | match (was defect 2, fixed) |
| `arith` (one's complement, ±0, EAC, overflow) | 8 | match |
| `logic` | 10 | match |
| `shift` (12 subcodes, multi-step) | 35 | match |
| `jumps` (jmp/jsp/cal/jda/xct/indirect) | 13 | match |
| `skip` (all members + inverted) | 15 | match |
| `index` (idx/isp/sad/sas) | 9 | match |
| `operate` (cla/cma/lat/cli/clf/stf) | 10 | match |
| `demo` (display + typewriter) | 717 | match (was defect 1, fixed) |

The comparison reads SIMH's `show cpu history` dump and the RTL's
instruction-start trace, both at the same state point, and stops at the first
difference. It is an independent implementation: SIMH's PDP-1 is a separate
C code base, not derived from this RTL.

### Early defects (found by the oracle, since fixed)

Both were fixed in the ADD/SUB overflow formula and the end-around-carry
loop; the reproducers below now match SIMH. The text is kept as the record.

**Defect 1 — spurious overflow.** `0o370000 + 0o4000` produces the correct sum
`0o374000` but sets OV; SIMH and the handbook rule leave OV clear (the operands
share a sign and the result keeps it). The flag is sticky, so the demo
comparison diverges at instruction 690 of 717 on OV alone. Reproducer:

```pdp1
        lac 20          ; M[20] = 0o370000
        add 21          ; M[21] = 0o4000
        hlt
```

**Defect 2 — EAC repair loop on subtraction.** `0o1235 - 0o000001` should
return `0o1234` with the end-around carry applied once. The repair loop instead
iterates hundreds of times and leaves AC = 0, so `tests/smoke.pdp1` diverges at
its fifth instruction. The `arith` program passes because its subtraction cases
(`0o400000-1`, `1-2`, `+0-1`) take a different path through the same loop.

Both live in the end-around-carry/overflow glue (`src/pdp1_datapath.sv` and the
`ADD_FIX`/`FIX_TEST` microcode pair). They are recorded rather than papered
over: the directed suite is split into the seven programs that pass and the two
reproducers, and no test was weakened to make the suite green.

### Defects the oracle caught

These are recorded because they show what the cross-check is for; all three
were fixed before the results above:

1. **Indirect addressing replaced the whole instruction word.** `jmp i 40`
   took the opcode from the indirect word instead of keeping the original, so
   every indirect jump dispatched the wrong handler. Fixed by loading only
   IR[12:0] during an indirect step.
2. **Combined shift fill raced the shift.** Each AC/IO phase overwrote the one
   edge latch the other phase still needed, so `rcl`/`rcr` inserted the
   *post-shift* edge bit. Fixed with one edge latch per register, both captured
   before either register shifts.
3. **`CRTN` needs the condition asserted.** The Am2910 pops the stack only on
   a passing condition, so the microcode subroutines returned to the wrong
   address and corrupted `szo`, `cla` and the EAC repair path.

The first two produced wrong architectural state that per-instruction unit
tests written from the same reading would have missed; the third produced a
silent fall-through that only a real program exposed.

A later defect escaped this list. Unused opcodes (00, 05, 06, 17, 36) ran a
DECtape event step and continued instead of halting: the dispatch ROM's
fixed illegal address had been given to the DECtape handler. The fuzz
compare missed it because it accepted traces of different lengths. It was
found by the PDP-1 Rust emulator in ai_sw_engineer, an independent model
compared with this RTL instruction by instruction. `test_illegal.py` and a length check in `oracle_compare.py` now cover it (failure note
2026-12-24, illegal opcodes).

## Instruction proof

`scripts/run_formal.py` takes one arbitrary instruction, with arbitrary AC,
IO, operand, address and other memory, from reset through the real microcode,
Am2910 and Am2901 slices, and checks AC, IO, OV, PC, program flags, the memory
write and the halt state against the specification. All nine opcode groups are
proved. Six cover jobs reach the states the proof is about, and four mutants
(among them the `dzm` defect below and the earlier
illegal-opcode defect, put back) are caught.

The proof assumes that a microinstruction that uses the slice output as its own
input selects the path that has no loop; the script checks this in the
microcode source.

It found two defects that every earlier test had passed (failure note
2026-12-24, instruction proof):

- `dzm` stored slice RAM word 4, which nothing ever wrote. Simulation starts
  that RAM at zero; real parts do not. With non-zero power-up contents, 13 of
  60 fuzz programs matched SIMH; after the fix (reset writes the word), 60 of 60.
- Shifts with undefined subcodes 04, 10 and 14 ran as the next subcode instead
  of halting as illegal. `test_illegal.py` now covers them (28 cases).

## What was not verified

- **Spacewar! 3.1 is compared with SIMH while it runs, not only after loading.** The point stream the game plots on the Type 30 equals SIMH's (all of the 27,000-29,000 points SIMH plots in a run, in order, with position and intensity; the count varies because SIMH paces display waits by host time) when SIMH runs headless with a logging display (`system/_shared/simh_display`). SIMH counts display-completion waits as steps, so instruction counts cannot be compared directly. A step-by-step comparison of the start found that `law i` loaded +N instead of -N (failure note 2026-12-24); 5,500 instructions agree after the fix. A second run changes both players' control boxes at fixed points in the game: all of the roughly 41,900 points SIMH plots are equal there too, and play leaves the idle game's path at point 1,530. **Spacewar! 4.1 is not run.** `sw41f.rim` is archived with provenance
  (bitsavers, CHM 2005 modification of the 2/20/63 source). The read-in path
  it needs now exists, but it has not been tried here or on SIMH.
- **`mus` and `dis`** are the 1961 step instructions. SIMH without its `MDV`
  option executes the same steps, and the fuzz compare includes them. The
  later hardware multiply-divide option is not built.
- **Device oracle coverage.** Line printer, serial drum, completion breaks and the paper-tape
  boot of Spacewar! 3.1 are compared with SIMH (`test_lpt/drum/drumsbs/spacewar.py`); the
  clock is checked against its host tick only. The paper-tape reader and punch work frame by frame: `test_ptr.py` copies the historic Spacewar! 3.1 RIM tape through `rpa i`, `rpb i` and `rpb`/reader flag/`rrb` to the punch (`ppa i`, `ppb i`), and the 8,331 punched frames equal the predicted frames and SIMH's punch file. Before this the bench assembled 18-bit words on the host, so `rpa` returned a word instead of a frame and the punch kept no frames. `test_tty.py` prints all 62 typewriter codes in both cases with case and ribbon shifts through the host typewriter model, `host/fiodec.py`; the text equals SIMH's typewriter output (failure note 2026-12-23 covers an assembler shift-count bug this test exposed). The keyboard had no buffer or flag of its own and did not set program flag 1, so a program waiting on flag 1, as PDP-1 programs do, never saw a key. It now follows SIMH's `tti_svc`, and `test_kbd.py` types 30 keys (39 codes with case shifts) that a flag-1 wait loop reads identically on the RTL and on SIMH (SEND command). The Type 30 point plot is compared with SIMH through Spacewar! (`test_spacewar.py`). The light pen and control boxes are checked against expected values (`test_pen.py`; SIMH's pen needs its display library). The Type 23 parallel drum (`test_drp.py`) matches SIMH in memory, the whole drum image, the DRA positions and the PC saved by its break on address. Building it moved the check-status word (CKS) to SIMH's (and the real machine's) bit positions; it had been a four-bit subset at the low end. The punch, print-done, space-done and light-pen bits were added later; `test_cks.py` compares CKS with SIMH after each completion and found the sequence-break bit showing a request with the system off (now the enable alone, as SIMH; failure note 2026-12-14).
- **Type 550 DECtape** is compared with SIMH (`test_dectape.py`): memory and tape image are identical
  after search, write, reverse search, read-all and read with checksum. One transport only; off-reel,
  deselect-while-moving and write lock are not modelled.
- **Memory extension (Type 15).** The PC, MA and the drums' memory addresses are 16 bits;
  EEM/LEM, extend-mode indirection and the OV'EXT'PC link word follow SIMH. `test_ext.py`
  matches SIMH on an 8K machine instruction by instruction and in all of memory, and takes
  a break in bank 1 (memory compared except the timing-dependent break block). Mutations
  (no extend restore on dismissal; PC counting across banks) are caught. While adding it,
  the build was found not to regenerate the control store from the microcode source;
  `build_sim.sh` now assembles it on every build.
- **Sequence break** follows SIMH: AC, OV'PC and IO are saved at 4*level..+2 and the handler
  is entered at +3 (the earlier two-word AC/PC, entry-at-2 model was corrected).
- **Outside the instruction proof:** `xct`, `iot`, extend mode, sequence
  breaks, more than one indirect step, and OV or program flags already set.
  Fuzz and the directed tests cover these.

## Limits (from the specification)

- Not transistor-level or electrical: the Am2901/Am2910 models are the
  repository's digital contracts.
- Timing: one microcycle is one clock; the documented 5 µs core cycle is
  modelled as `core_cycles × 5 µs` and shown in the panel. Internal microcycle
  sequencing is a reconstruction, not the original machine's.
- Memory: combinational read port, no destructive read, no core endurance or
  analog behaviour.
- Profile: no PDP-1D extensions and no display-list revision. The 64K memory
  extension is built (4K by default).
- FPGA acceptance is a separate issue and is not claimed here.

## Reproducing the oracle

```sh
# 1. build the RTL model (project image)
sh system/pdp1_am29xx/scripts/build_sim.sh
# 2. run the directed programs on the RTL
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer:latest \
    bash system/pdp1_am29xx/scripts/run_all.sh arith logic shift jumps skip index operate flags smoke demo
# 3. run the same images on the pinned SIMH container
sh system/pdp1_am29xx/scripts/build_oracle.sh     # builds work/bin_pdp1
mkdir -p work/oracle && cp work/bin_pdp1 system/pdp1_am29xx/scripts/oracle.Dockerfile work/oracle/
docker build -f work/oracle/oracle.Dockerfile -t pdp1-oracle:local work/oracle
docker run --rm -v "$PWD:/work" -w /work pdp1-oracle:local \
    bash system/pdp1_am29xx/scripts/oracle_simh.sh arith logic shift jumps skip index operate flags smoke demo
# 4. compare
python3 system/pdp1_am29xx/scripts/oracle_compare.py arith logic shift jumps skip index operate flags smoke demo
```

The oracle container is built from Ubuntu 24.04 with SIMH built at commit
`698dc8a1` (pinned in `spec/reference/simh_commit.txt`); PCRE is disabled
because only SIMH's SEND/EXPECT helpers use it.

## Panel and waveform

`run_panel.sh` serves the panel on port 8090. The panel drives the Verilator
model over stdin/stdout (`STATE`, `RUN`, `STEP`, `RESET`, `LOAD`, `KEY`, `TAPE`,
`WAVE`, and `PRESS` with `TA`, `TW` and `EXTEND` for the console keys), displays the live registers, the console switches, the Type 30 points
and the typewriter stream, and captures 4,000 microcycles to
`work/waveform.fst` for the bundled Surfer viewer. The FST capture and the
`/waveform.fst` endpoint are exercised by the panel; the embedded Surfer view
is served from `/opt/surfer/webapp` like the other systems in this repository.
