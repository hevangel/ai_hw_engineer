# Verification report: Xilinx XC2064 (milestones 1 and 2)

Issue: [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343).
Scope: configuration controller and memory, CLBs, IOBs, PLCC-68 pins (milestone 1) and the
programmable interconnect, giving the complete chip `xc2064` (milestone 2, spec section 9).

## 1. Environment

The project Docker image could not be used: the session container has the Docker client but
no daemon. The tools were installed locally instead:

| Tool | Version | Source |
|---|---|---|
| Verilator | 5.020 | Ubuntu 24.04 package |
| Yosys + SymbiYosys | 0.71 (YoWASP `yowasp-yosys` 0.71.0.0.post1285) | PyPI; `yosys`/`sby` are wrappers around `yowasp-yosys`/`yowasp-sby` |
| Z3 | 5.4.1 | PyPI `z3-solver` |
| Python | 3.13.18 | |

Ubuntu's Z3 4.8.12 ran out of memory on these models and its Boolector 1.5.118 does not
accept current SMT-LIB2; both are unsuitable. The Docker image pins newer tool revisions;
the flow has not yet been re-run inside it.

## 2. Commands

```sh
sh design/xilinx_xc2000/xc2064/scripts/run_all.sh      # lint, sim, formal, synth
sh design/xilinx_xc2000/xc2064/scripts/run_sim.sh      # simulation + oracle checks
sh design/xilinx_xc2000/xc2064/scripts/run_formal.sh   # SymbiYosys tasks
sh design/xilinx_xc2000/xc2064/scripts/run_synth.sh    # Yosys generic synthesis
```

`run_sim.sh` first downloads and SHA-256-checks the reference files (`fetch_refs.sh`) and
fails if `src/xc2064_cfg_map.sv` differs from a fresh `gen_cfg_map.py` run.

## 3. Results

### Lint

`verilator --lint-only -Wall` on all sources: clean. One scoped waiver (`UNOPTFLAT`) covers
the CLB's genuine Q -> F -> latch loop; the generated map waives `UNUSEDSIGNAL` for the
interconnect bits it does not decode.

### Simulation: 94 checks passed, 0 failed

Block-level scenarios (`xc2064_blocks`, block pins driven by the testbench):

| Check | Result |
|---|---|
| T1 TEST1.RBT, slave serial | 160/160 frames equal; logic active after 12,043, I/O after 12,044, DONE after 12,045 clocks (LC 12,045) |
| T1 TEST1 decode vs TEST1.LCA | **1,264/1,264 checks agree** (64 CLBs: base mode, F/G truth tables over all 32 A/B/C/D/Q combinations, storage type, clock source and sense, SET/RESET source, X/Y; 58 IOBs: input mode, buffer mode) |
| T2 master serial, master low, master high, peripheral | each 160/160 frames, start-up 12,043/12,044/12,045 |
| T3 random frames | 160/160 |
| T4 daisy chain, lead slave / master serial / peripheral | lead and slave 160/160 each; lead start-up 24,048/24,049/24,050 (LC 24,050); equal clock counts |
| T5 abort, T6 reprogram | memory and start-up correct after reload |
| T7 missing frame | DONE stays Low over LC + 200 clocks, memory not full |
| T8 power-down / RESET (4 configurations) | all pass |
| T9 behavior, seeds 1-4 x 600 steps | 4 x 219,600 signal comparisons, 0 mismatches, 0 steps excluded; expected activity 1,341-2,053 CLB storage transitions and 3,548-4,997 IOB input transitions per seed |

Full-chip scenarios (`xc2064`, interconnect configured from the bitstream):

