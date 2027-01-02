# Failure Notes

Post-mortems for bugs that **escaped verification** — defects that shipped
past lint, simulation, and formal because the checks themselves shared the
buggy assumption, or because no check exercised the failing path.

## When to write one

Write a note whenever a bug is found by anything *other* than the design's
own verification suite: real firmware/software, a third-party tool, an
external reviewer, or production use. Bugs caught by the design's own
testbench before commit do not need a note.

## What belongs in a note

1. What broke, where, and how it was observed (the external oracle).
2. Root cause — including *why the verification suite did not catch it*.
   If the reference model shared the wrong assumption, say so plainly.
3. The fix and what re-verification was run.
4. The prevention plan: which concrete rule, test, or checklist item (in
   this folder and in AGENTS.md) exists now that would have caught it.

Blame-free by design: these notes exist to fix the *process*, and the repo's
author is the same agent in every session — the useful question is never
"who" but "which step let a shared assumption pass as verified".

## Index

- [2026-12-31 - Pentium Pro cache and TLB descriptors](2026-12-31-pentium-pro-cache-descriptors.md)
  The test repeated the RTL constant. Intel's CPUID example exposed a missing TLB descriptor and the wrong L2 size.

- [2026-12-28 - AMD K6: FSETPM raised exception 6, so Doom looped for ever](2026-12-28-amd-k6-fsetpm.md)
  Doom's start-up code runs FSETPM. A rule asked for exception 6 because the data sheet does not list it.
- [2026-12-27 - saturn_486 firmware flushed an uninitialised L2 in write-back mode](2026-12-27-saturn486-l2-flush-writeback.md)
  Random lines reached DRAM. Every check wrote its own data afterwards, so only a BIOS shadowed before the flush showed it.
- [2026-12-27 - x86: locks, snoops and HOLD with a second bus master](2026-12-27-x86-second-bus-master.md)
  Stale 486 cache lines, a Pentium lock that opened, and A, D and B updates that undid another processor's change. The benches moved the arbitration pins but no second master changed memory.
