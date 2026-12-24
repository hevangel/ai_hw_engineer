# Implementation plan: Pentium Pro

Issue: [#422](https://github.com/hevangel/ai_hw_engineer/issues/422), family
[#393](https://github.com/hevangel/ai_hw_engineer/issues/393).
Branch `design/intel-p6-pentium-pro`.

## What is new and what is taken over

The features that define the P6 are written new: predictor, 4-1-1 decoder,
alias table, reorder buffer, reservation station, memory order buffer,
non-blocking caches, L2 and split-transaction bus.

Three parts come from verified designs in this repository, copied and adapted so that the folder stands alone:

| Part | From | Change |
|---|---|---|
| Microcode assembler and programs for segmentation, gates, tasks, SMM | `design/amd_k5` | Three micro-ops per clock, new instructions, PAE and Intel's MSRs |
| x87 arithmetic (align, add, multiply, round, divide, transcendentals) | `design/intel_pentium/p5` | One 80-bit result per micro-op, P6 latencies |
| Local APIC | `design/intel_pentium/p5` | APICBASE, P6 registers |

## Steps

Each ends with its own test and a commit.

1. `p6_bpu`: BTB, histories, return stack. Test against a C++ model written from FOG 3.3.
2. `p6_rat`, `p6_rob`, `p6_rs`: random micro-op streams against a sequential model; formal proofs.
3. `p6_exec`: ports 0 and 1, then the x87 unit with the P6 latencies.
4. `p6_mob`, `p6_dcache`: random loads and stores against a sequential memory; snoops.
5. `p6_fetch`, `p6_decode`, microcode sequencer. The core runs user-level code in lockstep with Unicorn.
6. `p6_mmu`: TLBs, page walks, PAE, MTRRs. System programs and the protection cases.
7. `p6_l2`, `p6_bus`: L2 and the external bus with phases, snoops and deferred replies.
8. APIC, machine check, performance counters.
9. Speed: clocks for each row of the feature table, on and off, and against the P5 and K5.
10. Historical software, synthesis, report.