| Check | Result |
|---|---|
| T10 TEST1 through the pins | 160/160 frames; start-up 12,043/12,044/12,045; **49/49** sink checks of the routed XACT nets resolve to their drivers (CB and DB are not reached by XACT's routing and are skipped; T pins of always-on/off buffers are not routed by the T multiplexer); **442/442** sink labels agree with the union-find reference |
| T11 nine XACT bitstreams (AND_OR, BIG, BIG2, COUNTER, LUT2, LUT3, LUT4, LUT_TEST, PIN_FIND), XACT's own serial streams | each 160/160 frames, start-up 12,043/12,044/12,045, **442/442** sink labels (87-93 driven sinks per bitstream) |
| T12 pin-level designs, seeds 1-3 | logic 1,800/1,800, counter 477/477, shift 484/484, iob 400/400 output-pin samples per seed |

Sensitivity check: the same tests on an interconnect whose bidirectional connections were made
one-way fail (TEST1 387/442 sinks; logic 937/1,800, counter 235/477, shift 184/484).

Defects found and fixed during bring-up (none escaped a delivered milestone):

- IOB output-buffer polarity: the third-party decoder's single polarity disagreed with
  XACT for 28 IOBs; TEST1.LCA established per-group polarity (spec A10).
- Peripheral-mode CCLK: the final write's CCLK pulse was cut off by the change to the
  operating state, so a daisy-chained slave missed one clock (spec A11).
- Yosys mis-sizes packed arrays of package structs: the first full-chip netlist silently
  lost all CLB configuration. Configuration arrays are now flat vectors; the netlist below
  contains every CLB and IOB storage element.
- Verilator 5.020 does not re-evaluate continuous assignments that depend on testbench
  variables declared with an initializer and later assigned (found with the interconnect
  unit test; Icarus 12 evaluates the same code correctly). Testbench variables are now
  initialized procedurally.
- Yosys 0.71 rejects `return` in a function in this form; the generator emits an
  assignment to the function name.
- Oracle-side fixes (reference model, testbench), not RTL: initial settling of transparent
  latches after start-up, edge counting of the last master CCLK, and keeping configuration
  strobe pins undriven by the loaded design (as S2 requires of a real design).

### Formal (SymbiYosys, `smtbmc z3`)

| Task | Result |
|---|---|
| `clb_func` (Q cut) | PASS, k-induction |
| `clb_store` (F, G cut; multiclock) | PASS, k-induction |
| `clb_cover` | 5/5 covers reached |
| `cfg_prove` (base case from power-on reset, depth 12) | PASS, k-induction (58 s) |
| `cfg_cover` (from the post-clear wait state, depth 64; run before the `route_settled` input was added, which the wrapper leaves free) | 5/5 covers reached: RESET abort (step 3), header passed to DOUT (5), preamble found (9), length count loaded (57), first frame start bit accepted (59); 43 min |

The run_formal.sh default task list takes about 45 minutes, almost all in `cfg_cover`. A
deeper cover eight bits into a frame (about step 77) was attempted and stopped at step 57
after 26 minutes; frame loading is covered by simulation instead (T1-T6).

Mutation checks against non-vacuity: set-over-reset priority and two swapped table address
bits each make `clb_func`/`clb_store` fail; removing the "memory full" condition from the
start-up trigger makes `cfg_prove` fail induction.

### Synthesis (Yosys 0.71, generic cells)

| Top | Cells | Notes |
|---|---|---|
| `xc2064_clb` | 66 | one `$_DFFSR_PPP_`, one `$_DLATCH_N_` |
| `xc2064_iob` | 7 | one `$_DFF_PP0_` |
| `xc2064_config` | 67,697 | 11,360-bit configuration memory |
| `xc2064_blocks` | 74,755 | 64 CLB flip-flops, 64 CLB latches, 58 IOB flip-flops, 11,377 + 186 + 57 controller/memory flip-flops |
| `xc2064_route` | 575,899 | 5,304 label flip-flops (663 nodes x 8), minimum trees, 442 driver multiplexers |
| `xc2064` (hierarchical) | 651,424 | the complete chip; 13.5 minutes |

Every top except `xc2064` is flattened (`synth -flatten`). Flattening the complete chip
exceeds the 4 GB address space of the WebAssembly (YoWASP) Yosys build (it aborted with a Wasm
exception after 27 minutes), so `xc2064` is synthesized hierarchically. `check -assert`
passes on every top. Yosys reports combinational loops: the CLBs' Q feedback and, in the full
chip, CLB outputs reaching CLB inputs through the interconnect; both are real device paths.

## 4. Independence of the checks

- **Interconnect:** the routing graph comes from R3 (prjfreeman), whose author reports
  silicon and MAKEBITS verification; it is used as data. The XACT nets of TEST1.LCA are an
  independent check of the graph and the hardware for TEST1. The union-find reference shares
  the graph, so T11 checks the generated label-propagation hardware, not the graph itself.
  T12 designs are routed on the same graph and checked against behavioral models of the
  intended logic. The IOB buffer-mode codes of R3 agree with A10, which was derived
  independently from TEST1.
- **Strong:** bit placement, field polarities and function semantics are checked against
  XACT's own design file for the XACT-generated bitstream; framing and start-up timing are
  checked against the manufacturer's documented format and the XACT length count.
- **Weaker:** A3 (clock sense and G inversion), A4 and A10 were derived from TEST1 and then
  checked against it, so TEST1 confirms consistency rather than independently confirming
  them. T9 checks the RTL against a reference model written from the same spec, including
  A1-A7; a shared misreading would not be caught there. FGM select polarity (A2) is not
  exercised by TEST1.
- Only one XACT design is available. More XACT designs (especially with storage, FGM and
  driven outputs on every IOB group) would harden A2, A3 and A10.

## 5. Known limits

- Readback and the crystal oscillator are not implemented; the interconnect is zero-delay
  and resolved as nets (spec A12-A15), not as analog pass transistors.
- Pins are synchronized to a model reference clock; configuration strobes need at least
  three reference periods. Time-outs are shortened.
- No timing, electrical, speed-grade or silicon-equivalence claim.
- The 12,038-bit figure in the data sheets does not match the 12,048-bit XACT bitstream
  structure; unresolved.
