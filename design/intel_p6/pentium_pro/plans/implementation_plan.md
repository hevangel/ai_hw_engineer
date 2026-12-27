# Implementation plan: Pentium Pro

Issue: [#422](https://github.com/hevangel/ai_hw_engineer/issues/422), family
[#393](https://github.com/hevangel/ai_hw_engineer/issues/393).
Branch `design/intel-p6-pentium-pro`.

## Design rule

The P6 was much faster than its contemporaries because of specific choices:
a deep pipeline fed by good branch prediction, a large window (40 entries,
one pool of 20 waiting micro-ops), few micro-ops per instruction, loads that
pass stores, caches that keep working during misses and a fast private L2.
The RTL implements those choices and not a similar machine:

- **Nothing of the structure of `design/amd_k5` is used.** It is only a functional reference: what an instruction,
  gate or task switch has to do.
- **Micro-op flows follow Intel's counts** (OPT appendix C), for common instructions exactly. The microcode is written new for them.
- **Every feature must pay.** Its test measures clocks with the feature on
  and off. A feature without the gain that the sources describe is a defect.
- x87 arithmetic (align, add, multiply, round, divide, transcendentals) and the local APIC start from
  `design/intel_pentium/p5`, Intel's own previous design, with P6 latencies and registers.

## Steps

Each ends with its own test and a commit. Done: 1, 2 (without the formal proofs), the integer part of 3, 4
(the data cache is part of `p6_mob`), 5 for the integer instructions, and of 6 paging, the delivery of exceptions and interrupts, and the segment registers with the checks of data accesses.

1. `p6_bpu`: BTB, histories, return stack. Test against a C++ model written from FOG 3.3.
2. `p6_rat`, `p6_rob`, `p6_rs`: random micro-op streams against a sequential model; formal proofs.
3. `p6_exec`: ports 0 and 1, then the x87 unit with the P6 latencies.
4. `p6_mob` with the data cache: random loads and stores against a sequential memory; snoops.
5. `p6_fetch`, `p6_len`, `p6_predec`, `p6_xlat`, `p6_urom`, `p6_fill`, `p6_decode` (decoders and microcode) and `p6_front`, `p6_core`. The core runs user-level code in lockstep with Unicorn. Twelve stages, as in the specification.
6. `p6_mmu`: TLBs, page walks, PAE, MTRRs. System programs and the protection cases.
7. `p6_l2`, `p6_bus`: L2 and the external bus with phases, snoops and deferred replies.
8. APIC, machine check, performance counters.
9. Speed: clocks for each row of the feature table, on and off, and against the P5 and K5.
10. Historical software, synthesis, report.
