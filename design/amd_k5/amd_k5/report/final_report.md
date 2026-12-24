# Verification report: AMD-K5

Date: 24 December 2026. Tools: Verilator 5.049, Yosys 0.72 with `read_slang`,
Unicorn 2.1.4, QEMU 8.2.2. Command: `scripts/run_all.sh`.

## Results

| Check | Result |
| --- | --- |
| Lint, `verilator --lint-only -Wall`, Models 0 to 3 | PASS |
| 18 system programs, Model 1, 11 bus variations | PASS, 192 of 192 runs |
| The same with NA# and EWBE# at random, 8 variations | PASS, 144 of 144 |
| Models 0, 2 and 3, every program | PASS, 54 of 54 |
| Self-modifying code, code changed by another bus master and store order, with inquire cycles, 24 seeds each | PASS, 72 of 72 |
| Instruction cache with inquire cycles into running code | PASS, 160 of 160 seeds |
| Reset, BIST, boundary scan, functional redundancy checking | PASS, 6 of 6 |
| Random 16- and 32-bit programs against Unicorn, registers after every instruction | PASS, 64 of 64 programs |
| Random x87 programs against the host processor, with masked and unmasked exceptions | PASS, 840 of 840, 48,000 instructions |
| Protection, tasks, V86 and debug cases of `design/i486_reference/tb/privilege`, plain and with random bus timing twice | PASS, 311 of 311 each; 3 have an expected result of their own for the K5 |
| Transcendental instructions against 90-digit arithmetic | PASS, 2,000 operations within one unit in the last place |
| Clocks per instruction against AMD's tables (20007E) | 145 of 153 as in the tables; 8 known differences |
| Bounded proofs: ALUs, reservation stations, bus unit (18 clocks), test port | PASS, every cover reached |
| Yosys synthesis, Models 0 and 1 | PASS, no latches, `check -assert` clean |
| Doom 1.9 shareware `demo1` | PASS: 150 of 150 frames identical to QEMU, 262 million CLK, 201 million instructions |
| Quake 1.06 shareware `demo1` | 100 frames: 0 to 85 identical to QEMU, 86 to 99 differ in random effects (see below); 487 million CLK, 349 million instructions. This run is from before the last fixes; its repeat is under way |

![Doom drawn by the RTL](assets/doom.png)
![Quake drawn by the RTL](assets/quake.png)

*Frame 120 of the Doom run and frame 30 of the Quake run.*

The games run from PC DOS 3.30 on a simulated PC whose chip set asks for
pipelined cycles (NA#) at random.

Quake places smoke and explosion particles and sizes muzzle flashes with
`rand()`, and removes messages after a real time, so correct machines of
different speed draw them differently. In frames 86 to 99, 144 to 959 pixels
below the messages differ from the closest QEMU run. Where another QEMU run shows
the same moment, it differs by up to 1,027. The pixels of frames 86, 90, 94 and
97 were inspected and lie in those effects. These 14 frames are **not** an exact
check of the chip.

## What the tests can detect

These numbers were measured before the last fixes (the last post-mortem below) and not repeated.

- **Bus unit:** 13 deliberate faults, among them an unlisted pair of overlapping
  cycles, a missing turnaround clock, a third cycle and a write in spite of EWBE#.
  The proof finds all 13. Simulation alone missed two of the five it was tried on.
- **ALU and burst length, EADS# window:** four more faults, all found by proofs.
- **Memory unit:** twelve faults in store order and in the logic that keeps
  self-modifying code exact. Eight are found. The other four remove guards for
  coincidences that no run has produced: a line fetch that would slip into a
  locked sequence or join a data read while a store to that line waits, and a
  store that retires in the few clocks in which its line is accepted or passed on.
- **Locked operands:** four faults in the handling of two lines, all found.
- **Statement coverage:** 3,120 of 3,683 points by the system and lockstep
  programs, a lower bound. The x87, transcendental and pin tests are not counted; most of what is
  missing is x87 decoding and microcode that those tests run.

## Defects found on the way

Post-mortems are in `failure_notes/`:

- [A prefetch line written back over another line's cache way](../../../../failure_notes/2026-12-23-amd-k5-icache-way-reuse.md), found by Doom
- [Every cacheable-type read enabled all eight bytes](../../../../failure_notes/2026-12-23-amd-k5-read-byte-enables.md), found by the picture on the PC board
- [Instructions ran from a line that a retired store was about to change](../../../../failure_notes/2026-12-23-amd-k5-self-modifying-code.md)
- [An interrupt during a misaligned load stopped the processor](../../../../failure_notes/2026-12-23-amd-k5-interrupt-split-load-deadlock.md)
- [A locked operand in two cache lines was not atomic and could stop the processor](../../../../failure_notes/2026-12-23-amd-k5-split-locked-access.md)

- [Unmasked x87 exceptions, FERR# and a user-mode fetch that never ended](../../../../failure_notes/2026-12-24-amd-k5-unmasked-exceptions-and-user-fetch.md),
  found by the protection cases and by x87 programs that unmask exceptions

The bus proof also found that a stale special-cycle request let a write start
while EWBE# was high after a snoop writeback. No program had shown it.

## Limits

- No equivalence with AMD silicon is claimed. The interior follows AMD's
  description; no K5 was available for comparison.
- The proofs are bounded: they start at reset and cover one or two bus cycles.
  Reorder buffer, caches, FPU and microcode are checked by simulation only.
- The fetch unit has one request at a time, so it never overlaps two code reads.
  The bus unit can, and a proof covers it.
- Not tested: SMI#, INIT and IGNNE# going low while the processor waits after an
  x87 error with CR0.NE = 0.
- The simulator that ran Doom was built before the FERR# fix. Doom raised FERR# 0
  times, so the fix cannot change that run.
- The host processor is the x87 oracle, so behaviour in which it differs from a
  K5 would go unnoticed.
- Timing: the eight differences are listed in `tb/test_timing.py`. Model 0 runs at
  the later core's speed.
- Synthesis stops at generic cells: no technology mapping, area or clock rate.
- The [specification](../spec/spec.md#not-modelled) lists what is not modelled.
