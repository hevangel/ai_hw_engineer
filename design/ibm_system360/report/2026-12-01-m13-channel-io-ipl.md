# IBM System/360 — M13 Channel I/O, CCWs, I/O Interruptions, and IPL

- Date: 2026-12-01
- Milestone: M13 (Channel I/O `SIO`/`TIO`/`HIO`/`TCH`, CAW/CCW/CSW engine, I/O interruptions, and standalone IPL — 136 -> **140 operations**, 100% of A22-6821-7)
- Owning issues: [ai_engineer#379](https://github.com/hevangel/ai_engineer/issues/379), [ai_engineer#386](https://github.com/hevangel/ai_engineer/issues/386)
- Primary reference: IBM System/360 Principles of Operation, form A22-6821-7 (pp. 15–17, 75–107)
- Independent oracle: `luiscunhacsc/s360-model30-v01` commit `4c379fceda39250fad7385eac15630d99281debf` (`src/core.js` + `src/fp.js`, see [spec/sources.md](../spec/sources.md))

## 1. Summary of changes

M13 implements the IBM System/360 channel subsystem, completing all four privileged channel I/O instructions (`SIO`, `TIO`, `HIO`, `TCH`) — bringing the core to **140 operations** (100% of the A22-6821-7 instruction set) — along with cycle-stealing DMA, full CAW/CCW/CSW execution, I/O interruptions (`0x38`/`0x78`), standalone IPL, and a pluggable byte-stream device adapter bus.

### RTL
- [`src/ibm_s360_defs.svh`](../src/ibm_s360_defs.svh): added `OP_SIO` (`9C`), `OP_TIO` (`9D`), `OP_HIO` (`9E`), `OP_TCH` (`9F`), plus unit status (`US_*`), channel status (`CS_*`), and CCW flag (`CCW_*`) constants.
- [`src/ibm_s360_channel.sv`](../src/ibm_s360_channel.sv): standalone synthesizable channel controller implementing:
  - `SIO` (CAW validation, initial CCW fetch & validation, CC 0/1/2/3), `TIO` (concurrent polling, pending CSW store, ready/UC check), `HIO` (asynchronous halt + `io_halt_req` + CSW), `TCH` (channel 0–6 presence, busy, pending, available).
  - 64-bit CCW execution engine: Write (`01`), Read (`10`), Control (`11`), Sense (`04`), and `TIC` (`x8`), with Data Chaining (`CD`), Command Chaining (`CC`), Suppress Length Indication (`SLI`), Skip (`SKIP`), Program-Controlled Interruption (`PCI`), Status Modifier (`US_SM`) +16 skip, incorrect-length detection (`CS_IL`), and channel storage-key protection (`CS_PROT`).
  - Standalone IPL: implicit `READ` 24 bytes into `0x000000` with `CC|SLI` (key 0), chaining automatically through `0x000008`.
  - Pluggable byte-stream device adapter interface (`io_chan_present`, `io_dev_present`, `io_dev_ready`, `io_dev_addr`, `io_cmd_valid`/`code`, `io_wr_*`, `io_rd_*`, `io_dev_done`/`status`, `io_halt_req`).
- [`src/ibm_s360_cpu.sv`](../src/ibm_s360_cpu.sv): integrated `ibm_s360_channel` with cycle-stealing DMA on the shared storage port, CSW storage at `0x40`, I/O interruptions (`0x38` old PSW / `0x78` new PSW gated by PSW channel masks bits 0–6, waking Wait State), and standalone IPL sequencing (`ipl_req` -> IPL channel program -> device address stored at `0x02` -> IPL PSW loaded from `0x00`).

### Verification & Tooling
- [`tb/tb_ibm_s360_cpu.sv`](../tb/tb_ibm_s360_cpu.sv): attached mock Channel 0 peripheral adapters (`0x00C` multi-record card reader / IPL device and `0x00E` line printer) and added Tests 67–73 (470 total checks):
  - Test 67: `TCH`, `TIO` (available, absent, not-ready `US_UC`), and privileged check (code 2).
  - Test 68: `SIO` Write + Data Chaining (`CD`) + `TIO` polling CSW.
  - Test 69: `SIO` Read + Command Chaining (`CC`) + `TIC` + `SKIP` + Status Modifier (`US_SM`) +16 skip.
  - Test 70: unaligned CAW (`CS_PROG`), initial `TIC` (`CS_PROG`), short read without `SLI` (`CS_IL` + residual), and channel protection check (`CS_PROT` preserving storage).
  - Test 71: `HIO` halting an active channel transfer (`io_halt_req` + CSW).
  - Test 72: I/O interruption (`0x38`/`0x78`) waking Wait State when channel 0 mask (`0x80`) is enabled.
  - Test 73: Standalone IPL from `0x00C` loading a 24-byte IPL record, chaining IPL CCW1 to load a boot program at `0x400`, storing `0x000C` at `0x02`, loading the IPL PSW, and executing the booted code.
- [`formal/ibm_s360_channel_props.sv`](../formal/ibm_s360_channel_props.sv) & [`formal/ibm_s360_channel.sby`](../formal/ibm_s360_channel.sby): standalone SymbiYosys BMC (depth 10) and cover (depth 12) job for `ibm_s360_channel`; added to [`scripts/run_formal.sh`](../scripts/run_formal.sh).
- [`tools/oracle/cases.py`](../tools/oracle/cases.py): added `ch_io_absent` differential case (`SIO`/`TIO`/`HIO`/`TCH` returning CC 3).

## 2. Measured verification results

All tool runs executed in `ai-hw-engineer:latest` (Verilator 5.054, Yosys 0.69, SymbiYosys + Yices / Z3) from the repository worktree root.

| Gate | Command | Result |
|---|---|---|
| RTL & TB lint | `sh design/ibm_system360/scripts/run_lint.sh` | **PASS** — 0 warnings on 8 RTL modules and testbench (`Verilator -Wall`) |
| Directed simulation | `sh design/ibm_system360/scripts/run_sim.sh` | **PASS** — `IBM S360 M13 CORE TESTS PASSED (470 checks)` across Tests 1–73 |
| Synthesis | `sh design/ibm_system360/scripts/run_synth.sh` | **PASS** — `Found and reported 0 problems`, `no latches inferred`; `ibm_s360_cpu`: 5,441 cells, `ibm_s360_channel`: 710 cells, `ibm_s360_fpu`: 463 cells, total hierarchy: 6,707 cells |
| Differential oracle | `ORACLE_ROOT=... python3 design/ibm_system360/tools/oracle/run_diff.py` | **PASS** — **68/68 cases agree** (44 directed including `ch_io_absent` + 24 randomized) |
| Formal: `ibm_s360_alu` | `sby -f ibm_s360_alu.sby bmc` / `cover` | **PASS** (depth 1, Z3) |
| Formal: `ibm_s360_addr` | `sby -f ibm_s360_addr.sby bmc` / `cover` | **PASS** (depth 1, Z3) |
| Formal: `ibm_s360_psw` | `sby -f ibm_s360_psw.sby bmc` / `prove` / `cover` | **PASS** (depth 12 BMC + k-induction proof + 5 covers, Z3) |
| Formal: `ibm_s360_fpu` | `sby -f ibm_s360_fpu.sby bmc` / `cover` | **PASS** (depth 8 BMC, depth 10 cover — all 8 covers, Yices) |
| Formal: `ibm_s360_channel` | `sby -f ibm_s360_channel.sby bmc` / `cover` | **PASS** (depth 10 BMC, depth 12 cover — all 6 covers including SIO, CS_PROG, HIO, DMA write, pending interrupt, IPL, Yices) |

## 3. Defects caught during M13 verification

1. **Combinational protection loop (`Verilator -Wall` `UNOPTFLAT`)**: `ch_mem_we` depended on `!ch_mem_prot_err` while `ch_mem_prot_err` tested `ch_mem_we`. Fixed by adding `ch_mem_is_write` driven independently of `ch_mem_prot_err`.
2. **`TIO`/`TCH` polling dropping a DMA byte (Test 69)**: handling `TIO` in the same `if/else` chain as `case (cstate)` caused a `TIO` poll arriving during `CH_XFER` to skip `CH_XFER` for one cycle while `io_rd_req` stayed high, dropping a byte on `0x00C`. Fixed by executing `TIO`/`TCH` status responses concurrently with the channel DMA FSM.

## 4. Remaining scope and limitations

- The channel subsystem executes one active CCW program and buffers one pending I/O interruption at a time; concurrent multi-subchannel multiplexing and physical peripheral controllers (1052 console, 2540 card reader/punch, 1403 printer, 2400 tape, 2311/2314 DASD) belong to `#404`–`#408` and Model 30 (`#393`).
- Full-CPU formal BMC (`ibm_s360_cpu [bmc]`) remains solver-bounded due to the combined integer divider, BCD multiplier, FPU, and channel state space; module-level formal coverage is provided by the 11 passing standalone formal tasks (`alu`, `addr`, `psw`, `fpu`, `channel`).
- Historical IBM diagnostics and OS boot regression remain tracked in `#441` and `#429`.
