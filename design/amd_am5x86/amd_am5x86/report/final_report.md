# Verification report: AMD Am5x86

Tools: Verilator 5.049, Yosys 0.33 (formal and synthesis also run with 0.72),
GNU binutils. Command: `scripts/run_all.sh`.

## Results

| Check | Result |
| --- | --- |
| Lint, `verilator --lint-only -Wall`, whole chip | PASS |
| Coherence, 30,000 operations, write-back at 4x | PASS: 16,191 checked reads, 465 HITM#, 619 line writes |
| Coherence, write-back at 3x | PASS: 16,370 checked reads, 490 HITM#, 625 line writes |
| Coherence, write-through at 4x | PASS: 16,552 checked reads, no HITM# |
| Coherence, write-back at 1x | PASS: 19,392 checked reads, 465 HITM# |
| Directed pin-level program, both cache modes at 4x and 3x | PASS, 13 SMM entries write-back, 12 write-through |
| Clock multiplier: one loop from the cache | 5,030 CLK at 4x, 6,703 CLK at 3x, one bus cycle |
| Bounded formal checks, controller (8) and bus (14) | PASS, 7 covers reached |
| Yosys synthesis of controller and bus unit | PASS, no latches, `check -assert` clean |
| Linux 1.2.13, write-back 4x | PASS: 23,486,464 CLK, 22,936 snoops, 329 HITM# |
| Linux 1.2.13, write-through 4x | PASS: 24,420,352 CLK, 23,848 snoops, no HITM# |
| Doom 1.9 shareware `demo1`, write-back 4x | PASS: 150 of 150 frames identical to QEMU, 887 million CLK, 164 million instructions |
| Doom 1.9 shareware `demo1`, write-through 4x | PASS: 367 of 367 frames identical to QEMU; run before the x87 fix below, which Doom does not exercise |
| Quake 1.06 shareware `demo1`, write-back 4x | 100 frames, 83 of them from the demo: frames 0 to 84 identical to QEMU; frames 85 to 99 differ in randomly placed particles and flashes, as QEMU runs do from each other (see below); 2,873 million CLK, 353 million instructions |

![Doom drawn by the RTL](assets/doom.png)

*Frame 120 of the write-back Doom run, as read from the simulated VGA memory.*

![Quake drawn by the RTL](assets/quake.png)

*Frame 30 of the Quake run.*

Quake draws with x87 code, so its frames check the coprocessor and the paging
unit as well. It needs a fixed `host_framerate` for this comparison. Without it
the console and the effects follow the clock, and 14,000 to 35,000 pixels of
the six 3D frames in an earlier run differed from QEMU.

Two effects depend on how fast the processor is, so they differ between correct
machines:

- **Timed messages, from frame 52.** Quake removes a message after three seconds
  of real time, in which the RTL draws few frames. At the default 32 ns per
  instruction QEMU still shows "You got the shells" when the RTL has removed
  it. With QEMU slowed to 128 or 256 ns per instruction (the RTL averages about
  245 ns) every frame from 0 to 84 has an identical reference.
- **Random effects, from frame 85.** Smoke and explosion particles and the size
  of muzzle flashes come from `rand()`. QEMU runs that differ only in speed
  disagree with each other here: in frames 87 to 98 by 138 to 1,067 pixels
  below the messages, against 140 to 1,062 between the RTL and QEMU. The
  flashes in frames 85, 86 and 99 change 2,389 to 7,243 pixels. The differing
  pixels were inspected in frames 88, 92, 94 and 99 and lie in those effects.
  No QEMU run drew the same random values, so frames 85 to 99 are **not** an
  exact check of the chip.

`run_games.sh quake` uses the default speed and therefore reports differences
when `GAME_FRAMES` is above 52. For more frames, run `capture_reference.py`
again with SHIFT 7 and 8 and give all directories to `compare_frames.py`.

The 486 reference needs 77,463,552 clocks for the same boot. That comparison
mixes the clock multiplier and the cache with a different test bus, and is not
a statement about real chips.

## Can the tests fail?

Six faults were put into the controller and bus unit one at a time. The
coherence test caught five. The sixth, installing a line that was snooped while
it was being filled, passed: the snoop still reaches the line afterwards, so
memory stays coherent. The RTL follows the data sheet (section 4.8.10) there,
but no test checks that rule by itself.

## Defects found during this work

Quake found one defect that the earlier tests had missed. An interrupt during
an x87 store hung the processor. The fault was in the shared 386/486 core; see
the [post-mortem](../../../../failure_notes/2026-12-22-i386-x87-store-interrupt-deadlock.md).
The directed test now covers it, and hangs on the old RTL.

The design's own tests found these before release:

- Copy-back data was not driven during a WBINVD scan.
- LOCK# was low in a snoop write-back that came before the locked sequence.
- With the clock multiplier, SMIACT# could return high for less than one CLK
  between two SMM entries, so external logic would miss it (see A11).

## Regressions of designs that share the core

`I486_ENHANCED` is off for all of them. All were rerun after the x87 fix. They were
rerun again after the merge with the Cyrix Cx486 designs, whose own lint,
simulation, formal, synthesis and Linux checks also pass on the merged core.

| Check | Result |
| --- | --- |
| 386 capture replay, physical 386EX vectors | PASS, 1,758,690 cases in 941 files, 0 failures |
| 386 lint, LOADALL and directed review benches | PASS |
| 386 divider and ALU proofs and covers (SymbiYosys) | PASS |
| 486 reference simulation and variant ROMs (i486SX, Am486DX, i486DX A-step) | PASS |
| Am486DX package test | PASS |
| Linux 1.2.13, 386 and 486 | PASS, 83,279,872 and 77,463,552 clocks, unchanged |

Not rerun: the 386 original-software lockstep suite (it needs a Bochs build)
and the 486 Bochs BIOS and FreeDOS boots (they need external images).

The shared core did not parse in Yosys 0.33 or 0.72 because of an existing
`return {…}` statement; it was replaced by an equivalent assignment.

## Limits

- Synthesis is complete only for the new cache controller and bus unit. The
  controller stops at coarse cells with the arrays kept as memories. Yosys
  0.72 reads and elaborates the whole chip, `amd_am5x86` included, but its
  WebAssembly build had not finished converting the shared core after more
  than fifteen minutes, so there is no whole-chip netlist or cell count. Yosys
  0.33 cannot read the shared core. No timing was analysed.
- The formal checks are bounded and abstract the cache array.
- The games run at about 0.15 to 0.3 million CLK per second of host time, so only
  the start of each demo is checked. The PC around the chip is a C++ model.
- No code coverage was collected.
- Instruction timing is not that of AMD silicon. See
  [what is not modelled](../spec/spec.md#not-modelled).
- The reference for SMM is documentation and 86Box source, not a real chip.

## Bus arbitration (2026-12-27, issue #623)

Descriptor updates of the shared core are now one locked read and write. Before, the CPU
undid 715 changes of a second master in 1500 loops. `run_arbitration.sh am5x86` in
`design/i486_reference/scripts` passes all 26 runs. `run_sim.sh`, `run_formal.sh` and the
Linux 1.2.13 boot in write-back mode pass (23,486,464 clocks). The game runs were not repeated.
See the [failure note](../../../../failure_notes/2026-12-27-x86-second-bus-master.md).
