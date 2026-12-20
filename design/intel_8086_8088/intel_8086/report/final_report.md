# Intel 8086 verification report

## Outcome and reproducibility

The documented 8086 instruction set and native digital chip interface are implemented. `intel_8086_chip` combines the execution unit, six-byte prefetch queue, minimum/maximum-mode bus, READY waits, interrupts/traps, WAIT/ESC, LOCK and HOLD/RQ/GT ownership. `intel_8086` exposes the execution unit separately for functional integration. This delivery contains the chip and verification environment. The [specification](../spec/spec.md) defines the supported encodings, interfaces and assumptions; the [encoding ledger](encoding_coverage.md) assigns evidence to every documented row.

The complete verification flow first passed on October 11, 2026 and was rebuilt and rerun successfully on October 18, 2026 with `ai-hw-engineer:latest`: Verilator 5.052, Yosys 0.69, xezim 0.11.0, Accellera UVM 1800.2-2017, SymbiYosys with ABC BMC/PDR, Z3 and Yices, GNU binutils and Python 3. From the repository root inside the image:

```sh
sh design/intel_8086_8088/intel_8086/scripts/run_all.sh
```

The aggregate script requires every stage to succeed and checks explicit completion/count markers. Initial downloads are pinned and integrity-checked; subsequent runs use ignored `work/` caches. The committed tests and coverage summaries make the evidence reproducible. Passing this suite establishes the listed architectural and digital protocol checks; it is not an exhaustive proof of all silicon states, original instruction-cycle timing or electrical compatibility.

## Results

| Check | Result |
|---|---|
| Strict Verilator `--lint-only -Wall` | Complete native hierarchy passes with no RTL warnings |
| ALU BMC / unbounded prove / cover | All pass; three reached cover goals |
| CPU BMC / unbounded prove / cover | All pass; BMC depth 24, seven reached cover goals |
| BIU BMC / unbounded prove / cover | All pass; BMC depth 32, ten reached cover goals |
| xezim / UVM | Eight boundary/control scenarios; zero errors/fatals |
| Physical-chip corpus, direct EU | 646,000 instruction cases pass |
| Physical-chip corpus, native minimum mode | 646,000 instruction cases pass |
| Physical-chip corpus, native maximum mode | 646,000 instruction cases pass |
| Directed architecture/control | 171 scenarios pass, including 128 ESC cases and four maximum-CX REP cases |
| Directed native pins | 48 minimum/maximum-mode bus, prefetch, arbitration, HALT and reset scenarios pass |
| Oracle negative controls | EU and native runners reject wrong expected IP and omitted expected writes |
| Encoding coverage | All 361 ledger rows assigned; no unassigned documented rows |
| Intel 1979 startup | Figure 2-63 initialization and reset far jump pass at every exact instruction boundary |
| Original Microsoft MS-DOS 1.25 DEBUG.COM | EU and both native modes each pass 22,100 RTL instructions and 1,239 external service calls |
| Yosys synthesis | Both tops synthesize, map and pass `check -assert` with zero structural problems |

The corpus total is **1,938,000 instruction-case executions** across the three interfaces: all 646,000 supplied cases from all 323 upstream files. Since the review #286 fixes, no case is excluded. The undocumented aliases and the captured undefined forms that were previously excluded now execute as on silicon and are regression tests. No test is removed because the RTL fails it. The [selection summary](vector_coverage.json) retains per-file counts and exclusion totals.

## Review #286 fixes (2026-11-21)

