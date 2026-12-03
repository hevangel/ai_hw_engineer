# Intel 8088 final report

## What was built

`design/intel_8086_8088/intel_8088` implements the Intel 8088 (introduced June 1, 1979) as a standalone chip member: `intel_8088_biu` (the four-byte byte-fetch bus interface unit with the 8088's native digital pins) and `intel_8088_chip` (the shared 8086 execution unit from `../../intel_8086/src/` plus the BIU). The execution-unit RTL is referenced by path and not duplicated; its specification, encoding ledger and verification evidence are owned by the [8086 member](../../intel_8086/report/final_report.md).

8088-specific behavior implemented and verified:

- Four-byte prefetch queue, refilled one byte per cycle whenever at least one byte is free (the documented 8088 rule; the 8086 waits for two free bytes).
- Byte-only bus cycles: every 16-bit EU transaction is two ascending byte cycles completing as one transfer; odd words arrive as two lane transactions guarded by the EU's ownership inhibit.
- Pin 34 = SS0 (the S0 level in minimum mode, always high in maximum mode), no BHE; IO/M polarity reversed relative to the 8086; A8–A15 non-multiplexed and valid for the whole cycle.
- Two-cycle INTA sequence preserved (the EU's whole-word dummy acknowledge is not split); READY waits, halt status, QS encoding, LOCK, HOLD/HLDA and RQ/GT0/1 arbitration as in the 8086 member, with the word-transfer atomicity guard (assumption A6).

## Verification results

All commands ran from the repository root inside the `ai-hw-engineer` tool image (originally Verilator 5.052, SBY 0.69, Yosys 0.69, xezim 0.11.3, UVM 1800.2-2017; rerun on 2026-11-22 with `hevangel/ai-hw-engineer:latest`, Verilator 5.054 and Yosys 0.71). Exact command: `sh design/intel_8086_8088/intel_8088/scripts/run_all.sh`, whose steps were also run individually during development.

| Gate | Command | Result |
|---|---|---|
| Strict lint | `verilator --lint-only -Wall --top-module intel_8088_chip` over the explicit 8088+EU source list | PASS, no warnings |
| Formal | `sby -f` `formal/intel_8088_biu.sby` tasks bmc (depth 32), prove (abc pdr), cover (depth 40) | PASS on all three tasks; every cover reached (wait states, full queue, pop-during-fill, ownership hold/release, both RQ/GT grants, redirect-during-fetch discard, word second cycle, data-sheet IO/M-DT/R-SS0 decode for memory read and write, I/O cycle); assertions check that decode as literal data-sheet values in T1/T2 and while idle |
| Simulation | `scripts/run_sim.sh` (xezim UVM, chip pins) | **TEST PASSED: 11 UVM 8088 control/boundary scenarios; 0 failures**; UVM_ERROR/FATAL counts 0; coverage gate fully reached (waits, writes, code fetches, I/O completes, full queue, QS flush, HLDA, fault, reset) |
| Original software | `scripts/run_software.sh` | `PASS: Intel 1979 figure 2-63 startup through the native minimum/maximum-mode 8088 byte bus, exact instruction boundaries` (two PASS lines); `PASS: unchanged Microsoft MS-DOS 1.25 DEBUG.COM, 22100 RTL instructions, 1239 external DOS calls; register/edit/disassemble/single-step/quit` (two PASS lines, one per bus mode) |
| Directed native tests | `scripts/run_native.sh` | `PASS: 30 native minimum/maximum-mode byte-bus, prefetch, arbitration and reset scenarios` — per-cycle pin invariants (ALE, direction, RD/WR/DEN/INTA, IO/M polarity, the data sheet's IO/M-DT/R-SS0 table in T2 and while idle, pin 34 high in maximum mode, single HALT indication, A8–A15 stability, status-active window, HLDA float, four-byte queue bound) hold in both modes |
| Independent oracle | `scripts/run_native.sh` after `scripts/prepare_vectors.py` | **`PASS: 639000 physical-chip vectors, exact state/memory/next instruction` in minimum mode and again in maximum mode** (2,000 per corpus file). The full corpus, 3,007,000 vectors (`I8088_VECTORS_PER_FILE=0 sh scripts/run_native.sh`), also passed in both modes on 2026-11-22; vectors pinned to SingleStepTests/8088 tree `aea84484abc79d09639d855b7b0ab32bc9e4dbeb`, captured on a physical AMD D8088 (NMOS, 1982) in maximum mode with no wait states |
| Oracle negative controls | `scripts/check_oracle.py` | `PASS: oracle negative controls reject incorrect next IP and extra writes` |
| Synthesis | `scripts/run_synth.sh` (Yosys generic structural, `check -assert`) | PASS for `intel_8088_biu` (1457 cells after the review #288 fixes, 0 problems) and `intel_8088_chip` (glue over the EU and BIU submodules); not a timing claim |

Every architectural comparison in the vector run asserts exact post-instruction registers (with the oracle's undefined-flag masks), exact memory contents, the ordered byte-write sequence against the physical bus trace and the exact next executed instruction (`next_nop`), satisfying the exact-PC rule for instruction tests.

### Vector selection bounds

The corpus provides about 10,000 tests per opcode. Selection is deterministic: the first 2,000 accepted tests per pinned corpus file, giving **639,000 vectors**. `I8088_VECTORS_PER_FILE=0` selects every test, 3,007,000 vectors. Since the review #286/#288 fixes, the shared execution unit runs the aliases, undocumented forms and captured undefined 8F/C6/C7 forms as on silicon. Their captures are accepted, and both selections report no exclusions. Earlier reports quoted 350,267 exclusions for the 20-per-file selection. That figure depended on how far each file was read before the cap was reached; it was not a property of the corpus. No vector was excluded for queue length. The runner seeds each test with its captured initial queue (at most four bytes, matching the 8088) and serves code fetches beyond the instruction as 90h per the corpus convention. Port reads return FFh, the captured harness value.

## Corrections and findings during development

- The EU's first interrupt-acknowledge transaction is a whole-word request; splitting it would produce three physical INTA cycles. The BIU keeps every INTA transaction a single bus cycle because the physical 8088 INTA sequence is exactly two cycles; the directed test counts exactly two acknowledgements.
- The BIU extends the 8086 member's odd-word ownership guard to every aligned word's two byte cycles (assumption A6); a directed test verifies no grant lands between them.
- SS0 was originally driven inverted, as the active-low mirror of status bit 0, and IO/M and DT/R held stale values while the bus was idle. Review #288 found both. SS0 now carries the S0 level, the idle pins give the data sheet's PASSIVE/HALT decode, and pin 34 is high in maximum mode (assumption A7). The bench, scoreboard and formal properties check the data sheet table as literal values. See the [post-mortem](../../../../failure_notes/2026-11-22-intel8088-ss0-inverted.md).
- Review #288 fixes (2026-11-22): together with the shared execution-unit fixes from review #286, the complete `run_all.sh` passed on the branch with `hevangel/ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.71), with the results in the table above.

## Limits

- No claim of exhaustive silicon equivalence: finite vector subsets, bounded formal depth and directed scenarios only.
- No instruction-cycle-count, prefetch-timing or electrical claim: EU overlap, queue-refill latency (including the physical two-cycle resume after a full-queue read) and arbitration timing are not modeled; the contracts are state, queue contents and bus transactions.
- Analog behavior, package timing, the 4.77 MHz PC environment and DRAM refresh interactions are out of scope.
- `fault_o` is a diagnostic for undefined encodings, not an 8088 architectural exception.
- The vector corpus was captured in maximum mode; minimum-mode vector runs exercise the same architecture through the minimum pin set with the runner's own wait-state patterns.

## Reproduction

```sh
sh design/intel_8086_8088/intel_8088/scripts/run_all.sh
```

First-run downloads land in ignored `work/` (pinned, integrity-checked): the SingleStepTests/8088 corpus tree and Microsoft MS-DOS 1.25 DEBUG.COM (SHA-256 `217b59ff…`). See [tb/software/README.md](../tb/software/README.md) for the software regressions and [the specification](../spec/spec.md) for the assumption ledger.

## Back-to-back bus cycles (issue 320) results

Native BIU T1 spacing for continuous no-wait CODE fetch: before 5 clocks, after 4 clocks (minimum and maximum mode, measured on pins by the independent checker in `tb/tb_native.cpp`). Baseline before: git a389155 (commit `60a559e` added the checker at spacing 5; `cec0504` made the RTL change).

Regression run on the final tree (OSS CAD Suite: Verilator 5.055, Yosys, SymbiYosys; logs under `/projects/sandbox/logs/f4` in the sandbox, not committed):

| Step | 8086 | 8088 |
|---|---|---|
| strict `verilator --lint-only -Wall` | pass | pass |
| formal bmc, prove, cover (new ownership, scoreboard, legal-IDLE, grant-boundary asserts and covers, all reached) | pass | pass |
| BIU requester sweep (`run_biu_tb.sh`, 16 seeds, parallel) | pass | pass |
| mutation controls (7 mutants, `report/mutation_report.md`) | all killed | all killed |
| vectors (8086 direct EU, 646,000 selected) / native min and max (default corpus) | pass | pass (639,000 per mode) |
| DEBUG.COM software | pass | pass |
| Yosys synthesis | pass | pass |
| UVM (xezim) | not run, tool unavailable | not run |

The mutation report must be generated by one `run_mutations.sh both` call; two concurrent per-chip calls share a scratch directory and overwrite the report.

Benchmark (BIU-level request profiles, not instruction-accurate): `intel_8086/report/biu_benchmark.md`. Example, NOP stream: 8086 bus cycles 40000 to 50000 and idle bubble clocks 39999 to 0 over 200000 clocks; 8088 40000 to 50000 and 39999 to 0. This is bus-limited prefetch throughput, not CPU speed, and no overall 25 percent speedup is claimed.

System consumers: only `system/ibm_ps2_model30/src/ibm_ps2_model30.sv:125` instantiates a native BIU (`intel_8086_chip`). PS/2 Model 30 bus formal (fixed disk, bus bridge) passed. Its simulator build needs `lz4.h` for FST tracing, which this sandbox lacks. With a local lz4 shim the traced build passed strict lint, but the built simulator segfaults at startup in `--board-tests` on the pre-change base commit a389155 as well, so the system board, disk and software tests could not be used as a regression gate here (environment, not caused by this change). The IBM PC 5150 and XT 5160 use the `intel_8086` EU with their own adapters, not these BIUs; their scripts were not rerun.

Remaining gaps: shared EU scheduler and instruction cycle counts, queue-resume timing (A8), EU-to-EU back-to-back (one IDLE clock because the EU cannot present its next operand early), full 8088 3,007,000-vector corpus, physical bus-trace temporal differential, HALT, LOCK and RQ/GT randomized sweeps (covered by directed native tests and formal), and electrical behavior.

## EU request handshake (issue 322) results

Lookahead handshake between the shared EU and both BIUs. Pin-measured T1 spacing for odd-word halves, odd-port IN/OUT and the 8088 INTA pair: before 7 clocks (git 83d8dea), after 4. The 8086 INTA pair keeps the two idle clocks of the 1979 Family User's Manual (AP-67, figure 3E2), 6 clocks between T1s. PR 324 review item 6 extends the lookahead to every independent intra-instruction pair (XCHG, LDS/LES, far and indirect CALL, RET far, IRET, interrupt entry, CMPS, REP MOVS/STOS/LODS element boundaries); each starts 4 clocks after the previous T1 plus waits. DEBUG.COM direct EU->EU pairs on the 8086 rise from 116 to 15452 of 18966, and from 324929 to 809009 of 1147131 in the vector corpus. Whole instruction streams are in `intel_8086/report/biu_benchmark.md` (native section); data-dependent and cross-instruction pairs are unchanged and no universal speedup is claimed. The EU BMC was rerun at depth 16 (PASS) and cover (PASS); the depth-24 BMC and PDR prove do not finish within the 30-minute sandbox limit, also on the unmodified base.

| Step | 8086 | 8088 |
|---|---|---|
| strict lint | pass | pass |
| formal bmc, prove, cover | pass | pass |
| BIU requester sweep (16 seeds, with lock/inhibit/suspend/halted and offers) | pass | pass |
| mutation controls (12 mutants, five new `chain_*`) | all killed | all killed |
| native directed tests (new EU->EU spacing, effect counts) | pass | pass |
| vectors (646,000 / 639,000 per mode) | pass | pass |
| DEBUG.COM | pass | pass |
| Yosys synthesis | pass | pass |
| UVM (xezim), PS/2 Model 30 simulator | not run | not run |

## PR 324 review fixes: final results

Fixes: (1) vacuous BIU assertion removed; (2) 8086 INTA two-idle-clock gap (AP-67, figure 3E2; 6 clocks between INTA T1s, 8088 stays 4); (3) simulation of chained requests in the HOLD and RQ/GT window; (4) joint EU + BIU formal (`formal/intel_8088_joint.sby`); (5) BIU sweep EU model withdraws, changes, drops and delays offers; (6) lookahead for every independent intra-instruction EU pair.

| Gate | Result |
|---|---|
| strict lint | pass |
| formal: BIU and ALU bmc, prove, cover; EU cover | pass |
| formal: EU bmc at depth 16 | pass (depth 24 bmc and PDR prove do not finish in 30 minutes, also on the unmodified base) |
| formal: joint EU + BIU | superseded: the on-disk logs did not back the earlier "10 tasks pass" claim; see the v1 follow-up below for the 16 tasks run on the final tree |
| BIU requester sweep (224 runs) | pass |
| mutations | all killed (12 mutants plus baseline; chain_ignore_window and chain_stale_intack killed by the BIU simulation) |
| vectors (639,000 per mode, direct, min, max) | pass |
| DEBUG.COM, startup figure 2-63 | pass |
| Yosys synthesis | pass |
| benchmark (`run_benchmark.sh`) | regenerated, `intel_8086/report/biu_benchmark.md` |
| UVM (xezim), PS/2 Model 30 simulator | not run, unavailable (simulator segfaults at startup on the base too) |

Limits: the joint formal is bounded (no unbounded proof of the full EU), the chained-request kinds without a joint program (for example CALL/RET, string ops) rely on the directed native tests, the sweep and the EU formal.

## PR 324 review v1 follow-up: results on the final tree

Review `.agents/tasks/task-eu-handshake/2026-12-01-120000-review.md` (v1) found five issues. Changes: three joint programs (REP STOSB with INTR, LES, CALL near [m]); an offer-history assertion in the joint harness (every re-offer in one transfer equals the first offer); a directed native test of the REP element interrupt timing (8086 member spec assumption A11); the A11 timing noted in the offered-pairs list of the spec; `JOINT_ONLY=1` in `scripts/run_formal.sh`. The EU and BIU RTL did not change.

Joint EU + BIU formal, `formal/intel_8088_joint.sby`, each task run with `JOINT_ONLY=1 JOINT_TASKS=<task> sh scripts/run_formal.sh` against the final harness and RTL (sources in every `work/formal/intel_8088_joint_<task>/src/` match the committed files; logs in `work/formal/intel_8088_joint_<task>.log`, all ending `DONE (PASS, rc=0)`). Times are wall clock with 2 to 8 tasks sharing 8 vCPUs.

| Program | Code | BMC (abc bmc3) | Cover (smtbmc boolector) |
|---|---|---|---|
| word_read | MOV AX,[200h] | PASS, depth 36, 15 min | PASS, depth 36, 5 min |
| odd_write | MOV [301h],AX | PASS, depth 36, 15 min | PASS, depth 36, 5 min |
| xchg | XCHG [201h],AX | PASS, depth 36, 14 min | PASS, depth 36, 14 min |
| io | OUT 21h,AX | PASS, depth 36, 19 min | PASS, depth 36, 4 min |
| inta | STI; HLT, INTR free | PASS, depth 44, 24 min | PASS, depth 46, 8 min |
| rep_stos | STI; MOV CL,2; REP STOSB, INTR free | PASS, depth 40, 28 min | PASS, depth 44 (GUIDE), 4 min |
| les | LES AX,[200h] | PASS, depth 36, 13 min | PASS, depth 46, 26 min |
| call_m | CALL [200h] | PASS, depth 36, 15 min | PASS, depth 36, 19 min |

GUIDE: the REP STOSB cover task assumes READY high, no HOLD or RQ/GT and minimum mode; the unconstrained cover did not reach the second element within 30 minutes. The BMC task for the same program is unconstrained. The REP cover reaches the hand-over, the completion of the chained element, an offer withdrawn while INTR is high and the offer returning after INTR drops; the offer-history assertion holds in the BMC task. The 8088 INTA BMC depth is 44, not 46: depth 46 needs more than the 30-minute session limit. With READY high the first vector word read completes at step 41.

| Gate | Result |
|---|---|
| native directed tests (`scripts/run_native.sh`), including the new A11 REP STOSW INTR sweep | pass, 42 scenarios; INTR at the element T4 is taken at that boundary, INTR first high on the next clock is taken one element later, at most one element after INTR |
| vectors through the native chip (639,000 per mode, min and max) | pass |
| BIU sweep, mutations, synthesis, lint | not rerun: the RTL is unchanged since the results above |

Limits: the joint formal is bounded, with no unbounded proof of the full EU. RET far, IRET, interrupt-entry pushes, CALL FAR, CMPS and MOVS/LODS have no joint program and rely on the directed native tests, the vector corpora and the EU formal. The 8086 two-idle-clock INTA gap and the REP interrupt timing (8086 member spec A10 and A11) are assumptions; the testbenches check the implemented numbers and are not evidence for them against silicon.
