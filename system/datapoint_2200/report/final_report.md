# Datapoint 2200 verification report

Date: 23 December 2026. Issue: [#446](https://github.com/hevangel/ai_hw_engineer/issues/446).

Everything below was run with one command from the repository root; its log was
read, not only its exit status:

```sh
DP2200_NETLIST=/path/to/datapoint2200 DP2200_TAPES=/path/to/dp2200/tapes \
    sh system/datapoint_2200/scripts/run_all.sh
```

Tools: Verilator 5.055 devel, Yosys 0.71+164, SBY 0.71-7 with Yices and
Bitwuzla, GCC 13.3, Python 3.13. Outside inputs and their hashes are in the
[specification](../spec/spec.md#sources) and in `tests/test_software.py`.

## Results

| Check | Result |
|---|---|
| Lint, `-Wall` | no warnings |
| Instructions against the 1971 manual's model | 174 documented codes, 2052 directed cases, 280,570 random instructions in four seeds; next P, registers, flags, stack, memory and time all agree |
| Processor against the original board's netlist | 400 random programs, 858,665 memory words, all 256 codes; no mismatch on any clock phase |
| Devices | 17 of 17 tests |
| Formal | 9 blocks, 18 tasks; all proofs pass and all covers are reached |
| Synthesis (Yosys, generic cells) | 3900 cells plus main and refresh memory; no latches |
| Original software | 7 of 7 runs, below |
| Mutation | 26 of 26 injected faults noticed |
| Panel server | upload, restart, keys, screen, save, memory, run-to-address, capture and refusals |

`python3 tests/compare_8008.py` was run separately; see the
[comparison](datapoint_vs_8008.md). The browser page was also driven by hand with
Playwright: every button, typing, both decks, a rejected file, and a phone-sized
window.

### Original software

Every run starts with the RESTART logic loading the tape.

| Software | What it showed |
|---|---|
| TSTPRO 1.1, processor test | TEST COMPLETED |
| TAPTIM 1.5, cassette timing | recognises "2200 VERSION: 1, TAPE SPEED: 7.5 IPS"; all seven delays within its tolerances |
| TSTDIS, display test | all three sections: character set, rolling pattern, erase, cursor, lamps |
| TSTKEY, keyboard test | asks for the top row and echoes it; the later rows were not done |
| CTOS 3.2 | lists its tape, renames ASM to XYZ on it, and boots again from the rewritten tape with the new name |
| CTOS 3.2, a second original tape | boots and lists its catalogue |
| DIAG2200 1.1 | boots to its menu; its programs were not run |

TAPTIM's own measurements, in milliseconds:

| Delay | Nominal | Tolerance | Measured |
|---|---|---|---|
| after a deck select | 100 | 10 | 103 |
| pre-write | 170 | 17 | 168 |
| post-write | 140 | 14 | 144 |
| pre-read | 75 | 8 | 76 |
| reverse post-read | 140 | 14 | 143 |
| forward post-read | 140 | 14 | 143 |
| slew | 210 | 21 | 189, exactly at the limit |

The slew figure includes the tape's own start and stop, which this model leaves
out.

### Against an independent emulator

```sh
python3 system/datapoint_2200/tests/compare_emulator.py TAPES dp2200sim-headless
```

Mattis Lind's `dp2200sim` (commit `557786db`) and this machine booted the same
CTOS 3.2 tape and were given `cat`, `nam asm,xyz`, `cat`, an unknown command and
`cat`. All six screens are identical, and both rewrote the same five bytes on the
tape. This is not part of `run_all.sh`, because the emulator has to be patched
before it builds and writes to deck 1; the changes are in the script's header and
do not touch how it executes programs. It compares screens and tape, not timing.
The emulator cuts the image off after the record it rewrote, so only the tape up
to there is compared.

## Fidelity

| Level | State |
|---|---|
| 1. Instruction set | reached |
| 2. Architecture | reached for processor and memory; peripherals follow the drawings, without a netlist check |
| 3. Cycle and signal timing | reached for the processor; tape delays checked by TAPTIM; display timing follows the drawing's divider chain |
| 4. TTL topology | not reached: the board's gates exist only in the comparison simulator |

## Progress against the issue

| Milestone | State |
|---|---|
| Sourced specification, evidence classes, conflicts recorded | done |
| Processor, memory, display, keyboard, cassette, restart | done |
| Every documented encoding, flags, branches, addressing, timing | done |
| Directed, random, formal, lint, synthesis, mutation, differential tests | done |
| Original software | done for the list above |
| Original software compared with an independent emulator | done for one CTOS session; no other software was compared |
| Comparison with the 8008 | done |
| Browser interface, historical and engineering modes | done, functional |
| Visual polish of the panel | not started; the issue makes it a separate stage |

## Defects found on the way

- DECK READY followed the manual instead of the drawing, and the tape delays were
  rounded. TAPTIM found both; see the
  [failure note](../../../failure_notes/2026-12-23-datapoint-2200-tape-ready.md).
- With automatic restart, the machine restarted again before the loaded program
  could begin. Our own test found it.
- No test measured the time of a display line. A mutation survived, and
  `display_line_time` now covers it.
- The processor's formal cover could not reach its targets: after reset the first
  fetch waits a whole memory revolution. The cover now counts P first, as the
  boot loader does. The bounded run from reset (60 clocks) has the same weakness
  and shows little; the inductive proof carries the result.

## Limits

- Character shapes are ours. No dump of the original character ROMs was found.
- Tape is bits at constant speed, without signal shape, noise or drop-outs.
- The keyboard delivers codes; matrix scan, bounce and repeat are left out.
- Power-on state is all zeros, for repeatable runs. The original's was random.
- At most 8K of memory. PCMTST and DEMO expect 16K; DEMO halts without it.
- No Version II, printer, modem or external tape.
- The simulation runs at about 0.85 of real speed on the machine used, so a
  "real time" session is slightly slow.
- GitHub project fields for the issue were not updated: this environment's
  GitHub access does not include Projects.
