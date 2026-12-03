# Intel 8088 verification plan

## Layers and ownership

| Layer | Evidence | Owner |
|---|---|---|
| Shared execution unit (architectural) | 8086 member's formal (ALU/EU), UVM transaction scenarios, physical P80C86A-2 vector corpus and DEBUG.COM evidence, inherited by source identity | [intel_8086 member](../../intel_8086/plans/verification_plan.md) |
| 8088 BIU protocol | `formal/intel_8088_biu.sby` bmc/prove/cover over inline assertions: queue bounds, request stability under waits, ownership float, redirect-during-fetch discard, word-transfer atomicity, SS0/IO-M decode covers | this member |
| Native pins, byte bus and queue | `scripts/run_native.sh` directed minimum/maximum-mode scenarios (wrap, queue fill to four, SMC/jump flush, INTA pair and entry, LOCK, word and odd-word arbitration, late requests, reset priority and abort) plus per-cycle pin invariants in the bench | this member |
| Simulation environment | `scripts/run_sim.sh` UVM chip-pin suite: 11 scenarios with exact-IP boundaries, per-cycle scoreboard (ALE, direction, RD/WR/DEN/INTA, IO/M polarity, SS0 mirror, A8–A15 stability, status-active window, HLDA float, four-byte queue bound) and a coverage gate | this member |
| Original software | `scripts/run_software.sh`: Intel 1979 figure 2-63 startup through the chip with exact instruction boundaries in both bus modes; unchanged Microsoft MS-DOS 1.25 DEBUG.COM (pinned SHA-256) with trap single stepping in both bus modes | this member |
| Independent oracle | `scripts/prepare_vectors.py` + `scripts/run_native.sh`: pinned SingleStepTests/8088 physical AMD D8088 corpus, bounded deterministic selection, compared for exact registers (masked undefined flags), memory, ordered bus writes and the exact next executed instruction; `scripts/check_oracle.py` negative controls must reject a mutated IP and missing writes | this member |
| Synthesis | `scripts/run_synth.sh`: Yosys generic structural synthesis of `intel_8088_biu` and `intel_8088_chip` with `check -assert`; no timing claim | this member |
| Lint | Verilator `--lint-only -Wall` over the explicit 8088+EU source list | this member |

## Non-vacuity and qualification

- The BIU formal cover task must reach: wait states, a full queue, pop-during-fill, ownership hold and release, both RQ/GT grants, redirect during a prefetch with a later discard, a completed word's second cycle, SS0 active in a read and a write, and an I/O cycle.
- The UVM coverage gate requires every scenario class and control observation: wait states, writes, code fetches, I/O completes, full queue, QS flush, HLDA, fault, reset.
- Native directed tests assert the exact post-instruction PC and next-executed instruction everywhere; the vector runner's `next_nop` does the same per physical vector.
- The physical corpus bounds: 5740 vectors (first 20 accepted per pinned file), maximum-mode capture, no wait states in the traces, port reads fixed at FFh. Exclusions are counted in `work/vector_selection.json` and summarized in the report.

## Exit criteria

All gates green in the tool image in one `scripts/run_all.sh` pass; the report records exact commands, evidence, accepted counts, exclusions and every qualification in the assumption ledger.

## T4->T1 back-to-back verification (issue 320)

- Formal (`formal/intel_8088_biu.sby`, bmc/prove/cover): request-ownership (no EU transfer completing at T4 is followed by another EU cycle), `fetch_ip == head_ip + count` and tail/head/count queue scoreboard, legal-IDLE (no bubble when a CODE fill is eligible), grant only at an idle/T4 boundary and never when locked/inhibited or between the bytes of a word, plus covers for CODE->CODE, CODE->data, data->CODE, simultaneous pop/fill then next cycle, full->resume, wait->next, discard->new fetch, INTA, and arbitration at the T4 boundary.
- `scripts/run_biu_tb.sh 8088 [seeds]`: BIU-level controllable requester (`intel_8086/tb/tb_biu.cpp`) with a pin-only scoreboard: spacing, one bus cycle per accepted request in order, lanes and data, side-effecting I/O reads, CODE pointer across redirects, HOLD. Seed sweeps run in parallel (`JOBS`).
- `scripts/run_mutations.sh`: seven sed mutants (old unconditional IDLE, naive T4 replay, stale fetch pointer, wrong post-pop count, discard reset, early grant, lane swap) on temp copies; each must be killed by BMC, the native tests or the sweep. Result: `report/mutation_report.md`.
- `intel_8086/scripts/run_benchmark.sh`: before/after table (`intel_8086/report/biu_benchmark.md`) from BIU-level request profiles, not instruction-accurate programs.
- Limits: the UVM package (`intel_8086_uvm_pkg.sv`) checks the EU boundary and gained a completed-request check; it was not run (no xezim) and could not be syntax-checked (libs/uvm submodule absent). HALT, LOCK and RQ/GT sweeps rely on the existing native tests and formal; the random sweep covers HOLD only.
- Native BIU consumers under `system/`: only `system/ibm_ps2_model30/src/ibm_ps2_model30.sv` (line 125, `intel_8086_chip`, max mode). `system/ibm_pc/src/ibm_pc.sv` and `system/ibm_pc_xt_5160/src/ibm_pc_xt_5160.sv` instantiate the `intel_8086` EU with their own adapter, and the 80286 AT does not use these BIUs. No 8088 system consumer exists.
- Sandbox regression status (issue 320): lint, formal, BIU sweep, mutations, vectors, native, software and synthesis passed for this chip; UVM was not run (no xezim). The PS/2 Model 30 system simulator segfaults at startup on the base commit too (traced-build lz4 shim in this sandbox), so system software tests were not usable as a gate; PS/2 bus formal passed.

