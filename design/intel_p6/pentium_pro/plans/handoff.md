# Handoff: Pentium Pro

The design contract is the [specification](../spec/spec.md), the steps are
in the [implementation plan](implementation_plan.md), all measurements are in the [report](../report/final_report.md).

## What the owner asked for

- Implement the architecture improvements of the Pentium Pro, so that the RTL is fast too.
- The K5 (`design/amd_k5`) is not a model for the structure. It may be used to look up what an instruction, gate or task switch does.
  Build what made the real P6 good.
- Twelve pipeline stages like the real P6. Look the real pipeline up instead of guessing.
- Prove speed by measurement. Every feature has a switch or a comparison, and one that does not pay is a defect.

## Done

| Plan step | State |
|---|---|
| 1 Predictor | Done: 512 entries, two-level, return stack of 16 with repair |
| 2 Engine | Done: renaming, reorder buffer of 40, reservation station of 20. Combinational and clock transition proofs in [formal plan](formal_plan.md) |
| 3 Execution | Integer and x87 including serial arithmetic assists. Host x87 comparisons include variable overflow, underflow and precision masks |
| 4 Memory order buffer, data cache | Done, inside `p6_mob`; snoop port tested at block level |
| 5 Fetch, decoders, microcode, core | Done for integer instructions, in twelve stages |
| 6 `p6_mmu`, `p6_sys` | Paging, and delivery of exceptions, software and hardware interrupts in 32-bit protected mode with IRETD, MOV CR, LGDT, LIDT, LTR, INVLPG, CLI, STI; segment register loads, far transfers, data limit and access checks. CS and system access checks, LDT, call gates, 16-bit gates, virtual-8086 entry and interrupt exit, VME and PVI, TF single stepping, execution breakpoints and data watchpoints |
| 7 Cache | MTRRs, page cache controls, L2, page and line filtering for code write replay and a split-transaction bus in the optional BUS=1 bench |
| 8 Multiprocessing | APIC boot election, addressed startup, paired ROM handshake and bounded three-agent safety proof |
| 8 Monitoring | CPUID, TSC, last branch and exception recording, branch stepping and two programmable counters with 18 events including branch, decode, stall and interrupt counts |

The core runs 16- and 32-bit integer programs in lockstep with Unicorn, also with paging. Last full run: lint, block tests,
360 random programs, 210 programs with paging, 200 with exceptions, front-end clocks, ten C programs in six variants and synthesis of thirteen
units, all passed. The nine-program comparison repeated after the CPUID fix measured geometric mean
clock ratios of 1.34 for K5/P6 and 1.52 for Pentium/P6 before cleanup.
See the report for measurement windows and the two slower workloads.
Both the default and BUS=1 builds passed 313 directed programs each, including conflicting peer writes during mixed-type split accesses.
The package passed 66 tests at each combination of 256/512 KiB L2 and IOQ 1/4, including INIT during stalled I/O,
locked writes and exception delivery, immediate and deferred hard errors,
and mixed-type locked operations in both address orders under dirty eviction.
The mixed WB fill runs normally, with a delayed retry grant and with
deferrals of 12 or 96 clocks.
L2 promotes a waiting fetch after one competing lookup and promotes
a waiting instruction miss after one competing bus admission.
Independent rotating priorities bound read selection and deferred credit
reacquisition to five eligible turns each. The bus proof also bounds each accepted writeback to seven advancing clocks, excluding external stalls.
The package booted FreeDOS and returned to FreeCOM after VER in 5,894,067 clocks.

## Remaining work

1. Connect the separate L2 admission and bus selection bounds to core completion. State when ways, credits and responses become available and check sustained snoops and same-line conflicts. Exercise repeated retries and competing misses at package level. The integrated L2 and bus test covers eight retries and a deferred fetch. The bus bench also checks competing deferred failures. The package matrix currently injects one retry or one deferral per locked miss.
2. Verify x87 exception combinations, serial assists and latency against original P6 hardware. FXCH takes a sequencer clock.
3. External pin timing and error signaling. The package accepts delayed INTR and ExtINT vectors and pulses BERR and BINIT. External bus reinitialization remains open.
4. Cache and bus ECC, parity and remaining PMU events. Implement SMM entry, state save and return, and check watchpoints on internal sequencer accesses.
5. Extend the reduced-size engine transition proof to longer sequences and production sizes. Repeat speed comparisons, exercise more DOS software and run final synthesis.

Open points in what exists:

- The longest path measured inside a unit is in `p6_mob`, 113 gates (96 before the walker's port, reason not understood), then `p6_fetch` 83 and `p6_rat` 78. Paths between units have never been measured,
  for example result bus, wake-up and selection.
- SORT and VM are slower than on the K5 in clocks (0.82 and 0.67), because they mispredict much and the pipeline is long.
- The alias table is reset when a mispredicted branch retires, as in the P6. The directed loop loses 13 clocks per misprediction; the minimum is 9.
- Check the write fault code for read-modify-write operations on original hardware (P20).
- ASSUMPTION P17: the stages BTB1 and IFU0 share a clock. No source says so; it makes Intel's three penalties come out right.

## Where the missing parts connect

Start at `src/p6_chip.sv` for the package, including the power-on state, bus
and I/O port handshakes. The lockstep bench instantiates `src/p6_core.sv`
separately for configurable initial register and memory state.

- `rst_sys` is the system state after reset, from the bench; `p6_sys` holds it from then on. An instruction that needs the
  system unit is a micro-op of port `P_NONE` with a code (`V_SYS | {field, SY_*}`), after one that puts its operand in T0.
- `rq_*`, `rs_*`, `ev_*`, `sn_*` (data) and `irq_*`, `irs_*` (instructions) are the line interfaces for the L2.

An instruction that the core does not know becomes the line `L_FAULT` in `p6_xlat`. New instructions get a line in `p6_ucode_pkg`, its micro-ops in `p6_urom`
and an opcode in `p6_xlat`. `tb_decode` compares with `tb/p6_flow_ref.sv`, so new flows need to be added there or left out of the comparison.

## Tools

Needed: Verilator, Yosys with the slang plugin and ABC (OSS CAD Suite), `gcc -m32`, Python with `unicorn` 2.1.4 and `keystone-engine` 0.9.2.
The manuals are linked in the specification; keep them out of the repository.

| Command | Purpose | Time on 4 cores |
|---|---|---|
| `scripts/run_freedos.sh work/bus/lockstep` | Loader, kernel and FreeCOM VER command | varies |
| `scripts/run_freedos.sh --package` | FreeCOM VER from hardware reset after building the package | varies |
| `scripts/prove_cpuid.sh` | Leaf 2 descriptors at 256 and 512 KiB | seconds |
| `scripts/prove_l2_admit.sh` | L2 fetch lookup and bus admission priority with four sets | seconds |
| `scripts/prove_bus.sh` | Queue credits, hard errors and held bus transfers at both IOQ depths | seconds |
| `scripts/run_reset.sh --matrix` | All package tests at both L2 sizes and IOQ depths | four builds |
| `scripts/run_reset.sh` | Protected-mode I/O, locked accesses and two-package AP startup | varies |
| `scripts/prove_engine.sh` | Coupled rename, retirement and issue across one clock edge | minutes |
| `scripts/run_lint.sh` | Lint with `-Wall` | seconds |
| `scripts/build_core.sh core` | Lockstep bench in `work/core` | 30 s |
| `tb/test_paging.sh work/core/lockstep 30` | Programs with paging | about 2 min |
| `tb/test_exc.sh work/core/lockstep 100` | Programs with exceptions | about 1 min |
| `tb/test_real.sh work/core/lockstep 200` | Real-mode segment programs | about 1 min |
| `tb/test_fp.sh work/core/lockstep 200` | x87 programs | about 1 min |
| `python tb/test_front.py work/nol2/lockstep work/front` | Micro-op counts, clocks, the twelve stages | about 1 min |
| `scripts/run_sim.sh` | Block tests | 5 min |
| `scripts/run_core.sh` | Decoders, random and C programs, feature table | 8 min |
| `scripts/run_synth.sh` | Synthesis of every unit, including the large x87 assist | varies with tool and RAM |
| `scripts/compare.sh` | Clocks against K5 and Pentium | seconds after `run_core.sh` |
| `scripts/depth.sh UNIT` | Size and longest path in gates | seconds to 5 min (`p6_rs`) |
| `scripts/prof.sh PROGRAM` | Clocks per instruction of a C program | seconds |
| `python tb/deliberate_errors.py` | 149 deliberate errors and one unchanged control | 8 min |

`run_all.sh` runs lint, control proofs, block tests, core tests and synthesis. Results are only in the ignored folder `work/`.

## Working rules that paid off

- Break new logic on purpose. Errors that escaped found missing tests and logic that did nothing.
- The report lists more Unicorn quirks with exceptions.
- Unicorn 2.1.4 returns silently from a single step into a page fault; the bench uses a second instance.
- Unicorn 2.1.4 is wrong for SF and PF of a locked NEG and rejects F6 /1; the bench works around both.
- Test a full structure with a small one: `-GRS_N=5` found an error that nine long runs with 20 entries had missed.