- [2026-12-26 - 82378IB: no MEMCS# for its own DMA cycles](2026-12-26-intel82378ib-memcs-own-cycles.md)
  MEMCS# came from the chip's PCI target state, which ignores its own cycles, so ISA DMA could not have reached memory. Found when the 82424TX's PCI target was written.
- [2026-12-24 - PDP-1 `dzm` stored an unwritten slice register; three undefined shifts ran](2026-12-24-pdp1-instruction-proof-findings.md)
  Simulation starts the Am2901 RAM at zero, which hid a constant that reset never wrote. The first whole-instruction proof found both.
- [2026-12-24 - PDP-8 printer flag set at power-on; SIMH display logger did not compile](2026-12-24-pdp8-printer-flag-and-display-oracle.md)
  D0FC had been skipped for a wrong reason. The display oracle's source was edited but not rebuilt.
- [2026-12-25 - 82378IB: DMA mask registers read zero](2026-12-25-intel82378ib-dma-mask-readback.md)
  The reused 8237A has no mask read-back and the chip set does. No test read ports 0Fh or DEh; comparing with 86Box found it.
- [2026-12-24 - PDP-1 `law i` loaded +N instead of -N](2026-12-24-pdp1-law-indirect-complement.md)
  The LAW handler tested the memory-reference indirect flag, which is forced to 0 for LAW. The tests never used `law i`; comparing Spacewar! with SIMH as it ran found it.
- [2026-12-24 - PDP-1 unused opcodes ran a DECtape step instead of halting](2026-12-24-pdp1-illegal-opcodes-ran-dectape-step.md)
  The dispatch ROM's fixed illegal address had been given to the DECtape handler, and the SIMH trace compare accepted traces of different lengths. The PDP-1 Rust emulator in ai_sw_engineer found it.
- [2026-12-24 - Pentium FPU: instruction pointer of FNOP and FNSTSW AX](2026-12-24-p5-fip-fnop-fnstsw.md)
  FNOP kept the x87 instruction pointer and FNSTSW AX changed it, the reverse of the processor. Unicorn has the same error, and no other check looked at FIP.
- [2026-12-24 - AMD K5: a user program could stop the processor; x87 exceptions were tested only when masked](2026-12-24-amd-k5-unmasked-exceptions-and-user-fetch.md)
- [2026-12-23 - PDP-1 assembler encoded shift counts wrongly](2026-12-23-pdp1asm-shift-count-encoding.md)
  `pdp1asm.py` wrote popcount(n) into the shift field instead of n ones, so multi-step shifts ran one or two steps. RTL and SIMH ran the same image and agreed; a paper-tape round trip checked against frames predicted from the input tape exposed it.
- [2026-12-23 - AMD K5: a locked operand in two cache lines was not atomic and could stop the processor](2026-12-23-amd-k5-split-locked-access.md)
- [2026-12-23 - AMD K5: an interrupt during a misaligned load stopped the processor](2026-12-23-amd-k5-interrupt-split-load-deadlock.md)
- [2026-12-23 - AMD K5: instructions ran from a line that a retired store was about to change](2026-12-23-amd-k5-self-modifying-code.md)
- [2026-12-23 - AMD K5: every cacheable-type read enabled all eight bytes](2026-12-23-amd-k5-read-byte-enables.md)
  Doom's border was drawn wrong through the VGA latches. The program's data
  was right, and no check looked at which bytes BE# named.
- [2026-12-23 - AMD K5: a prefetch line was written back over another line's cache way](2026-12-23-amd-k5-icache-way-reuse.md)
  DOS/4GW took a general protection fault on a plain jump because the
  instruction cache returned another line. The system programs ran from
  uncacheable ROM, so they hardly used that cache.
- [2026-12-23 - 43205: a repeated Force Bad ECC request shut down healthy memory](2026-12-23-intel43205-repeated-force-bad-ecc.md)
  The chip took its own mark for damage. Found when the real 43204 was connected; the modelled BIU had never repeated this request.
- [2026-12-23 - Datapoint 2200: DECK READY followed the manual, not the drawing](2026-12-23-datapoint-2200-tape-ready.md)
  Datapoint's TAPTIM cassette hung after a rewind. The tests repeated a sentence of the manual that the original drawing contradicts.
- [2026-12-23 - Z80: interrupt taken straight after EI when the bus stalls](2026-12-23-z80-ei-delay-stalled-bus.md)
  The EI delay counted clocks, not instructions. Every interrupt test used a bus that was always ready.
- [2026-12-23 - Z80: LDI and LDD flags taken from the bus during the write](2026-12-23-z80-ldi-flags-bus-value.md)
  The benches put memory data on the bus during writes and moved only zeros, which hid it. ZEXALL had not been run.
- [2026-12-23 - Z80 native engine: data sampling, WAIT and refresh address](2026-12-23-z80-native-bus-cycles.md)
  The bench ignored the strobes, never used WAIT and compared only clock totals. The refresh address was wrong in the specification as well.
- [2026-12-23 - Protection: rings, task switches and virtual-8086 mode](2026-12-23-protection-audit.md)
  An external audit found that ring 3 was not confined on the 80486DX pipeline, and eight smaller defects on the 386 core and the Pentium. Booting real operating systems had hidden all of them, because correct software does not violate protection.
- [2026-12-23 - x87 family: special operands, unmasked exceptions and pointers](2026-12-23-x87-intel-table-and-exception-gaps.md)
  An external audit found wrong logarithms of special operands, 8087 unnormal rules, stores that wrote memory after a blocked exception, and no numeric error delivery in the 80486DX pipeline. The host bench had masked every exception and skipped the forms and flags that differed.
- [2026-12-22 - Intel P5 core: architectural defects found by a source audit](2026-12-22-intel-p5-core-audit.md)
  Undefined encodings, interrupt shadows, task-switch faults, signed bit offsets and decimal adjust were wrong. Snoop write-backs could deadlock. The fixtures never generated those forms and the emulator oracle was silent; a directed program derived from Intel's manual now covers them.
- [2026-12-22 - Shared 386/486 core: an interrupt during an x87 store hung the processor](2026-12-22-i386-x87-store-interrupt-deadlock.md)
  Quake 1.06 stopped at an `FSTP` because the core abandoned and restarted the
  instruction after the x87 unit had already popped its stack.
- [2026-12-22 - Am2901: Q sampled the next word's F on RAMQD/RAMQU shifts](2026-12-22-am2901-ramqd-q-shift-race.md)
  The PDP-11's KE11-E MUL got its low word wrong. Q clocked in the same
  evaluation in which the read latches reopened, and a test-fixture hold
  adapter had hidden the race from the Am2901's own suite. Q now has a
  master latch, and a new race test covers it.
- [2026-12-14 - PDP-1: check-status showed "break on" for a request](2026-12-14-pdp1-cks-sequence-break-bit.md)
  CKS bit 6 was enable OR request OR in progress, so a device completion with
  the break system off showed it on; SIMH shows the enable alone. Found by the
  new check-status test, which reads CKS after every completion.
- [2026-12-14 - PDP-8 TC08: units test passed while its last read never ran](2026-12-14-pdp8-tc08-units-test-ran-to-tape-end.md)
  A search for block 2 from rest could never succeed (acceleration passes
  blocks 0-2); RTL and SIMH ran to the tape end alike, so the comparison
  passed. Device tests now require the halt at the program's final HLT.
- [2026-12-14 - PDP-10 KA10: a misdiagnosed SIMH flake and DATAO one count early](2026-12-14-pdp10-device-timing-oracle.md)
  A retry loop absorbed SIMH's late-event catch-up bug and hid a DATAO
  timing fault until the paper tape and LP10 tests exposed both; the oracle
  is now a pinned, patched SIMH build.
- [2026-12-14 - PDP-11: device DONE one instruction early at the end of a wait](2026-12-14-pdp11-device-wait-edge.md)
- [2026-12-14 - PDP-11: regression log truncated by `tee /dev/stderr`](2026-12-14-pdp11-regression-log-truncation.md)
  Adding the LP11 showed polls through a 100-count wait seeing DONE one
  instruction before SIMH; interrupt-driven tests could not see it.
- [2026-12-12 - Intel 80286 ARPL raised #GP(0) on null-index source selector (`src[15:2] == 0`)](2026-12-12-intel80286-arpl-null-source-gp.md)
  Booting IBM OS/2 1.10 (`OS2KRNL` `00B0:7773` executing `MOV DI, 2; ARPL AX, DI`) hit `TRAP 000D` because the RTL modeled the early B-2/B-3 information-sheet `#GP(0)` quirk on `src[15:2] == 0` while `waivers.json` waived the 48 PCE-286 oracle disagreements. Removed the quirk per Intel 210498-005 Appendix B (`ARPL`, p. B-10), dropped the waiver, and added positive `src[15:2] == 0` contract checks.
- [2026-12-12 - PDP-10 KA10: non-existent memory, fetch abort and PI parity flag missing](2026-12-12-pdp10-ka10-nxm-and-parity-flag.md)
  DEC's KA10 diagnostic DAKAH, run for the first time, halted on NXM and
  parity-enable checks; the SIMH oracle ran at full 256K memory, so no check
  reached the non-existent-memory boundary. DEC's 21 diagnostics now run in
  the regression.
- [2026-12-12 - PDP-7: IORS did not report clock enable](2026-12-12-pdp7-iors-clock-enable.md)
  DEC's CONTEST II halted at "CLON did not turn on enable flag"; SIMH defines
  but never sets IORS bit 7, and the RTL had copied SIMH.
- [2026-12-09 - x87 core: FYL2X lost precision for arguments just below 1.0](2026-12-09-x87-fyl2x-near-one-cancellation.md)
  Paranoia's `X^((X+1)/(X-1))` test found a `1.18e-2` error because `FYL2X` normalized `[0.5, 1)` to `[1, 2)` before subtracting `1`, causing 53-bit significand cancellation near `1.0`.

- [2026-12-14 - Am2901 model: F changed in the step Q sampled](2026-12-14-am2901-q-edge-race.md)
  The slice's read latches reopened at Q's edge; worked around in the fixture, the PDP-10 and the PDP-11 until fixed in the model; that `cp_late` fix was later replaced by the master-latch fix of 2026-12-22.

- [2026-12-09 - x87 core: projective infinity comparison raised IE instead of equal](2026-12-09-x87-projective-infinity-compare.md)
  DOS 8087 detection failed because `compare_value()` raised Invalid Operation on projective `±∞ : ±∞` instead of returning `C3=1` (equal) per Intel 121586-001 Table S-27.

- [2026-12-08 - Intel 8259A cascade CAS0-CAS2 driven one clock after INTA falling edge](2026-12-08-intel8259-cascade-cas-timing.md)
  Booting Microsoft OS/2 1.0 on the IBM PC AT 5170 (first slave-PIC IRQ 8 from MC146818) exposed that the master 8259A drove `cas_o`/`cas_oe` from registered `ack_phase != 0`, one clock too late for a co-clocked slave sampling `cas_i == own_id` on the first `inta_n` falling edge; standalone master/slave tests had preset `cas_i` beforehand. Fixed master `CAS` timing per Intel 231468-003 and added a two-chip co-clocked cascade test.

- [2026-12-07 - IBM System/360 and Model 30 defects found by external review](2026-12-07-ibm-system360-fable-review.md)
  External review against A22-6821-7 and component manuals found 48 defects across storage key 0, `SPM`, `SLA`/`SLDA`, interruption priority, `EX` old PSW, `MP`/`CP`/`AP`/`NC`/`OC`/`XC`/`ED`/`TR`, `HDR`/`HER`/`CER`, channel/DMA hangs, Model 30 panel/timer behavior, and host command injection; fixed with a 12,010-case FPU and randomized/exhaustive CPU differential suite (`scripts/run_diff.sh`).

- [2026-12-04 - Am9512 rounding and bus handshake defects found by external review](2026-12-04-amd-am9512-review.md)
  The old arithmetic oracle shared the RTL's missing sticky bit. Directed pin tests now also catch stack corruption during division and a half-clock END pulse.

- [2026-12-04 - Am9513 command, bus and timing defects found by external review](2026-12-04-amd-am9513-review.md)
  External datasheet review exposed an unbuildable draft and incorrect host and timing behavior. The replacement exercises both revisions through the public pins.

- [2026-12-03 - Am9080A: reversed XTHL write order and missing HALT 8Ah status](2026-12-03-am9080-xthl-write-order-and-halt-status.md)
  Source diff against Intel 8080 #355 and check against the 1977 AMD handbook
  caught XTHL writing L before H (handbook 3-62 specifies H to SP+1 then L to
  SP) and HALT driving 02h instead of 8Ah (Table 2-1, p. 2-4/2-7); two-write
  oracle order tolerance and missing halted-status assertions hid both.
- [2026-12-03 - 386: task-return #TS, BS16# read lanes, NMI unmask, TF/REP and LOCK# found by external review](2026-12-03-i386-fable-review-defects.md)
  External review found IRET with NT=1 always faulting with #TS, BS16# read
  lanes shared wrongly between bus unit and bench, NMI staying masked after
  task-return IRET, TF not trapping between REP iterations, and LOCK# missing
  outside INTA; added pin-level DX/SX regression `scripts/run_review.sh`.
- [2026-12-03 - Am9517 / Am9517A review: REV_A status/demand divergence and multi-clock CPU strobes](2026-12-03-amd-am9517-review-rev-a-strobes.md)
  An external review comparing DS79, APP79, DS80, and MAME exposed a spurious
  `REV_A=1` status-bit change, a missing `REV_A=1` demand+autoinitialize DREQ
  edge requirement, and level-sampled CPU strobes that double-wrote/double-toggled
  on multi-clock pulses.
- [2026-12-03 - XC2064: start-up released three configuration clocks early](2026-12-03-xc2064-startup-three-clocks-early.md)
  An external review's pin-level probe showed DONE rising at `LC` (12,045) instead of
  `LC+3` (12,048); spec, RTL, testbench and report all read "two clocks before completion"
  as relative to the length-count match rather than the DONE clock.

- [2026-11-30 - 386SX: coprocessor cycles did not drive A23](2026-11-30-i386sx-coprocessor-a23.md)
  Earlier SX FPU runs forwarded core transactions to the 80387, so the pin
  address was never checked; found when the 80387SX was put on the pins.

- [2026-12-02 - 386DX: write data duplication missing](2026-12-02-i386dx-write-data-duplication.md)
  The bench memory took each byte from its own lane, as a 32-bit device; found
  while modelling a 16-bit device on D15-D0 for the bus-unit formal harness.

- [2026-12-02 - 386: fault after the task-switch commit point reported the old EIP](2026-12-02-i386-task-switch-fault-eip.md)
  No test faulted after the commit point; found by PMCOV, written for the
  regions the first code-coverage run left unreached.

- [2026-11-30 - x87 benches: FRSTOR register check compared pointers](2026-11-30-x87-bench-wide-compare.md)
  `==` on a Verilator `VlWide` port compared array addresses, so the 8087,
  80287 and 80387 FSAVE/FRSTOR register checks could never pass; now byte-wise.

- [2026-11-30 - 80387: status word B bit did not mirror ES](2026-11-30-x87-status-b-bit.md)
  Found by the 386 #MF lockstep test; no earlier stimulus stored a status
  word with ES = 1.

- [2026-11-29 - Am29510 SUB/ADD subtracted product from accumulator](2026-11-29-am29510-subtract-direction.md)
  Cross-check against AMD Publication # 03563B (plus TDC1010/TMC2010 and
  IDT7210L) caught that `SUB/ADD=1` computes `product − accumulator`,
  not `accumulator − product`; the earlier `am29510` suite copied `am29509`
  across spec, RTL, formal properties, and symmetric `--check-table` checks.
- [2026-12-01 - 8080 interrupt CALL operand bytes without INTA status](2026-12-01-intel8080-319-inta-operand-status.md)
  Review of #319: injected operand reads reported 82h, which an 8228 decodes as
  MEMR; the formal property had been widened to accept it. Now 03h (D0 set),
  per the 1975 systems manual p. 5-8, with an 8228-fixture test and mutants.

- [2026-12-01 - 8080 aliases, XTHL order, HALT status found by review](2026-12-01-intel8080-289-aliases-xthl-halt.md)
  Issue #289: alias faults, low-first XTHL writes shared with the oracle, HALT
  status 02h; fixed in #319 with oracle-blind bus-order tests.

- [2026-11-22 - 80286 protected-mode fault rules and CPL found by review](2026-11-22-intel80286-review-284-fault-rules.md)
  Issue #284: #DF through an interrupt gate shut down, CPL came from the CS
  selector so most real-mode loaders could not enter protected mode, and five
  task-switch and call-gate fault rules differed from App. B; programmer
  advice read as a check, uniform fixtures and a waiver hid them.
- [2026-11-22 - 80286 Unicorn replay: PC DOS code outside its coverage](2026-11-22-intel80286-oracle-dos-coverage.md)
  Whole PC DOS 1.00/2.00 sessions on the AT stopped the replay at forms its
  decoder did not list, at LAHF compared with an undefined AF, and at
  self-modifying code Unicorn will not step; all oracle defects, no RTL change.
- [2026-11-22 - 8088 SS0 status pin driven inverted](2026-11-22-intel8088-ss0-inverted.md)
  An external review's T2 pin samples showed SS0 at the opposite level to the
  data sheet in every cycle type and toggling in maximum mode; the RTL, spec,
  bench, scoreboard and formal covers all checked the RTL's own formula.
- [2026-11-21 - 8086 review: prefetch in interrupt entry, NMI at reset, shadows in REP](2026-11-21-intel8086-review-interrupt-edges.md)
  An external review's pin-level probes found CODE prefetch during interrupt
  entry with a partly empty queue, a spurious NMI from a line held high
  through reset, and STI/MOV SS shadows that did not hold inside a REP
  string; each rule had only been tested in its easiest state.
- [2026-11-16 - IBM EGA dropped attribute-controller writes to port 3C1](2026-11-16-ibm-ega-attribute-3c1.md)
  The real EGA BIOS on the AT failed its POST dot test: its OUT_DX helper writes
  index/data to 3C0/3C1, the decode accepted only 3C0, and the BIOS replay had
  skipped the self-test paths that use the helper.
- [2026-11-12 - 80286 defects found by the PCE-286 oracle](2026-11-12-intel80286-pce-oracle-defects.md)
  An emulator comparison found a wrong handler SP after incoming-task faults,
  a task-gate fault class, a non-restartable PUSHA and two untested rules.
- [2026-11-09 - 80286 protected transfers: five rules found by review](2026-11-09-intel80286-review-protected-transfers.md)
  A source read-through found a far CALL #GP/#NP mix-up, SP=0000 frames
  rejected on a full stack, LOCK ignoring IOPL, a wrong outer-RETF fault class
  and faults on reserved descriptor fields; uniform fixtures hid all five.
- [2026-11-04 - 80286 JMP through a call gate raised #GP instead of transferring](2026-11-04-intel80286-call-gate-jmp-rejected.md)
  An audit against Intel App. B B-54 found every call-gate JMP faulting, with a
  latent privilege-escalating CS-load path behind it; no test covered gate JMPs.

- [2026-11-03 - 80286 task-switch DS/ES load inherited a stale ModRM stack check](2026-11-03-intel80286-task-switch-stale-modrm-stack-check.md)
  RTL review found that the segment-load stack rules followed ModRM bits, so a
  task gate after `MOV SS` rejected a legal read-only incoming DS/ES; tests
  only used writable incoming data segments.

- [2026-11-02 - 80286 NMI shutdown recovery through a task gate](2026-11-02-intel80286-task-gate-nmi-shutdown-recovery.md)
  K-induction exposed that a task-gate NMI handler never cleared shutdown
  recovery, so the next ordinary fault re-entered shutdown; tests only used
  an interrupt gate and were not in the default regression list.

- [2026-11-01 - 80286 review: 82288 MRDC#, missing EXT, reset-time NMI](2026-11-01-intel80286-review-bus-strobes-ext.md)
  An external code review found MRDC# asserted on I/O reads, error codes
  without EXT, a spurious NMI after reset, an X power-up RESET and a silent
  bus protocol error; positive-only and RTL-derived checks had passed them.

- [2026-10-29 — 80286 incoming-task fault context and hidden segment caches](2026-10-29-intel80286-task-fault-context.md)
  Intel's task-switch note exposed a handler stack using the outgoing SS cache
  and an invalid incoming DS using the outgoing DS cache after a task fault.

- [2026-10-28 — 80286 task-gate fields and task-switch fault oracle](2026-10-28-intel80286-task-gate-contract.md)
  A Playwright visual review of Intel's 286 manual caught a shared test/RTL
  assumption: task-gate offsets are ignored, and an incoming busy TSS faults
  with #GP(selector), not #TS.

- [2026-10-25 — 80286 INS protection-fault register state](2026-10-25-intel80286-ins-fault-state.md)
  Intel's original restartability notes exposed shared preservation assumptions
  in INS and later MOVS/STOS/OUTS fault paths; native handlers repair indices/count.
- [2026-10-25 — Icarus VPI helper](2026-10-25-icarus-vpi-helper.md)
  A real C/C++ VPI compilation exposed malformed distro helper flags that version/header-only image checks missed.

- [2026-10-21 — 4059 asynchronous latch release](2026-10-21-ttl4059-asynchronous-latch-release.md)
  Stopped-clock source review exposed LE release incorrectly sampled only on CP edges.

- [2026-10-20 — extended TTL reference assumptions](2026-10-20-ttl-extended-reference-assumptions.md)
  Manufacturer review exposed shared counter-edge, ROM and collector-release assumptions above 74299.

- [2026-10-20 — inherited TTL oracle assumptions](2026-10-20-ttl-inherited-oracles.md)
  Manufacturer tables exposed shared strobe/edge assumptions and writable ROM models during library integration.

- [2026-10-23 — Space Invaders VRAM bit order](2026-10-23-spaceinvaders-vram-bit-order.md)
  The repository owner reviewing the running panel exposed MSB-first glyph
  rendering (the hardware shifts bytes LSB-first) and an attract-loop
  watchdog window tighter than the ROM's TwoSecDelay; byte-level gates
  could not see either.
- [2026-10-20 — MOS 6526 serial shifter preload](2026-10-20-mos6526-serial-shifter-preload.md)
  Original SDR-load software and independent reference behavior exposed
  lost pre-underflow bytes, a delayed CNT tail and latch-zero clocking.

- [2026-10-20 — MOS 6526 serial completion timing](2026-10-20-mos6526-serial-completion-timing.md)
  Original hardware-table software exposed a late transmit request and a
  consumed completion retained into the following transfer.

- [2026-10-20 — MOS 6526 loss detector phase coverage](2026-10-20-mos6526-loss-detector-phase-coverage.md)
  The original Transactor detector required a witnessed read/underflow
  overlap; zero error stars in the fixed-raster fixture were inconclusive.

- [2026-10-20 — MOS 6526 current-cycle counter, ICR and CPU interrupt visibility](2026-10-20-mos6526-current-cycle-reads.md)
  Original KERNAL-backed Lorenz timer/NMI programs exposed stale counter/ICR
  reads and an extra cycle of CPU-observed interrupt latency.

- [2026-10-19 — MOS 6526 timer-selected port read phase](2026-10-19-mos6526-timer-port-read-phase.md)
  Unchanged Lorenz CIA software exposed a delayed GPIO sample incorrectly
  used for the internal timer-selected PB6/PB7 read mux.

- [2026-10-18 — Model 30 MCGA mode 6](2026-10-18-model30-mcga-mode6.md)
  Original BASICA exposed high-resolution-only graphics decoded as text.

- [2026-10-18 — 8259A withdrawn request](2026-10-18-intel8259-withdrawn-request.md)
  Original FDISK warm restart exposed an edge/request-latch interpretation
  shared by RTL and reference model.
- [2026-10-18 — Model 30 floppy identification](2026-10-18-model30-floppy-identification.md)
  Original FORMAT exposed a 720K drive reported as high density.

- [2026-10-16 — XT fixed-disk sector-buffer diagnostic](2026-10-16-xt-fixed-disk-sector-buffer.md)
  Original IBM adapter ROM exposed missing SRAM commands through POST error
  1701; initial direct DMA tests had covered only disk media.

- [2026-10-15 — Model 30 planar integration](2026-10-15-model30-planar-integration.md)
  Original POST exposed CPU/DMA clock crossing and omitted floppy/serial
  gate-array behavior that standalone chip tests could not cover.

- [2026-10-15 — PIT Mode 0 count rewrite](2026-10-15-pit-mode0-rearm.md)
  Original Model 30 POST exposed terminal OUT remaining high across a count
  rewrite, preventing the second timer interrupt.
- [2026-10-14 — intel_8237 programming while waiting for bus grant](2026-10-14-intel8237-pending-grant-programming.md)
  Original IBM BIOS format exposed mode writes lost when refresh raised HRQ
  before the CPU completed its current I/O cycle.

- [2026-10-14 — intel_8272 format final-ID terminal count](2026-10-14-intel8272-format-terminal-count.md)
  A real CPU/DMA board test found a normal format result with the final sector
  omitted when TC accompanied its last ID byte.

- [2026-10-14 — intel_8272 READY events and original IBM PC BIOS](2026-10-14-intel8272-ibmpc-ready-events.md)
  BIOS reset exposed overly broad command rejection and separate startup
  polling IRQs hidden by the standalone startup helper.

- [2026-10-11 — intel_8086 native bus and prefetch cancellation](2026-10-11-intel8086-native-bus-audit.md)
  Datasheet audit exposed arbitration and INTA/wait/T4 pin gaps after instruction
  checks passed; a new formal monitor exposed repeated-redirect tag wrap.

- [2026-10-13 — mos_6502 D1 opcode remap](2026-10-13-mos6502-d1-cmp-zpy.md)
  The oracle and the RTL were "corrected" together to run opcode D1 as SBC
  (zp),Y; the directed replay passed on shared wrong semantics until Klaus's
  functional test executed a genuine CMP (zp),Y.

- [2026-09-27 - Busicom manual, decimal carry and board integration](2026-09-27-busicom-manual-regression.md)
  Manual replay and independent MAME semantics exposed TCS/DAA errors shared by
  the CPU models, plus incomplete keyboard polarity and printer index integration.

- [2026-09-02 — intel_4004 FIN program-counter advance](2026-09-02-intel4004-fin-pc-advance.md)
  Escaped per-instruction sim + formal because the ISS and the formal
  golden model shared the RTL's wrong FIN PC rule. Caught by running the
  original BUSICOM 141-PF firmware.
- [2026-09-27 — busicom_141pf keyboard 4003 data polarity](2026-09-27-busicom-kbd-4003-polarity.md)
  Escaped board bring-up because the tests drove keys_mask directly and
  never exercised the serial shift path. Caught by Kintli's annotated
  firmware source (user-supplied): the `~` on the keyboard 4003 data
  input inverted the firmware's active-low column scan.

- [2026-10-03 — Apple II copper topology and floating data bus](2026-10-03-apple-ii-copper-floating-bus.md)
  An independent copper layout exposed a shorted soft-5 branch and missing
  unused-output ground; a historical circuit/software description exposed
  missing passive data-bus charge retention.

- [2026-10-18 — Apple II reference startup initialization](2026-10-18-apple-ii-reference-initialization.md)
  AddressSanitizer exposed an uninitialized group count in the pinned external solver; the build derives an allocation-only fix while retaining original source hashes.

- [2026-10-19 — Apple IIe ROM extension and read-side video switches](2026-10-19-apple-iie-rom-switches.md)
  Original firmware exposed shared MMU/IOU reference assumptions about C800 ROM and R/W video switches.

- [2026-10-19 — Apple IIe coverage-sensitive simulation](2026-10-19-apple-iie-xezim-coverage.md)
  Board RAM readback changes under xezim coverage instrumentation; strict functional tests remain and Verilator supplies coverage.

- [74HC4060 oscillator-output pin swap](2026-10-21-ttl4060-oscillator-output-pin-swap.md): complementary pin branches were reversed; caught before publication.