## EU handshake verification (issue 322)

- Directed native tests: EU->EU spacing for odd read, write, I/O in/out and INTA pairs (fail on 83d8dea with 7 clocks, pass with 4), exact effect counts for identical consecutive requests, no-wait and random-wait runs in both modes.
- Formal: new BIU asserts (offer only with completion, exact field hand-over, response only at T4, CODE then distinct EU no bubble), new EU asserts (offer stable, hand-over exact), covers for all offered kinds; bmc, prove and cover pass.
- BIU sweep: models offers, accepts and deferrals, varies lock, inhibit, suspend and halted. Mutations: five `chain_*` mutants killed.
- Regression status: lint, formal, BIU sweep, mutations, vectors, native, DEBUG.COM, synthesis pass; UVM (xezim) and PS/2 Model 30 not runnable here.

## Joint EU and BIU verification (PR 324 review, done)

- Joint EU + BIU formal (PR 324 review item 4): `formal/intel_8088_joint.{sv,sby}` wires the real shared EU to the real 8088 BIU exactly as in `intel_8088_chip` and checks, independent of whether a request starts from IDLE, from T4 after a CODE fill or through the lookahead handshake, that every data bus cycle starts only for a request the EU presents with that request's status, address, byte enables and write data, that a request completes exactly once at T4 of the cycle it started, and that read data returned to the EU are the lanes latched in that very cycle. One BMC and one cover task per program: aligned word read, odd word write, XCHG [m],AX, odd-port OUT, INTA (STI; HLT with INTR), REP STOSB with INTR (STI; MOV CL,2; REP STOSB; bytes so the second element completes within the depth), LES AX,[m] and CALL [m] (PR 324 review v1 item 4). BMC depth is 36, 40 for REP STOSB and 44 for INTA (46 needs more than the 30-minute call limit on the byte bus; with READY high the first vector word read completes at step 41); cover depth is 36, 44 for REP STOSB and 46 for INTA and LES. Each cover task reaches the hand-over or the completion of the chained request kind of its program. The REP STOSB cover task sets the harness parameter `GUIDE` (READY high, no HOLD or RQ/GT, minimum mode); its BMC task is unconstrained. The harness also keeps the first lookahead offer of each transfer and asserts that every later offer in the same transfer, including one that returns after a withdrawal, has the same fields (PR 324 review v1 item 5); the REP STOSB cover reaches a withdrawal and a re-offer. The EU and BIU are read without `-formal` so only the harness properties apply. The result is bounded model checking, not an unbounded proof (PDR did not converge on the full EU). Kinds without a joint program (RET far, IRET, interrupt entry pushes, CALL FAR, CMPS, MOVS/LODS) rely on the directed native tests, the vector corpus and the EU formal. `JOINT_TASKS` selects a subset and `JOINT_ONLY=1` skips the BIU runs; the tasks were run in groups (`report/final_report.md` lists each task).
- PR 324 review fixes: (1) the vacuous `$past(eu_ready_o && !eu_fetch_i)` BIU assertion was removed; (2) the 8086 BIU keeps two idle clocks between its INTA cycles (AP-67, figure 3E2); the 8088 INTA pair stays back-to-back; (3) the BIU sweep and mutations now simulate chained requests in the HOLD and RQ/GT window, so `chain_ignore_window` and `chain_stale_intack` are killed by simulation, not only by BMC; (4) joint EU + BIU formal, above; (5) the sweep EU model withdraws, changes, drops and delays offers; (6) the lookahead covers every independent intra-instruction pair.
- Mutations: all 12 mutants killed for the 8088, the sweep uses the shared `tb_biu.cpp` EU model.
