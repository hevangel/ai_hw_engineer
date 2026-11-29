# Verification report: Intel 80386 core, milestones M1–M8

Date: 2026-11-29 (M1: 2026-11-27). Canonical issue: [hevangel/ai_engineer#116](https://github.com/hevangel/ai_engineer/issues/116).

## Summary

| Gate | Result |
| --- | --- |
| Lint (`verilator --lint-only -Wall`) | pass for the core, `intel_80386dx` and `intel_80386sx` |
| Physical-capture replay (SingleStepTests/80386 `459d49fb`, `v1_ex_real_mode`, 941 files) | **1,758,671 pass, 20 fail** (all 20 listed open), 8 waived, 1 upstream-revoked |
| Original software in lockstep with a Bochs 386 trace | **460.3M instructions, 0 mismatches** over 12 scenarios: BIOS and FreeDOS boot; HIMEMX + JEMM386 (protected mode, paging, V86); CWSDPMI + NASM (32-bit protected mode, task switches); FPUTEST + Lua on the 80387; DRTEST, PMDBG and DEBUG.COM (breakpoints, single step) |
| Same software at the pins through the 386DX and 386SX bus units | DOS boot and JEMM386 on both; FPU on the SX; debug on the DX: 0 mismatches over 488.6M bus cycles, with random wait states, 87.7M BS16# cycles and 963,588 NA#-pipelined cycles |
| Directed LOADALL bench (`scripts/run_loadall.sh`) | 100/100 checks (real and protected-mode tables) |
| 80387 regressions after the shared-controller fixes | 80387 host differential 920,028/920,028; 8087 246,729 and 80287 246,934 checks pass |
| Formal: divider (W = 4) prove + cover | pass (M1; unchanged since) |
| Synthesis (Yosys 0.69, `synth -noshare`) | pass; core 104,835 generic cells, DX bus 956, SX bus 787 |

This report covers milestones M1–M8:

- real, protected, paged and V86 operation;
- debug facilities and LOADALL;
- the DX and SX bus units with NA# pipelining;
- an 80387 attached through a transaction-level coprocessor port.

It does not cover the native 386–387 pin protocol or bus timing against a physical part, so it is not acceptance of issue #116 as a whole.

## Reproduction

The commands below run from `design/intel_80386/intel_80386dx`.

```sh
sh scripts/run_lint.sh
SST386_DIR=/path/to/SingleStepTests-80386 sh scripts/run_vectors.sh
sh sw/bochs/build_bochs.sh          # trace oracle: Bochs 2.8 + rtltrace, cpu-level 3
sh sw/disks/fetch_freedos.sh        # pinned FreeDOS 1.3 inputs (SHA-256 checked)
JOBS=3 sh scripts/run_software.sh   # lockstep scenarios, results in work/software/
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

Results of `JOBS=4 sh scripts/run_software.sh` with the final RTL (`work/software/results.txt`). Every model has an 80387 attached.

| Scenario | Software | Model | Instructions compared | Mismatches | HW interrupts | Events | A/D-only (TLB) | Bus cycles (BS16#, NA#-pipelined) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `dos-core` | Bochs BIOS POST from reset, FreeDOS boot, VER, DIR | core | 29,278,746 | **0** | 358 | — | 0 | — |
| `dos-dx` | same | 386DX pins | 29,278,746 | **0** | 358 | — | 0 | 87,767,862 (53,527,335; 23,221) |
| `dos-sx` | same | 386SX pins | 29,278,746 | **0** | 358 | — | 0 | 87,891,531 (—; 67,008) |
| `jemm-core-skip` | HIMEMX, JEMM386 (protected mode, paging, V86), MEM, DIR under V86, to shutdown | core | 14,263,276 | **0** | 111 | 576 #GP (V86 monitor) | 274 | — |
| `jemm-dx-skip` | same | 386DX pins | 14,263,276 | **0** | 111 | 576 #GP | 274 | 43,895,329 (26,579,919; 20,638) |
| `jemm-sx-skip` | same (15 MB machine, from instruction 15M) | 386SX pins | 19,156,977 | **0** | 150 | 576 #GP | 274 | 59,766,954 (—; 375,828) |
| `dpmi-core-skip` | CWSDPMI (task switches, 32-bit ring 3, paging), NASM | core | 99,999,999 (cap) | **0** | 506 | 331 #PF | 4 | — |
| `jemmdpmi-core-skip` | JEMM386 + CWSDPMI through VCPI, NASM | core | 99,999,999 (cap) | **0** | 508 | 572 #GP, 329 #PF | 1 | — |
| `fpu-core-skip` | FPUTEST (x87), Lua 5.4 (DJGPP, 80387 arithmetic) under CWSDPMI, to shutdown | core + 80387 | 53,749,482 | **0** | 354 | 76,818 ESC/WAIT, 15 #NM, 158 #PF | 5 | — |
| `fpu-sx-skip` | same (15 MB machine, from instruction 15M) | 386SX pins + 80387 | 63,549,478 | **0** | 428 | 76,818 ESC/WAIT, 15 #NM, 158 #PF | 5 | 198,039,816 (—; 472,766) |
| `debug-core-skip` | DRTEST (real mode), PMDBG (32-bit protected mode), DEBUG.COM `T 6` and `G` | core | 3,756,650 | **0** | 28 | 15 #DB, 17 ESC/WAIT | 0 | — |
| `debug-dx-skip` | same | 386DX pins | 3,756,650 | **0** | 28 | 15 #DB | 0 | 11,229,684 (7,609,593; 4,127) |

**Totals:**

- **Instructions:** 460,332,025 compared, 0 mismatches.
- **Bus cycles:** 488,591,176 at the pins: 87,716,847 BS16# cycles on the DX and 963,588 NA#-pipelined cycles.
- **Undefined-flag resyncs:** `jemmdpmi-core-skip` had 329 steps where only architecturally undefined flags differed; these were resynchronised.
- **Transcendental tolerance class:** 11 steps (FPUTEST), at most 2,463 ULP from Bochs.

**Run lengths:**

- **DPMI runs.** The DPMI scenarios are ~320M instructions to shutdown (CWSDPMI retries its swap file on the floppy). They were traced for their first 100M after the skip point.
- **Other runs.** Every other run was traced to the shutdown at the end of its batch file.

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

## Waived records (8)

`scripts/sst386_waivers.json` lists 8 records: taken `66 0F 8x` Jcc instructions whose target (1CF1h) lies inside the instruction itself. Each capture records **no change to any register or memory, EIP included**, although the test ends with an executed HLT, which always advances EIP. No execution of the instruction can produce that state, so these are treated as artifacts of the capture board's HLT injection on the re-fetched word. Each waiver is pinned by its upstream hash.

## Open discrepancies (20)

These records are not reproduced. The gate requires the failing set to equal `scripts/sst386_open.json` exactly.

| Files | Records | Observation | Status |
| --- | --- | --- | --- |
| F6.7, 67 F6.7 | 9 | IDIV r/m8 with a true quotient below −128 sometimes completes with AL = 80h and AH = (dividend + 128×divisor) mod 256, without #DE. Example: AX = 648Ch, divisor B7h. Most other negative overflows fault. | Selection rule not derived; needs more samples or a microcode-level model |
| D4 | 10 | AAM 0 raises #DE as expected, but SF/ZF/PF change to "PF only" or "none". The value does not follow from AL, AH or the prior flags. | Source unidentified |
| C2 | 1 | RET imm16 (BC90h) with SS = FFFFh: the captured SP (D56Ah) differs from SP + 2 + imm (18D8h), with EIP equal to the popped word | Unexplained single record |

## Unvalidated paths

The physical captures contain no records for these paths. They are checked only against the emulator oracle, or not at all:

- **Emulator oracle only:**
  - 0F01 (the software uses LGDT/LIDT/SMSW/LMSW);
  - 0F00, 0F02/03;
  - 0F06 CLTS;
  - 0F20–23 MOV CR/DR;
  - every protected-mode, paging, V86 and task-switch path.

  Paths no traced program reached have no check at all. Examples: call gates with parameter copy, 286 TSS layouts, conforming code segments, expand-down segments, and the double-fault and shutdown paths.
- **No check:**
  - ESC D8–DF (A8);
  - LOADALL 0F07 (#UD, which is incorrect for a real 386);
  - LOCK on register forms (A10);
  - the reset state (A6; see the reset-state list in the software gate).

Coverage of the protected-mode paths by the traced software has not been measured instruction by instruction. A coverage count per sequencer step is a planned addition to the bench.

## Formal

- **Divider** (`formal/intel_80386_divider.sby`, W = 4). The prove task passes by induction: quotient×divisor + remainder = dividend and remainder < divisor at every completion. The cover task reaches a quotient above 15 and a maximal remainder.
- **ALU** (`formal/intel_80386_alu.sby`). The cover task passes. The 32-bit prove task under z3 was killed by the container's memory limit before finishing. It has to be rerun under the project image, or decomposed per operand size, before it counts as evidence.
- **Decoder.** A harness over an unconstrained 128-bit window ran z3 out of memory and was removed. The decoder is covered by the replay and the software runs.
- **No formal work on the protected-mode, paging and bus-unit logic** in this milestone. Their memory needs exceed this container, so they are verified by simulation only, as directed for this milestone.

## Synthesis

`scripts/run_synth.sh` (Yosys 0.69, `synth -noshare`, then `check -assert`). No FPGA mapping or timing analysis has been done.

| Top | Result | Generic cells |
| --- | --- | --- |
| `intel_80386_divider` | pass | 433 |
| `intel_80386_decode` | pass | 4,846 |
| `intel_80386dx_bus` | pass | 956 |
| `intel_80386sx_bus` | pass | 787 |
| `intel_80386_core` (with decoder and divider) | pass | 104,835 (about 12,000 flip-flops, including the 32-entry TLB and the 51-doubleword LOADALL buffer) |

The core run took 63 minutes.

## Limits

- **Function only.** No clock-for-clock timing, no bus-cycle equivalence with a physical part, and no electrical behaviour. The bus units are checked functionally at their pins (lanes, byte enables, splitting, BS16#, wait states, INTA and halt cycles). NA# pipelining is not built.
- **Second oracle.** The software gate's oracle is an emulator, not a chip. Behaviour where Bochs and a physical 386 could differ is listed as assumptions (A4, A12–A15) and in the reset-state list above. Unlike the 386EX captures, it is not physical evidence.
- **Not built:**
  - the native 386–387 protocol (PEREQ/BUSY#/ERROR#, I/O cycles at 800000F8h); the coprocessor port is transaction level (A16);
  - cross-transaction address pipelining (the core has no prefetch queue).
- **Oracle gaps:**
  - LOADALL has no oracle; it is checked only against the firmware layout (A17);
  - V86-mode and ring-3 debug paths are untraced (A18).
- **Untraced.** Windows 3.x or another proprietary OS has not been traced; only freely redistributable software was used.
- **Real-mode-only oracle.** The physical-capture oracle remains real-mode only; protected mode, paging and V86 rest on the emulator oracle.
