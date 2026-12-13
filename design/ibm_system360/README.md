# IBM System/360 family

Reconstruction of the IBM System/360 as verifiable hardware. This folder holds
the **shared** S/360 engine and the family-level specification; each physical
model gets its own member folder (`model30/`, `model65/`, …) when its issue
reaches implementation.

- Program roadmap: [hevangel/ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379)
- Shared CPU engine (issue): [hevangel/ai_engineer#384](https://github.com/hevangel/ai_engineer/issues/384)
- Source and provenance ledger: [spec/sources.md](spec/sources.md)
- Architecture specification and current milestone report:
  [spec/spec.md](spec/spec.md),
  [report/2026-12-01-m15-tape-2400.md](report/2026-12-01-m15-tape-2400.md)

## History

IBM announced the System/360 on **7 April 1964** and delivered machines from
1965 until the family was withdrawn from marketing at the end of 1977. It was
the first IBM family designed so that one architecture — one instruction set,
one set of peripherals, one operating-system interface — covered both
commercial and scientific work across a range of performance and price. The
initial announcement named Models 30, 40, 50, 60, 62 and 70; 60/62/70 were
never shipped and were replaced by the 65 and 75. Later models included the
20 (1966), 22 (1971), 25 (1968), 44 (1966), 67 (1966, the first production
machine with dynamic address translation), 85 (1969), 91 (1967), 95 (1968) and
195 (1971). Model dates here are from the cited secondary source; per-model
dates, features and bill of materials are re-sourced in each model issue.

The architectural separation of *definition* from *implementation* is the
reason this family is interesting for reconstruction: the same program runs on
a Model 20 with a reduced instruction set and 16-bit registers, on a
microcoded Model 30, and on a hardwired Model 91 with out-of-order execution.
A faithful family reconstruction must therefore model the shared architecture
and the per-model deviations separately — never claim that architectural
compatibility implies cycle fidelity.

## Why it is important

- It established the idea of a **computer family** with binary compatibility
  and a published *Principles of Operation* that separated architecture from
  implementation.
- It introduced the 8-bit byte, 24-bit byte addressing, and the
  general-register machine model that later IBM mainframes still run.
- Its channel subsystem, program status word, interruption classes and
  condition code are the direct ancestors of System/370, ESA/390 and z/Architecture.
- Its software record (OS/360, DOS/360, CP/67, TSS/360, FORTRAN, COBOL, PL/I,
  APL\360) is the basis of the program's Rust software reconstruction.

## Status in this repository

| Area | State |
|---|---|
| Architecture specification | written and sourced — [spec/spec.md](spec/spec.md) |
| Source/provenance ledger | started — [spec/sources.md](spec/sources.md) |
| Shared CPU engine, M1 | implemented: 23 instructions, PSW, address generation, self-checking simulation, formal properties |
| Status switching and program interruptions (M2) | implemented: `SPM`, `SSM`, `LPSW`, program interruptions 1/2/6/8, problem state, wait state |
| Fixed-point completion and SVC (M3) | implemented: halfword group, `MR`/`M`, `DR`/`D`, shifts, `SVC` with supervisor-call interruption, specification and divide exceptions |
| Character and SS-format group (M4) | implemented: `MVC`, `MVN`, `MVZ`, `NC`, `OC`, `XC`, `CLC`, `TM`, `IC`, `STC` with a byte-loop SS engine |
| Translate and execute (M5) | implemented: `TR`, `TRT`, `EXECUTE` with the execute exception and EX's own address/ILC rule |
| Addressing and external interruptions (M6) | implemented: code 5 for operands outside installed storage, timer interruption with PSWs at `0x18`/`0x58` (code `0x0080`), wait-state exit |
| Fetch checks (M7) | implemented: code 5 for an unfetchable instruction address and code 6 for an odd instruction address |
| Protection keys (M8) | implemented: 2 KiB blocks with a 4-bit key and fetch-protection bit, protection exception (code 4) for protected stores and fetches |
| Decimal conversions and arithmetic (M9) | implemented: `PACK`, `UNPK`, `MVO`, `CVB`, `CVD`, `ZAP`, `CP`, `AP`, `SP`, `MP`, `DP` with data (7), decimal-overflow (10) and decimal-divide (11) interruptions, and the SET PROGRAM MASK bit-order correction |
| Editing (M10) | implemented: `ED` and `EDMK` with the fill/selector/starter/separator rules, the significance-indicator and CC rules, source termination on a high-order sign code, and the GR1 marking rule |
| Core non-FP completion & fetch protection (M11) | implemented: `BALR`, `BAL`, `BCTR`, `BCT`, `BXH`, `BXLE`, `LM`, `STM`, `LPR`, `LNR`, `LCR`, `ALR`, `AL`, `SLR`, `SL`, `SRL`, `SLL`, `SRDL`, `SLDL`, `NI`, `OI`, `XI`, `TS`, `SSK`, `ISK`, and instruction-fetch protection (92 operations total) |
| Hexadecimal floating point (M12) | implemented: all 44 short (32-bit) and long (64-bit) FP instructions (`20`–`3F`, `60`–`7F`), 4×64-bit FPRs (`0, 2, 4, 6`), guard-digit add/sub, iterative radix-16 multiply and restoring divide, and program interruptions 12/13/14/15 + FP specification checks (136 operations total) |
| Channel I/O, CCWs, I/O interruptions, and IPL (M13) | implemented: `SIO`, `TIO`, `HIO`, `TCH` (140 operations total, completing 100% of A22-6821-7), CAW/CCW/CSW engine (CD/CC/TIC/SLI/SKIP/PCI, Status Modifier skip, protection/addressing checks), cycle-stealing DMA, I/O interruptions (`0x38`/`0x78` with PSW channel masks 0–6 and wait-state wake), standalone IPL, and pluggable device adapter bus |
| Pluggable peripheral controllers (M14) | implemented: `ibm_s360_dev_mux` N-device channel multiplexer, `ibm_s360_1052` operator console (`0x01F`, #404), `ibm_s360_2540` card reader/punch (`0x00C`/`0x00D`, #405), `ibm_s360_1403` line printer (`0x00E`, #406), and `ibm_s360_2311` CKD disk / 2841 control unit (`0x190`, #408) with end-to-end standalone Disk IPL |
| IBM 2400 Magnetic Tape & Read Backward (M15) | implemented: `ibm_s360_2400` AWS-format tape / 2803 control unit (`0x180`, #407) with Write/Read/Read Backward/WTM/Rewind/Unload/BSB/BSF/FSB/FSF/Set Mode/6-byte Sense, channel `Read Backward (xC)` descending DMA, and end-to-end standalone Tape IPL |
| IBM 2702 TCU & IBM 2741 Terminal (M16) | implemented: `ibm_s360_2702` Transmission Control Unit / 2741 communications terminal (`0x040`, #409) with Enable (`0x27`), Disable (`0x2F`), Prepare (`0x14`) + 2741 ATTN key, Write (`0x01`) + EOB, Write Break (`0x09`), Read (`0x02`) with keyboard unlock & short-count handling, offline Sense (`0x04`), formal BMC/cover proofs, and interactive TSO/CMS session test (completing all 6 peripherals `#404`–`#409`) |
| Model 67 Dynamic Address Translation (M17) | implemented: `ibm_s360_dat` 24-bit 2-level Segment/Page Table walker (GA27-2719-0, #398) with 8-entry Associative Array (TLB), `tlb_purge`, Segment (`0x0010`) / Page (`0x0011`) / Addressing (`0x0005`) translation exceptions, unit testbench (21 checks), Yosys synthesis (197 cells), and SymbiYosys BMC/cover proofs |
| Model 85 / 195 High-Speed Buffer Storage (M18) | implemented: `ibm_s360_cache` write-through direct-mapped buffer storage (`#400`/`#403`) with 0-cycle read hit, partial-byte write-through, synchronous flush, hit/miss telemetry, unit testbench (8 checks), Yosys synthesis, and SymbiYosys shadow-memory coherence BMC/cover proofs |
| Model 91 / 95 / 195 Tomasulo OOO FP Engine (M19) | implemented: `ibm_s360_tomasulo_fp` dynamic out-of-order floating-point execution engine (`#401`/`#402`/`#403`) with 4 renamed FLRs, 3 Add/Sub + 2 Mul/Div reservation stations, dual `ibm_s360_fpu` pipelines, and Common Data Bus resolving RAW/WAR/WAW hazards |
| Model 20 16-bit CPU & Shared System Chassis (M20) | implemented: authentic 16-bit `ibm_s360_m20_cpu` (`#390`, A26-5847: `R8..R15`, 32-bit PSW, 16-bit addressing, `BAS`/`BASR`, integrated I/O, formal BMC/cover) and reusable parameterized `ibm_s360_sys_chassis` |
| All 14 System/360 Model Systems (`system/ibm_s360_model*`) | implemented & verified (lint, self-checking simulation, Yosys synthesis): Models 20, 22, 25, 30, 40, 44, 50, 65, 67, 75, 85, 91, 95, and 195 under `system/` |
| Machine-check interruptions, cycle-accurate microcode, full OS/360 boot | out of scope / future milestones |
| Independent emulator oracle & differential verifier | active (`scripts/run_diff.sh`, 17,710 randomized/exhaustive cases) |

The core is a **functional** increment, not a qualified S/360 CPU. It runs
hand-assembled programs and standalone Disk and Tape IPL boot sequences across
the shared CPU, channel subsystem, and all five pluggable peripheral
controllers (1052, 2540, 1403, 2311, 2400), and it has formal proofs for the
arithmetic unit, the address adder, the PSW field contract, the floating-point
unit, the channel subsystem, the peripheral device multiplexer, the 2400 tape
controller, the retirement contract and the program-check suppression rules. It
does **not** yet run historical S/360 operating systems, does not implement
DAT, and has no timing or microarchitecture claim. See
[report/2026-11-05-m1-core.md](report/2026-11-05-m1-core.md),
[report/2026-11-08-m2-status-switching.md](report/2026-11-08-m2-status-switching.md),
[report/2026-11-17-m3-fixedpoint.md](report/2026-11-17-m3-fixedpoint.md),
[report/2026-11-18-m4-character-ss.md](report/2026-11-18-m4-character-ss.md),
[report/2026-11-20-m5-translate-execute.md](report/2026-11-20-m5-translate-execute.md),
[report/2026-11-23-m6-addressing-external.md](report/2026-11-23-m6-addressing-external.md),
[report/2026-11-24-m7-fetch-checks.md](report/2026-11-24-m7-fetch-checks.md),
[report/2026-11-25-m8-protection-keys.md](report/2026-11-25-m8-protection-keys.md),
[report/2026-11-27-m9-decimal.md](report/2026-11-27-m9-decimal.md),
[report/2026-11-28-m10-edit.md](report/2026-11-28-m10-edit.md),
[report/2026-12-01-m11-core-completion.md](report/2026-12-01-m11-core-completion.md),
[report/2026-12-01-m12-floating-point.md](report/2026-12-01-m12-floating-point.md),
[report/2026-12-01-m13-channel-io-ipl.md](report/2026-12-01-m13-channel-io-ipl.md),
[report/2026-12-01-m14-peripherals.md](report/2026-12-01-m14-peripherals.md)
and
[report/2026-12-01-m15-tape-2400.md](report/2026-12-01-m15-tape-2400.md)
for the measured evidence and the exact list of limitations.

## Folder layout

```
design/ibm_system360/
├── README.md                 — this file
├── spec/
│   ├── spec.md               — architecture, M15 ISA/peripherals, deviations, assumptions
│   └── sources.md            — source/provenance ledger and licensing policy
├── src/
│   ├── ibm_s360_defs.svh     — formats, PSW field positions, decode table
│   ├── ibm_s360_alu.sv       — 32-bit fixed-point/logical unit and CC rules
│   ├── ibm_s360_addr.sv      — 24-bit base/index/displacement addition
│   ├── ibm_s360_psw.sv       — PSW register with field writes and whole-word load
│   ├── ibm_s360_fpu.sv       — hexadecimal floating-point unit (short and long)
│   ├── ibm_s360_channel.sv   — channel I/O controller, CCW engine, and IPL
│   ├── ibm_s360_cpu.sv       — fetch/decode/execute sequencer (M13 core)
│   └── periph/               — pluggable channel peripherals (M14–M15)
│       ├── ibm_s360_dev_mux.sv — N-device channel bus multiplexer
│       ├── ibm_s360_1052.sv    — IBM 1052 printer-keyboard console (0x01F)
│       ├── ibm_s360_2540.sv    — IBM 2540 card reader/punch (0x00C/0x00D)
│       ├── ibm_s360_1403.sv    — IBM 1403 line printer with carriage control (0x00E)
│       ├── ibm_s360_2311.sv    — IBM 2311 CKD disk / 2841 control unit (0x190)
│       └── ibm_s360_2400.sv    — IBM 2400 AWS magnetic tape / 2803 control unit (0x180)
├── tb/
│   ├── tb_ibm_s360_cpu.sv    — self-checking CPU + channel testbench
│   └── tb_ibm_s360_periph.sv — integrated CPU + channel + peripheral + Disk/Tape IPL testbench
├── formal/                   — ALU, addr, PSW, FPU, channel, peripheral, 2400, and core properties
├── plans/                    — implementation plan, test plan, formal plan
├── scripts/                  — lint, simulation, formal, synthesis entry points
└── report/                   — dated evidence reports
```

## Running the checks

All tools run from the project Docker image, from the repository root:

```sh
docker run --rm -v "$PWD":/work -w /work ai-hw-engineer:latest \
    sh design/ibm_system360/scripts/run_all.sh
```

Individual entry points:

```sh
sh design/ibm_system360/scripts/run_lint.sh     # Verilator -Wall
sh design/ibm_system360/scripts/run_sim.sh      # self-checking simulation
sh design/ibm_system360/scripts/run_formal.sh   # SymbiYosys jobs
sh design/ibm_system360/scripts/run_synth.sh    # Yosys synthesis smoke test
```

The scripts expect `verilator`, `yosys` and `sby` on `PATH`, as provided by the
image; results and logs land in the ignored `design/ibm_system360/work/` tree.

### Differential check against an independent emulator

`tools/oracle/run_diff.py` runs the same program images on this RTL and on an
independent System/360 emulator and compares registers, PSW fields and storage.
It runs on the host (needs `python3` and `node`) and uses the project image for
the RTL side:

```sh
python design/ibm_system360/tools/oracle/run_diff.py
```

The emulator is **not** in this repository: it is fetched into the ignored
`work/` tree and located through `ORACLE_ROOT`; URL, commit and licence status
are in [spec/sources.md](spec/sources.md). Results:
[report/2026-11-22-oracle-differential.md](report/2026-11-22-oracle-differential.md).

## Sources

The architecture in this folder is derived from IBM System/360 Principles of
Operation, form A22-6821-7 (eighth edition, September 1968 reprint of
A22-6821-6 with Technical Newsletter changes), held by bitsavers. Every
statement in [spec/spec.md](spec/spec.md) carries a page reference to that
manual; the ledger, hashes, licensing notes and the list of not-yet-located
sources are in [spec/sources.md](spec/sources.md).

No IBM code, microcode or copyrighted program is redistributed by this folder:
the testbench contains a hand-assembled program written for this project, and
the only external artifact used during development is the public PDF of the
Principles of Operation, which is read from the network and never committed.
