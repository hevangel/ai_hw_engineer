# Verification report: Intel 80386 core, milestones M1–M10

Date: 2026-11-30 (M1: 2026-11-27; M1–M8: 2026-11-29). Canonical issue: [hevangel/ai_engineer#116](https://github.com/hevangel/ai_engineer/issues/116).

## Summary

| Gate | Result |
| --- | --- |
| Lint (`verilator --lint-only -Wall`) | pass for the core, `intel_80386dx` and `intel_80386sx` |
| Physical-capture replay (SingleStepTests/80386 `459d49fb`, `v1_ex_real_mode`, 941 files) | **1,758,690 pass, 0 fail** (0 open), 9 waived, 1 upstream-revoked |
| Original software in lockstep with a Bochs 386 trace | **537.7M instructions, 0 mismatches** over 17 scenarios: BIOS and FreeDOS boot; HIMEMX + JEMM386 (protected mode, paging, V86); CWSDPMI + NASM (32-bit protected mode, task switches); FPUTEST, FPUENV + Lua on a concurrent 80387 through the native protocol (an 80387SX at the pins on the 386SX); MFTEST (#MF, against Bochs at CPU level 4); DRTEST, PMDBG, V86DBG, PMPATHS and DEBUG.COM (breakpoints and single step in real mode, ring 0, ring 3 and V86; call gates, conforming and expand-down segments, 286 TSS, task gate, double fault) |
| Same software at the pins through the 386DX and 386SX bus units, with the prefetch queue | Every scenario on both chips except the DPMI runs: 0 mismatches and 0 read-integrity errors over 720.8M bus cycles, with random wait states, 235.5M BS16# cycles and 107.9M NA#-pipelined cycles (48.5M of them across transactions) |
| Directed LOADALL bench (`scripts/run_loadall.sh`) | 100/100 checks (real and protected-mode tables) |
| x87 regressions after the shared-controller fixes | 80387 host differential 92,028/92,028 and 864,590 directed checks (gate seed; 920,028 and 2,300,028 on the long seeds); 8087 246,729 and 80287 246,934 checks pass |
| Formal: divider (W = 4) prove + cover | pass (M1; unchanged since) |
| Synthesis (Yosys 0.69, `synth -noshare`) | pass; core 138,916 generic cells, DX bus 1,534, SX bus 1,380, prefetch queue 3,083 |

This report covers milestones M1–M10:

- real, protected, paged and V86 operation;
- debug facilities, including at CPL 3 and in V86 mode, and LOADALL;
- the DX and SX bus units with NA# pipelining within and across transactions, fed by a 16-byte prefetch queue;
- an 80387 attached through the native protocol: I/O cycles at 800000F8h/800000FCh, PEREQ, BUSY#, ERROR# and exception 16.

It does not cover bus timing against a physical part, so it is not acceptance of issue #116 as a whole.

## Reproduction

The commands below run from `design/intel_80386/intel_80386dx`.

```sh
sh scripts/run_lint.sh
SST386_DIR=/path/to/SingleStepTests-80386 sh scripts/run_vectors.sh
sh sw/bochs/build_bochs.sh          # trace oracle: Bochs 2.8 + rtltrace, cpu-level 3
sh sw/disks/fetch_freedos.sh        # pinned FreeDOS 1.3 inputs (SHA-256 checked)
JOBS=3 sh scripts/run_software.sh   # lockstep scenarios, results in work/software/
JOBS=4 sh scripts/run_coverage.sh   # code coverage, results in work/cov/summary.txt
sh scripts/run_synth.sh
```

Tools in this session: Verilator 5.020 for the benches; Yosys 0.69 (native) for synthesis; Bochs 2.8 (`REL_2_8_FINAL`) patched with `sw/bochs/rtltrace.patch`.

## Software gate: lockstep with a Bochs 386 trace

### Oracle

- **Emulator.** Bochs 2.8 (`REL_2_8_FINAL`), configured as an 80386 (`--enable-cpu-level=3`, no x86-64), with the legacy (ISA, 16-bit) Bochs BIOS and the LGPL VGA BIOS. Bochs is an independent x86 implementation; no RTL code or test data came from it.
- **Patch.** `sw/bochs/rtltrace.patch` adds an instrumentation module and routes every CPU memory access, including page walks and read-modify-write write-backs, to it with its data.
- **Determinism.** `clock: sync=none` with a fixed `time0` makes every run identical.
- **Software.** Unmodified binaries from the FreeDOS 1.3 repository, pinned by SHA-256 in `sw/disks/fetch_freedos.sh`:
  - FreeDOS 1.3 (kernel, FreeCOM) and FreeDOS DEBUG;
  - HIMEMX 3.38 and JEMM386 5.84 (which runs DOS in V86 mode under paging);
  - CWSDPMI, NASM 2.16 and Lua 5.4.7 (DJGPP 32-bit protected-mode programs; Lua's arithmetic runs on the 80387).

  Two directed programs written for the bench run alongside them, also checked against the oracle:
  - `FPUTEST.COM`: every x87 format, arithmetic, transcendentals, constants under each rounding mode, and environment and save images;
  - `DRTEST.COM`: instruction, write and read/write breakpoints, single step, and DR7.GD in real mode;
  - `PMDBG.COM`: the same facilities in 32-bit protected mode with its own GDT, IDT and TSSs. Its handler sets RF in the 32-bit frame; it also takes a write trap, single-steps, and switches to a task whose TSS has the T bit set.
- **80387.** Every model runs with an 80387 attached (`tb/i386_sys.sv`). The trace carries Bochs's FPU state after every instruction (control, status and tag words, pointers, R0–R7). The bench compares the control and status words, the empty/non-empty tags and the registers. `sw/disks/build_disk.sh` builds one boot floppy per scenario. Its `FDAUTO.BAT` runs the programs and ends with `SHUTDOWN.COM`, which writes `Shutdown` to Bochs's port 8900h.
- **Run length.** The `-skip` scenarios start tracing just before the first protected-mode code. The trace then begins with the full state and a memory image.

### Results

Results of `JOBS=3 sh scripts/run_software.sh` with the final RTL (`work/software/results.txt`). Every model has an 80387 attached through the native protocol (A19). The pin-level models fetch through the prefetch queue (Q1–Q4).

| Scenario | Software | Model | Instructions compared | Mismatches | HW interrupts | Events | A/D-only (TLB) | Bus cycles (BS16#; NA#-pipelined, across transactions) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `dos-core` | Bochs BIOS POST from reset, FreeDOS boot, VER, DIR | core | 29,278,746 | **0** | 358 | — | 0 | — |
| `dos-dx` | same | 386DX pins | 29,278,746 | **0** | 358 | — | 0 | 80,819,345 (55,732,173; 4,861,651, 4,838,271) |
| `dos-sx` | same | 386SX pins | 29,278,746 | **0** | 358 | — | 0 | 87,856,607 (—; 18,091,849, 5,802,119) |
| `jemm-core-skip` | HIMEMX, JEMM386 (protected mode, paging, V86), MEM, DIR under V86, to shutdown | core | 14,263,276 | **0** | 111 | 576 #GP (V86 monitor) | 274 | — |
| `jemm-dx-skip` | same | 386DX pins | 14,263,276 | **0** | 111 | 576 #GP | 274 | 40,914,977 (28,123,986; 2,422,696, 2,402,026) |
| `jemm-sx-skip` | same (15 MB machine, from instruction 15M) | 386SX pins | 19,156,977 | **0** | 150 | 576 #GP | 274 | 60,949,477 (—; 12,754,078, 3,900,423) |
| `dpmi-core-skip` | CWSDPMI (task switches, 32-bit ring 3, paging), NASM | core | 99,999,999 (cap) | **0** | 506 | 331 #PF | 4 | — |
| `jemmdpmi-core-skip` | JEMM386 + CWSDPMI through VCPI, NASM | core | 99,999,999 (cap) | **0** | 508 | 572 #GP, 329 #PF | 1 | — |
| `fpu-core-skip` | FPUTEST, FPUENV (FSTENV/FSAVE images in all four formats), Lua 5.4 (DJGPP) under CWSDPMI, to shutdown | core + 80387 | 54,087,556 | **0** | 359 | 76,861 ESC/WAIT, 14 #NM, 158 #PF | 5 | — |
| `fpu-dx-skip` | same | 386DX pins + 80387 | 54,087,556 | **0** | 359 | same | 5 | 172,622,168 (138,409,338; 11,971,793, 11,935,122) |
| `fpu-sx-skip` | same (15 MB machine, from instruction 15M) | 386SX pins + 80387SX | 63,887,552 | **0** | 433 | same | 5 | 208,595,270 (—; 45,628,678, 14,932,099) |
| `debug-core-skip` | DRTEST (real mode), PMDBG (ring 0), V86DBG (ring 3 and V86), PMPATHS (call gates, conforming code, expand-down limits, 286 TSS and task gate, double fault), DEBUG.COM `T 6` and `G` | core | 4,557,777 | **0** | 39 | 31 #DB, 3 #GP, 17 ESC/WAIT | 0 | — |
| `debug-dx-skip` | same | 386DX pins | 4,557,777 | **0** | 39 | same | 0 | 13,009,068 (9,464,201; 817,591, 812,468) |
| `debug-sx-skip` | same (from instruction 15M) | 386SX pins + 80387SX | 14,557,777 | **0** | 118 | 45 #DB, 3 #GP | 0 | 45,547,895 (—; 9,756,278, 3,191,000) |
| `mf-core-skip` | MFTEST: unmasked x87 exceptions with CR0.NE = 1 and ERROR# wired; Bochs at CPU level 4 | core + 80387 | 2,150,960 | **0** | 21 | 3 #MF, 43 ESC/WAIT | 0 | — |
| `mf-dx-skip` | same | 386DX pins + 80387 | 2,150,960 | **0** | 21 | same | 0 | 6,304,836 (4,656,665; 410,686, 408,829) |
| `mf-sx-skip` | same | 386SX pins + 80387SX | 2,150,960 | **0** | 21 | same | 0 | 6,744,336 (—; 1,458,351, 480,775) |

**Totals:**

- **Instructions:** 537,708,640 compared, 0 mismatches.
- **Bus cycles:** 723,363,979 at the pins:
  - 236,386,363 BS16# cycles on the DX;
  - 108,173,651 NA#-pipelined cycles, 48,703,132 of them pipelined across transactions (a prefetch address issued in T2 of the previous transaction's last cycle).
- **Read integrity:** the pin-level bench checks every core read against the memory model; there were 0 errors in all 11 pin-level runs.
- **Undefined-flag resyncs:** `jemmdpmi-core-skip` had 329 steps where only architecturally undefined flags differed; these were resynchronised.
- **Transcendental tolerance class:** 11 steps per FPU run (FPUTEST), at most 2,463 ULP from Bochs.
- **#MF runs:** `--ignore 34:60000020` masks one field in the trace comparison. Bochs at level 4 reports CR0.CD/NW (bits 29–30) and ET (bit 5), which a 386 does not have.

**Run lengths:**

- **DPMI runs.** The DPMI scenarios are ~320M instructions to shutdown (CWSDPMI retries its swap file on the floppy). They were traced for their first 100M after the skip point.
- **Other runs.** Every other run was traced to the shutdown at the end of its batch file.

### Native coprocessor, prefetch queue and debug at CPL 3/V86 (M9, M10)

- **Native 386–387 protocol.** The core runs ESC instructions as I/O cycles at 800000F8h (opcode word, status) and 800000FCh (operands). The 80387 side (`design/intel_80387/intel_80387dx/src/intel_80387_cpi.sv`) requests operand transfers with PEREQ and runs concurrently with the 386 while BUSY# is low. The bench therefore compares FPU state when BUSY# returns high, not at the instruction boundary.
- **FPU pointers.** The 386 keeps the instruction and operand pointers, as on the real part (A19). It splices them into FSTENV/FSAVE images and reloads them from FLDENV/FRSTOR. FPUENV checks all four image formats (real and protected mode, 16- and 32-bit), including round trips with edited pointers.
- **Exception 16.** With CR0.NE = 1 and ERROR# low, WAIT and the numeric ESC forms raise #MF; the control forms (FNINIT, FNCLEX, FNSTSW, FNSTCW, FNSTENV, FNSAVE) do not. MFTEST checks this against Bochs built at CPU level 4, the lowest level that implements #MF. Running it found an x87 defect: status bit B did not mirror ES (failure note `2026-11-30-x87-status-b-bit`).
- **Prefetch queue.** The DX and SX chip tops have a 16-byte prefetch queue (`src/intel_80386_pfq.sv`, Q1–Q4). It offers the next code address to the bus unit, which issues it with NA# in T2 of the transaction in progress.
- **Debug at CPL 3 and in V86 mode.** V86DBG sets DR0–DR2 breakpoints and the TF single step at ring 3 and in V86 mode. It also checks that MOV from a debug register at CPL 3 raises #GP, and that INT3 goes through a DPL-3 gate. Bochs agrees on every step (A18).

Earlier revisions of these runs (before the debug, 80387 and pipelining work) are superseded by this table.

The bench reloads the trace state after a mismatch, so a mismatch count is the number of differing instructions, not a cascade. Two classes are counted separately and not failed:

- **TLB-dependent accessed/dirty differences.** Bochs walks page tables for code at the end of the previous instruction (prefetch), and its TLB is larger than the core's (A12). Its A/D bit updates therefore fall in other instructions, or do not happen when it hits a stale TLB entry. The class covers only differences confined to bits 5–6 of page-table doublewords.
- **Transcendental results.** F2XM1, FYL2X, FPTAN, FPATAN, FYL2XP1, FSIN, FCOS and FSINCOS results are counted when they are within 65,536 ULP of Bochs, together with C1. Bochs's transcendentals are less accurate than the 80387 model: the largest difference seen (2,463 ULP, from FPTAN/FPATAN in FPUTEST) is Bochs's error, while the RTL is within 4 ULP of the host x87 over 40,008 cases (`design/intel_80387`).

Reset state: the RTL comes out of reset with the datasheet values. Seven fields differ from Bochs's reset state; the trace state is loaded after the comparison:

- EDX = 0303h (component ID) against 0;
- CS cache attribute;
- CR0 = 0 against 7FFFFFF0h;
- IDTR limit 03FFh against FFFFh;
- the TR valid bit;
- DR6 bit 12;
- DR7 = 0400h.

None is settled by a physical capture.

### Defects and behaviour found by the software runs

| # | Finding | Change | Evidence |
| --- | --- | --- | --- |
| 1 | **Escaped M1 defect:** MOV CRn/DRn decoded the direction from opcode bit 0 and the DR select from bit 1, swapped. Every MOV CR0/CR3 write was lost | Decode fixed (failure note `2026-11-29-i386-mov-cr-direction.md`) | JEMM386 `0F 22 C0` |
| 2 | Instruction fetch in protected mode rejected a CS cache still holding its real-mode (data-type) attributes. The 386 checks CS type only when CS is loaded | Check removed | First instruction after JEMM386 sets PE |
| 3 | IRET loading RF = 1 left RF set; the 386 clears RF once the next instruction starts | RF cleared at the instruction boundary (A14) | JEMM386 IRET to V86 |
| 4 | Hardware task switch needed: CWSDPMI switches tasks with `JMP` to a TSS | Implemented: JMP/CALL to TSS and task gate, IDT task gates, IRET with NT, 386 and 286 TSS layouts, busy bits, back link, CR0.TS, #TS on the new task's segments | CWSDPMI `EA 0000 0060` |
| 5 | An interrupted REP string pushes EFLAGS with RF = 1 | RF set when a REP is broken | Ring-0 and ring-3 REP MOVSD under JEMM386 and CWSDPMI |
| 6 | A 32-bit PUSH Sreg writes only the selector word | A4 revised | CWSDPMI ring-3 `PUSH DS` over a nonzero stack word |
| 7 | DR6/DR7 reserved bits: DR6 keeps bits 31–16 and 11–4, DR7 bit 10 reads 1, DR4/DR5 alias DR6/DR7 | Implemented; DR6 resets to FFFF0FF0h as in the 386EX captures | CWSDPMI `MOV DR6/DR7` |
| 8 | Null segment caches: a null load empties the cache; leaving V86 mode and a task switch clear only the valid bit; clearing PE gives CS a data-type cache | As the oracle (A15). Not architecturally visible except through these state fields | JEMM386, CWSDPMI |
| 9 | Reset CS cache had a code type, so real-mode `CS:` writes faulted (caught by the SST gate, 15,631 records) | Reset attribute 93h (failure note `2026-11-29-i386-stale-replay-binary.md`) | SingleStepTests |

| 10 | **Escaped 80387 defects** (shared x87 controller, VARIANT 2): C1 not cleared by numeric instructions; FPREM/FPREM1 overwrote C0/C2/C3 for NaN operands; FLDCW kept reserved control-word bits | Fixed and host-measured (failure note `2026-11-29-x87-c1-fprem-nan-condition-codes.md`) | FPUTEST, Lua |
| 11 | In real mode the 80387 stores linear instruction and operand pointers in its images | The coprocessor port passes linear addresses in real and V86 mode | FPUTEST `FNSTENV` |

Bench defects fixed during the work:

- **REP interrupt timing:** INTR and the REP stop are sampled before ECX decrements, so the bench must arm them one iteration early, and INTR must stay latched until acknowledged.
- **Write comparison:** rewriting a byte with its old value is not a difference.

## Oracle

- **Source.** SingleStepTests/80386 v1.0.0 real-mode set, revision `459d49fbe6280e9ed46fee887b58dacd9cb880ab`. Each test was captured twice from a physical **Intel 80386EX** (KU80C386EX33) through ArduinoX86 and accepted only when both captures agreed. The test generator does not use an emulator. This makes it an external artifact, independent of this RTL.
- **Selection.** All 941 files; 1,758,699 records after the one upstream revocation. The file list is committed in `scripts/sst386_real_mode_files.txt`, and the manifest records every file's SHA-256.
- **Compared.** All 20 captured registers (CR0, CR3, eight GPRs, six selectors, EIP, EFLAGS, DR6, DR7) and every captured final memory byte. Any other write that changed memory is rejected. EFLAGS and pushed FLAGS images go through the capture's per-opcode `f_umask`, which masks the documented-undefined flags.
- **Not compared.** Bus cycles, prefetch order and timing: the EX's 16-bit bus and SMM-lengthened timings are not DX evidence. Hidden descriptor state is also not compared, since the real-mode set does not carry it.

## Measured behaviour fixed during this milestone

The first full replay passed 1,739,794 records. Each remaining class was traced to a 386 behaviour that the manual leaves unstated, and fixed as measured. Every fix cites its capture evidence in `spec/spec.md` section 3.3.

- **SIB with index 100b and a nonzero scale** scales the base register.
- **16-bit SHLD/SHRD with count > 16** uses the dest:src:src field (the source refills itself).
- **Shift and rotate OF** follows the final-result rules (MSB⊕CF for left shifts and rotates, MSB⊕MSB−1 for right ones). RCL/RCR with an effective count of zero still update OF. Byte SHL/SHR by 16 or 24 set CF as a shift by 8.
- **POPA** commits each register as it pops. **POPAD on a 16-bit stack** loads ESP[31:16] from the skipped slot. **PUSHA** writes bottom-up.
- **PUSHFD** clears VM, RF and the reserved bits. **32-bit POP Sreg** reads one word and releases a doubleword.
- **Interrupt delivery** reads the vector before pushing the frame.
- **DAS** keeps the low-nibble borrow in CF.
- **LOCK** is valid on 82h. An invalid LOCK raises #UD before the 15-byte #GP.

## Waived records (9)

`scripts/sst386_waivers.json` lists 9 records. One is the double-executed RET described below. The other 8 are taken `66 0F 8x` Jcc instructions whose target (1CF1h) lies inside the instruction itself. Each capture records **no change to any register or memory, EIP included**, although the test ends with an executed HLT, which always advances EIP. No execution of the instruction can produce that state, so these are treated as artifacts of the capture board's HLT injection on the re-fetched word. Each waiver is pinned by its upstream hash.

## Discrepancies resolved (2026-11-30)

The 20 records that were open before this date are all accounted for. No record is open; `scripts/sst386_open.json` is empty, and the gate still fails on any unlisted failure.

| Files | Records | Finding | Resolution |
| --- | --- | --- | --- |
| F6.7, 67 F6.7 | 9 | IDIV r/m8 runs eight shift-and-subtract steps on the magnitudes with an 8-bit partial remainder, so the bit shifted out is lost. Some out-of-range negative quotients therefore give a step quotient of 80h and complete with AL = 80h instead of #DE. The model reproduces all 173 overflow records in these files, the 164 faulting ones included, and predicts all 173 IDIV r/m16 overflow records | Implemented as measured (spec 3.3, D1); 5,000/5,000 records in the two files pass |
| D4 | 10 | AAM 0 sets SF/ZF/PF from AL >> 1 and clears OF/AF/CF before #DE; all 12 `aam 0` records fit (PF = parity of AL[7:1]) | Implemented as measured (spec 3.3, D2); 5,000/5,000 records in D4 and D5 pass |
| C2 | 1 | The return address on the stack is the RET's own address, so the 386EX ran the RET twice before the capture HLT. Every captured register matches two passes (SP 5C46h → 18D8h → D56Ah, EIP C7ACh) | Waived: the replay bench runs one instruction per record (waiver list) |

Bochs, the lockstep oracle, raises #DE for every IDIV r/m8 overflow and leaves the flags alone on AAM 0. A program that reaches D1 or D2 would therefore mismatch in lockstep. None of the 17 scenarios does.

## Unvalidated paths

The physical captures contain no records for these paths. They are checked only against the emulator oracle, or not at all:

- **Emulator oracle only:**
  - 0F01 (the software uses LGDT/LIDT/SMSW/LMSW);
  - 0F00, 0F02/03;
  - 0F06 CLTS;
  - 0F20–23 MOV CR/DR;
  - every protected-mode, paging, V86 and task-switch path.

  The paths no earlier program reached now have directed checks. PMPATHS.COM, in lockstep with Bochs on the core, DX and SX, covers:
  - call gates with parameter copy (386 gate, 2 dwords; 286 gate, 3 words);
  - conforming code segments;
  - expand-down data and stack segments (#GP and #SS);
  - 286 TSS task switches, including a task gate;
  - the double fault.

  `tb/tb_loadall.cpp` covers LOADALL and core-port shutdown (A17, A21); `tb/tb_review.cpp` (`scripts/run_review.sh`) covers IRET task return and NMI unmask, DX BS16# read/write lanes, TF over REP MOVSB, DX/SX LOCK# and HOLD refusal, pin-level shutdown and NMI wake-up, interruptible WAIT/ESC BUSY# waits, TR6/TR7 moves, reset CR0.ET, TSS-in-LDT rejection, and 286 TSS EFLAGS zero-extension. What remains unreached is waived (W1).
- **No check:**
  - LOADALL 0F07 against a physical part or emulator (A17; directed bench only);
  - the reset state against a physical part (A6; directed bench checks CR0.ET).

## Code coverage (2026-12-02)

`scripts/run_coverage.sh` measures Verilator 5.020 code coverage over two kinds of run:
- **Capture replay:** all 1,758,690 passing records, with line, branch and toggle coverage.
- **Lockstep software:** all 17 scenarios, with line and branch coverage only, each capped at its first 2,000,000 traced instructions (`COV_MAX_STEPS`). Toggle coverage is left out here because it makes these runs several times slower.

All 17 capped runs ended with 0 mismatches. The merged database is `work/cov/merged.dat`, with sources annotated with hit counts in `work/cov/annotated/`. `scripts/cov_summary.py` produces the table below.

| Source | Lines | Branches | Toggles (replay only) |
| --- | --- | --- | --- |
| `intel_80386_core.sv` | 1290/1818 (71.0%) | 718/1080 (66.5%) | 2876/5521 (52.1%) |
| `intel_80386_core_pm.svh` (protected-mode sequences) | 309/705 (43.8%) | 142/288 (49.3%) | — |
| `intel_80386_decode.sv` | 146/180 (81.1%) | 59/66 (89.4%) | 449/474 (94.7%) |
| `intel_80386_pkg.sv` | 46/48 (95.8%) | 23/26 (88.5%) | — |
| `intel_80386_divider.sv`, `intel_80386_pfq.sv`, `intel_80386dx_bus.sv`, `intel_80386sx_bus.sv`, `intel_80387sx.sv` | 100% | 95–100% | divider 100% |
| `intel_80387_cpi.sv` | 49/72 (68.1%) | 45/48 (93.8%) | — |
| Shared x87 (`intel_8087*.sv`, `intel_8087_math.svh`) | 393/988 (39.8%) | 347/912 (38.0%) | — |
| **Total** | **2301/3879 (59.3%)** | **1427/2514 (56.8%)** | **3626/6296 (57.6%)** |

Largest uncovered regions:
- **Core, 278 uncovered lines in 99 runs:**
  - bench state-load port entries no bench uses (50 lines; not chip logic);
  - DR7.GD on MOV to or from a debug register;
  - the 0F00 group (SLDT, STR, LLDT, LTR, VERR, VERW) with memory operands;
  - an escape with no coprocessor attached (A8);
  - MOV to CR2 and CR3 from a register;
  - ENTER with nesting level > 0;
  - SGDT and SIDT;
  - LOADALL (covered by the separate `tb_loadall` bench, not by this measurement);
  - BOUND, INTO, HLT;
  - WAIT with MP and TS set (#NM).
- **Protected-mode sequences, 198 lines in 52 runs:**
  - gate push widths for 16-bit gates;
  - far jumps and calls through gates to an inner privilege level;
  - IRET to an outer level and to virtual-8086 mode;
  - segment-load faults (#NP, #SS, #GP on bad selectors);
  - IDT limit faults;
  - task switches through a 286 TSS;
  - #TS reporting.

  JEMM386 runs DOS in virtual-8086 mode, so its full-length runs very likely reach IRET to V86. That was not measured: coverage covers only each scenario's first 2M traced instructions.
- **Shared x87:** the FPU test programs use only part of the instruction set. The transcendental and BCD paths, and most exception-masking combinations, are not run here. The [387DX report](../../../intel_80387/intel_80387dx/report/final_report.md) has the separate 387 evidence.

The capped runs understate what the full-length lockstep runs reach. They are a lower bound and give no completeness claim. The uncovered points are what waiver W1 refers to: `cov_summary.py merged.dat --uncovered intel_80386_core` lists them.

## Waivers

These waivers were granted by the project owner on 2026-11-30. They are not evidence: each one records what stays unverified and why work on #116 goes ahead without it.

| ID | Waived | Scope and reason |
| --- | --- | --- |
| W1 | Protected-mode paths not reached by any traced program or directed test | Item 4 of the 2026-11-30 remaining-work list. The directed tests above close the listed examples. What remains is any path no run reaches, for example: #TS from malformed TSSs; call gates whose parameter copy faults; LDT-based gates; NMI wake-up from shutdown; the pin-level form of the shutdown cycle. The code-coverage measurement (section above) enumerates the uncovered lines. Such paths are checked only if software reaches them under the trace oracle |
| W2 | Physical timing | Item 11. No clock-for-clock comparison with a physical 386: T-state counts, the CLK2 phase, idle states between cycles, HOLD/HLDA arbitration, data cycles pipelined across transactions, and the 387 READYO#/STEN timing (P3, P5). The model is checked functionally at its pins only |

## Formal

- **Divider** (`formal/intel_80386_divider.sby`, W = 4). The prove task passes by induction: quotient×divisor + remainder = dividend and remainder < divisor at every completion. The cover task reaches a quotient above 15 and a maximal remainder.
- **ALU** (`formal/intel_80386_alu.sby`). The cover task passes. The 32-bit prove task under z3 was killed by the container's memory limit before finishing. It has to be rerun under the project image, or decomposed per operand size, before it counts as evidence.
- **Decoder.** A harness over an unconstrained 128-bit window ran z3 out of memory and was removed. The decoder is covered by the replay and the software runs.
- **No formal work on the protected-mode, paging and bus-unit logic** in this milestone. Their memory needs exceed this container, so they are verified by simulation only, as directed for this milestone.

## Synthesis

`scripts/run_synth.sh` (Yosys 0.69, `synth -noshare`, then `check -assert`). No FPGA mapping or timing analysis has been done.

| Top | Result | Generic cells |
| --- | --- | --- |
| `intel_80386_divider` | pass | 497 |
| `intel_80386_decode` | pass | 5,880 |
| `intel_80386dx_bus` | pass | 1,534 |
| `intel_80386sx_bus` | pass | 1,380 |
| `intel_80386_pfq` | pass | 3,083 |
| `intel_80386_core` (with decoder and divider) | pass | 138,916 (including the 32-entry TLB, the 51-doubleword LOADALL buffer and the FPU pointer registers) |


## Audits of 2026-12-23

Issue #601 (x87) and issue #602 (protection), with Verilator 5.055:

| Check | Result |
| --- | --- |
| Blocked x87 stores (`run_x87_traps.sh`), core and 386SX pins | pass |
| Protection cases (`../../i486_reference/scripts/run_privilege.sh i386`) | 164 match, 1 open; 16-bit 79 match; debug and x87 26 match |
| Physical-capture replay | gate passes, 0 open discrepancies |
| LOADALL and review benches | pass |
| Linux 1.2.13 boot | pass, 83,279,872 clocks |

Four protection defects are fixed. A segment fault in a task switch restarted its
own handler. A switch to a V86 task kept the old LDT, and a task switch kept the
local breakpoint enables. IRETD to V86 cut an EIP above FFFFh. The lockstep runs with
Bochs were not repeated, because the emulator build and the disks were not
available. See the failure notes on the
[x87 family](../../../../failure_notes/2026-12-23-x87-intel-table-and-exception-gaps.md)
and on [protection](../../../../failure_notes/2026-12-23-protection-audit.md).

## Bus arbitration (2026-12-27, issue #623)

Updates of Accessed, Dirty and Busy bits are now one locked read and write. No code
fetch runs with `LOCK#` low. Both were wrong before.

| Check | Result |
| --- | --- |
| `../../i486_reference/scripts/run_arbitration.sh 386dx 386sx dlc slc` | all runs pass. Before: 853 descriptor and 1372 page-table updates undone in 1500 loops on the DX |
| Physical-capture replay | 1,758,690 records pass, 0 fail |
| Lint, review, LOADALL, x87 trap and protection cases | pass |
| Linux 1.2.13 boot | pass, 83,083,264 clocks |
| Yosys synthesis | pass, core 124,172 cells |

A page walk that sets a bit has more bus cycles than before. The lockstep runs with Bochs were
not repeated.

The DX now grants HOLD between the two cycles of an unlocked misaligned transfer (231732-005
sec. 3.6, finding 8). The `+split` runs check it. The SX keeps the whole transfer together,
as its datasheet says. Lint, review, the bus unit's synthesis and the Linux boot pass again.
The replay was not repeated, because it drives the core and does not contain the bus unit.

`formal/intel_80386dx_bus.sby` now allows HOLD during a transfer. Its covers pass, and a unit
that splits a BS16# pair fails. The bounded proof found nothing up to step 14 of 30, and did
not finish in 8 minutes. The proof of the old unit did not finish in 20 minutes either.
See the
[failure note](../../../../failure_notes/2026-12-27-x86-second-bus-master.md).

## Limits

- **Function only.** No clock-for-clock timing, no bus-cycle equivalence with a physical part, and no electrical behaviour. The bus units are checked functionally at their pins (lanes, byte enables, splitting, BS16#, wait states, INTA and halt cycles).
- **Second oracle.** The software gate's oracle is an emulator, not a chip. Behaviour where Bochs and a physical 386 could differ is listed as assumptions (A4, A12–A15) and in the reset-state list above. Unlike the 386EX captures, it is not physical evidence.
- **Assumed, not measured:**
  - the 387 opcode-word encoding on the data bus (P1) and the STEN/READYO# timing, which is not modelled;
  - the prefetch-queue policy (Q1–Q4): unlike a 386, the queue is flushed by writes into its window.
- **Oracle gap:** LOADALL has no oracle; it is checked only against the firmware layout (A17).
- **Untraced.** Windows 3.x or another proprietary OS has not been traced; only freely redistributable software was used.
- **Real-mode-only oracle.** The physical-capture oracle remains real-mode only; protected mode, paging and V86 rest on the emulator oracle.
