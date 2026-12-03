# Am9517 / Am9517A observed validation report

The complete `scripts/run_all.sh` flow passed in `hevangel/ai-hw-engineer:latest`
on December 3, 2026. This is a synthesizable functional reconstruction of the
AMD Am9517 (`REV_A=0`) and Am9517A (`REV_A=1`) controllers under the
[specified contract](../spec/spec.md). Original physical timing and undocumented
silicon behavior are not established by these tests.

| Check | Observed result |
|---|---|
| RTL lint | Verilator 5.054, unsuppressed `--lint-only -Wall` for both `-GREV_A=0` and `-GREV_A=1`, plus `tb_top` and `tb_top_a`, pass |
| Formal (`REV_A=0`) | BMC depth 32, unbounded ABC PDR, Z3 cover depth 36; all three tasks (`bmc`, `prove`, `cover`) and 11 covers pass |
| Formal (`REV_A=1`) | BMC depth 32, unbounded ABC PDR, Z3 cover depth 36 (`chparam -set REV_A 1`); all three tasks (`bmc_a`, `prove_a`, `cover_a`) and 12 covers pass |
| Native simulation (`REV_A=0`) | Verilator and xezim independently pass the same seed-1 suite: 351,063 checks and 66,892 transfers per run |
| Native simulation (`REV_A=1`) | Shared `tb_top` (`-GREV_A=1`, Verilator) passes 351,063 checks and 66,892 transfers; directed `tb_top_a` (Verilator and xezim) passes 19 checks |
| UVM | 144 DMA transfers, 216 register-read comparisons; all four channels crossed with three legal transfer types covered; zero errors/fatals |
| Original AMD software | 152 STUP/SDMA cases, 8,320 independent exact-PC instruction comparisons, 1,288 DMA transfers, 608 register reads, 1,656 writes, 95,989 checks |
| Actual two-controller cascade | 32 cases, 1,008 transfers, 11,240 checks across seven usable channels |
| Code coverage (`REV_A=0`) | Statements 174/176 (98.86%), branches 119/125 (95.20%), tool-reported toggles 296/304 (97.37%) |
| Yosys 0.71 synthesis/check | Pass for both revisions; `REV_A=0`: 2,864 generic cells (338 flip-flop bits), `REV_A=1`: 2,933 generic cells (342 flip-flop bits), no inferred latches |

Repeated execution of the native suite for coverage is not counted as additional
independent cases. Generic cell counts are not physical area or timing estimates.
Reproducible scripts retain detailed output under the ignored `work/` directory.

## Evidence and boundaries

Independent original AMD source findings drive active-high asynchronous reset,
grant-time priority selection, CPU programming while HACK is low, trailing-edge
CPU strobe commits (matching DS80 7-136 so multi-clock `ior_n`/`iow_n` pulses
commit once per strobe), disable inhibition of HREQ, hardware-only status
requests for both revisions (DS79/DS80 identical sentence clarified by APP79
5-32), software-only memory-copy initiation, and the illegal offset-E write
(DS79 Figure 13 and DS80 Figure 4). For `REV_A=1`, DS80 7-138 demand-mode
autoinitialization requires a new active-going DREQ edge before restarting.

Focused tests exercise each difference from the project-owned Intel 8237A
starting point. Native tests cover service/transfer modes, polarities, waits,
contention, multi-clock CPU strobes, count boundaries including 65,536
transfers, increment/decrement, automatic reload, copy/fill and both EOP
phases. Reset is asserted between clock edges to check its asynchronous behavior.

The formal harness covers ownership, channel selection, register pointer and
address/count updates, multi-clock strobe stability, base-register preservation,
automatic reload, copy/EOP sequencing, original AMD control rules, and under
`REV_A=1` the demand+autoinitialize edge-wait lockout and clear rules.
`async2sync` converts reset for the sampled formal model; simulation checks
off-edge reset separately. Formal safety does not establish original electrical
setup/hold or clock-phase timing.

The manufacturer's unmodified [STUP and SDMA object routines](../references/original_firmware.md)
execute on actual Am9080A and Am9517 RTL. A pinned external 8080 emulator checks
every executed instruction, exact next fetch, registers, flags, stack effects and
I/O. The documented AMD ANA/ANI auxiliary-carry adaptation is explicit. Separate
expectations check DMA address, count, strobes and data. Published STUP operand
and object-byte inconsistencies are retained and documented, rather than patched.
Firmware integrity hashes are checked before execution.

The cascade fixture instantiates two actual controllers: the parent's cascade
channel grants the child through DACK/HACK, with native external upper-address
latching, child READY stalls, single bus ownership, terminal counts and unchanged
parent cascade address/count registers checked independently.

## Diagnostics and remaining uncertainty

The UVM run emits 25 library warnings involving xezim UVM component-name
constraints; it reports zero UVM errors and fatals. Yosys emits five expected
array-to-register replacement warnings for asynchronous-reset channel arrays.
RTL lint is clean for both `REV_A=0` and `REV_A=1`. Simulation-only native BFMs
use localized BLKSEQ, PROCASSINIT and UNUSEDSIGNAL options; those options are
absent from RTL lint.

In the `REV_A=0` code-coverage run, the two uncovered statements are the
`REV_A=1`-only `demand_wait_edge_q` assignment at RTL line 346 (covered by
`tb_top_a` and `cover_a`) and the illegal-FSM recovery default at RTL line 374
(ruled out by formal legal-state safety). Six branch alternatives and eight
toggle bits (the four `REV_A=1`-only `demand_wait_edge_q` bits) remain uncovered
under `REV_A=0`. See the [coverage report](coverage_report.md).

Assumptions A1–A8 remain qualified in the specification and RTL. In particular,
unequal memory-copy source counts/reload use the compatible Intersil 82C37A
clarification (A3); word-count N-1 programming and FFFFh underflow follow DS80
7-139 for both revisions because no physical original-Am9517 measurement
separates DS79/APP79 from DS80 (A5); and verify transfers ignore READY (A8).
Original software and directed integration exercise the chosen contract, but do
not resolve remaining original-silicon uncertainty. No undocumented physical
result is inferred from passing tests.

## Am9517A revision (issue #244, REV_A=1)

- **Implementation:** `src/amd_am9517.sv` exposes `parameter bit REV_A = 1'b0`.
  `REV_A=1` implements the DS80 7-138 demand-mode autoinitialize edge-wait rule
  (`demand_wait_edge_q`), requiring DREQ to return inactive and assert a new
  active-going edge before restarting after autoinitialization. Status bits 7:4
  reflect normalized hardware DREQ inputs for both revisions (matching DS79,
  DS80, APP79 5-32, and MAME's `am9517a.cpp`). Trailing-edge CPU strobe commits
  (DS80 7-136) and DS80 7-139 N-1/FFFFh word-count semantics apply to both
  revisions.
- **Verification:** `REV_A=1` passes strict Verilator lint (`-GREV_A=1`), SBY
  formal `bmc_a` / `prove_a` / `cover_a` (`chparam -set REV_A 1`), shared
  `tb_top` (`-GREV_A=1`, 351,063 checks, 66,892 transfers), directed `tb_top_a`
  in both Verilator and xezim (19 checks covering masked/disabled status bits,
  software-request status exclusion, demand+autoinit DREQ edge restart,
  multi-clock IOW/IOR strobes, N-1/FFFFh count readback, and illegal offset-E
  write), and Yosys 0.71 generic synthesis (`chparam -set REV_A 1`, 2,933 cells,
  342 flip-flop bits).