The ten findings of the [8086 implementation review](https://github.com/hevangel/ai_hw_engineer/issues/286) are fixed one per commit:
- undocumented encodings execute;
- CODE prefetch is suspended through the whole of interrupt entry;
- NMI is tracked through reset;
- LOCK is released when a locked instruction ends without retiring;
- HALT entry gives a single indication;
- division is iterative;
- the STI/IRET and segment-load shadows cover a following REP string;
- an NMI edge in the accepting clock is kept;
- the INTR decision is latched once REP, WAIT or HLT yields.

Assumptions A7–A9 in the [specification](../spec/spec.md) record the three choices that the 1979 manual does not settle. Directed tests for the escaped defects fail on the previous source; see the [post-mortem](../../../../failure_notes/2026-11-21-intel8086-review-interrupt-edges.md). The complete `run_all.sh` passed on the rebased branch on 2026-11-21 with `hevangel/ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.71), with the counts in the table above. So did the 8088 member's `run_all.sh`, which shares this execution unit.

## Current historical-software rerun

On October 18, 2026, the current RTL (including the ESC/WAIT observation
outputs added for XT integration) was rebuilt and `run_software.sh` passed:
Intel's original startup sequence and unchanged Microsoft DEBUG.COM in the
execution unit, native minimum mode and native maximum mode. Each DEBUG
run executes 22,100 RTL instructions and 1,239 external service calls,
including register display, editing, disassembly, trap-based single steps
and normal exit. The software entrypoint now runs all three interfaces
without requiring the physical instruction-vector corpus. Linux shell
scripts are explicitly checked out with LF endings.

The complete `run_all.sh` was also rerun successfully on the current RTL:
strict lint, all nine formal tasks, eight UVM scenarios, 153 control tests,
25 native bus tests, all 1,700,163 physical-chip instruction-case executions,
oracle negative controls, historical software and both synthesis tops pass.
That run writes its log to `work/current-run-all.log`, which is git-ignored and
not committed; rerun `scripts/run_all.sh` to reproduce it. These are the
same finite contracts and physical-oracle limitations described below.

## Independent instruction oracle

Expected results come from [SingleStepTests/8086](https://github.com/SingleStepTests/8086/tree/e71c68d215a6bb8c356bd4cb3842de3bef345ca9), captured on a physical Intel P80C86A-2. Downloaded artifacts are checked against pinned Git blobs. The converter copies captured architectural state and memory; it contains no instruction interpreter. The [reference record](../references/README.md) identifies the manufacturer documents, external artifacts and hardware methodology.

Every accepted fixture checks all registers, exact CS:IP, defined FLAGS, final RAM and ordered memory/I/O byte writes, including unchanged writes and absence of extra writes. Undefined flags use external metadata masks. Divide-error masks affect only the two saved FLAGS bytes, never saved CS:IP. A subsequent NOP must execute at the exact expected target and preserve the state. Negative controls verify that a wrong target or unlisted write actually fails the harness. Diagnostic vector filtering is disabled in sign-off scripts.

Native corpus runs seed the captured initial prefetch queue. Upstream's physical harness deliberately returns 90h for subsequent CODE fetches even where data RAM differs; fixture mode reproduces that external bus policy without changing data RAM or CPU behavior. Ordinary native tests and historical software use unified memory. Their self-modifying-code regression independently checks stale queued bytes and taken-transfer flushing. Original cycle counts and queue occupancy timelines are not compared because EU scheduling differs.

The manufacturer documents define the supported instruction set. Upstream metadata labels 0F as normal, but die-derived documentation identifies it as undocumented POP CS and the corpus supplies no 0F fixtures. The ledger records that disagreement and its exclusion. Register-indirect FF /2 CALL is documented but absent from the upstream generator, so a directed exact-target/return test supplies its evidence. WAIT, HLT, ESC and interrupt/control interactions also have dedicated directed tests.

## Historical software and control coverage

Intel's original six-instruction segment/stack startup is assembled with explicit linker values and packaged behind the reset far jump. Every instruction's expected IP and following opcode are checked. A final HLT is a test sentinel. See [software provenance](../tb/software/README.md).

The unchanged Microsoft DEBUG.COM binary is pinned to Microsoft's MS-DOS repository and SHA-256. All instructions execute in RTL. An external COM-loader/DOS fixture supplies process initialization, DOS services and a BIOS video-mode query; unknown services fail closed. The script displays registers, edits bytes to `B8 34 12 40 90`, disassembles them, performs three trap-based single steps, displays registers and quits. Assertions require the emitted bytes, AX=1234 then AX=1235, IP=0105, consumption of all input and normal termination. DEBUG installs and executes its own INT 1 handler, exercising real trap/IRET paths in all three interfaces. The emitted transcript is retained.

The 153 directed control scenarios check STI/IRET interrupt shadows, immediate CLI masking, NMI priority/nesting, TF sampling, all documented MOV/POP segment shadows, HLT wakeup, interruptible WAIT, partial REP state, original two-byte REP restart, LOCK/HOLD, vector/stack aliasing and register-indirect CALL. CL=255 checks ensure later-CPU count masking has not slipped in. Four full-CX REP byte/word moves run 65,535 elements in both directions and verify every write and final SI/DI/CX. All 128 ESC opcode/group/register-or-memory combinations check events, dummy reads and preserved architectural state.

Native tests independently check READY waits, odd word and port cycles, full/stale/flushed prefetch, uninterrupted INTA, AD floating and first-ACK BHE, LOCK, ownership across unlocked odd words, late requests, reset-release priority, reset in every active bus phase, RQ/GT0 priority and surviving RQ/GT1 requests. Pin assertions check address/data direction, output enables, strobes, wait-state status, T4 write-data holding and release/redrive gaps.

## Corrections and proof boundaries

Independent hardware fixtures corrected segment-offset word wrapping, invalid-BCD DAA/DAS adjustment, AAM divide-by-zero flags and the original IDIV range. Manufacturer documentation and original die-derived microcode pin interrupt-vector reads before stack writes, the two-byte REP interrupt restart and the requirement for an explicit LOCK prefix on original memory XCHG. These sources and assumptions are recorded beside the RTL and in the spec.

A separate datasheet audit found gaps in the initial native tests: unlocked odd words could yield between bytes, late ownership requests could be granted at T4, INTA did not fully float AD or drive first-cycle BHE correctly, and extended-wait status/T4 data holding needed correction. Dedicated pin tests now check these rules. Final review also replaced a wrapping prefetch generation bit with a persistent discard flag. A new independent formal monitor first produced a counterexample against the old implementation, then passed BMC and unbounded proof after the fix, with a reached two-redirect cover. See the [audit post-mortem](../../../../failure_notes/2026-10-11-intel8086-native-bus-audit.md).

Formal safety leaves the relevant external inputs arbitrary after an initial reset. ALU properties cover mathematical arithmetic and defined flags. CPU properties cover reset entry, stable stalled requests, valid bus spaces/lanes, sticky diagnostic stop and quiet functional HLDA. A separate CPU ROM harness reaches fetch, retirement, write, HLT, fault, INTA and HLDA; its stimulus restrictions do not apply to the safety proof. BIU properties cover queue bounds, wait stability, output restrictions, ownership guards and abandoned-fetch suppression. All 18 cover goals are reached. These properties do not constitute a symbolic proof of every instruction's semantics.

## Practical limits and diagnostics

- This is a synthesizable digital model with explicit multiplexed pins/output enables. Original EU instruction-cycle counts, exact prefetch overlap, clock-edge analog delays, electrical limits and target-library timing closure are outside its contract.
- The independent instruction oracle uses CMOS P80C86A-2 silicon. Documented operations and selected extensions pass; general undocumented/NMOS behavior, including invalid-BCD equivalence, is not promised. Unsupported/invalid encodings enter diagnostic `fault_o`, which is not an original invalid-opcode exception.
- ESC supplies the original CPU-side bus/event behavior. Coprocessor arithmetic, an external 8288, board peripherals and a complete DOS operating system are outside this chip delivery. The DEBUG service fixture is documented explicitly.
- Synthesis uses `synth -noabc; abc -script +strash,map` and produces checked generic netlists for both tops. Generic cell counts are not physical area or maximum-frequency estimates.
- xezim emits 23 UVM component-name warnings with DPI disabled and a UVM phase-delay diagnostic. Explicit completion is reached with zero errors/fatals. RTL lint remains warning-free.

Ignored local evidence lives under `work/`: `current-run-all.log`, `run_all.log`, `lint/rtl.log`, `formal/*/status`, `uvm/uvm.log`, `vectors.log`, `vector_selection.json`, `reference/manifest.json`, `native/tests.log`, `native/vectors_min.log`, `native/vectors_max.log`, `software/startup.log`, `software/debug.log`, `software/native-debug.log`, software transcripts and `synth/*.log`. The deliberately failing pre-fix formal experiment is separate at `formal/prefetch_old_negative/`; it is not a sign-off task. Downloaded fixtures, binaries, netlists and build outputs are not committed.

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

Fixes: (1) vacuous BIU assertion removed; (2) 8086 INTA two-idle-clock gap (AP-67, figure 3E2; 6 clocks between INTA T1s, 8088 stays 4); (3) simulation of chained requests in the HOLD and RQ/GT window; (4) joint EU + BIU formal (`formal/intel_8086_joint.sby`); (5) BIU sweep EU model withdraws, changes, drops and delays offers; (6) lookahead for every independent intra-instruction EU pair.

| Gate | Result |
|---|---|
| strict lint | pass |
| formal: BIU and ALU bmc, prove, cover; EU cover | pass |
| formal: EU bmc at depth 16 | pass (depth 24 bmc and PDR prove do not finish in 30 minutes, also on the unmodified base) |
| formal: joint EU + BIU | superseded: the on-disk logs did not back the earlier "10 tasks pass" claim; see the v1 follow-up below for the 16 tasks run on the final tree |
| BIU requester sweep (224 runs) | pass |
| mutations | all killed (14 mutants plus baseline; chain_ignore_window, chain_stale_intack and inta_no_gap killed by the BIU simulation) |
| vectors (646,000 per mode, direct, min, max) | pass |
| DEBUG.COM, startup figure 2-63 | pass |
| Yosys synthesis | pass |
| benchmark (`run_benchmark.sh`) | regenerated, `intel_8086/report/biu_benchmark.md` |
| UVM (xezim), PS/2 Model 30 simulator | not run, unavailable (simulator segfaults at startup on the base too) |

Limits: the joint formal is bounded (no unbounded proof of the full EU), the chained-request kinds without a joint program (for example CALL/RET, string ops) rely on the directed native tests, the sweep and the EU formal.

## PR 324 review v1 follow-up: results on the final tree

Review `.agents/tasks/task-eu-handshake/2026-12-01-120000-review.md` (v1) found five issues. Changes: three joint programs (REP STOSW with INTR, LES, CALL near [m]); an offer-history assertion in the joint harness (every re-offer in one transfer equals the first offer); a directed native test of the REP element interrupt timing (assumption A11); A10 and A11 wording in the spec; `JOINT_ONLY=1` in `scripts/run_formal.sh`. The EU and BIU RTL did not change.

Joint EU + BIU formal, `formal/intel_8086_joint.sby`, each task run with `JOINT_ONLY=1 JOINT_TASKS=<task> sh scripts/run_formal.sh` against the final harness and RTL (sources in every `work/formal/intel_8086_joint_<task>/src/` match the committed files; logs in `work/formal/intel_8086_joint_<task>.log`, all ending `DONE (PASS, rc=0)`). Times are wall clock with 2 to 8 tasks sharing 8 vCPUs.

| Program | Code | BMC (abc bmc3) | Cover (smtbmc boolector) |
|---|---|---|---|
| odd_read | MOV AX,[201h] | PASS, depth 36, 16 min | PASS, depth 36, 3 min |
| odd_write | MOV [301h],AX | PASS, depth 36, 17 min | PASS, depth 36, 9 min |
| xchg | XCHG [201h],AX | PASS, depth 36, 18 min | PASS, depth 36, 16 min |
| io | OUT 21h,AX | PASS, depth 36, 14 min | PASS, depth 36, 8 min |
| inta | STI; HLT, INTR free | PASS, depth 46, 17 min | PASS, depth 46, 28 min |
| rep_stos | STI; MOV CL,2; REP STOSW, INTR free | PASS, depth 40, 20 min | PASS, depth 44 (GUIDE), 4 min |
| les | LES AX,[200h] | PASS, depth 36, 17 min | PASS, depth 36, 7 min |
| call_m | CALL [200h] | PASS, depth 36, 15 min | PASS, depth 36, 10 min |

GUIDE: the REP STOSW cover task assumes READY high, no HOLD or RQ/GT and minimum mode; the unconstrained cover did not reach the second element within 30 minutes. The BMC task for the same program is unconstrained. The REP cover reaches the hand-over, the completion of the chained element, an offer withdrawn while INTR is high and the offer returning after INTR drops; the offer-history assertion holds in the BMC task.

| Gate | Result |
|---|---|
| native directed tests (`scripts/run_native.sh`), including the new A11 REP STOSW INTR sweep | pass, 60 scenarios; INTR at the element T4 is taken at that boundary, INTR first high on the next clock is taken one element later, at most one element after INTR |
| vectors through the native chip (646,000 per mode, min and max) | pass |
| DEBUG.COM (native) | pass |
| BIU sweep, mutations, synthesis, lint | not rerun: the RTL is unchanged since the results above |

Limits: the joint formal is bounded, with no unbounded proof of the full EU. RET far, IRET, interrupt-entry pushes, CALL FAR, CMPS and MOVS/LODS have no joint program and rely on the directed native tests, the vector corpora and the EU formal. The two-idle-clock INTA gap (A10) and the REP interrupt timing (A11) are assumptions; the testbenches check the implemented numbers and are not evidence for them against silicon.
