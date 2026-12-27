# Intel 80186 Verification Plan

`scripts/run_all.sh` executes the complete verification pipeline end-to-end inside `hevangel/ai-hw-engineer:latest` and fails on any nonzero exit, missing check marker, or hash mismatch.

## 1. Lint & Structural Integrity
- `verilator --lint-only -Wall --top-module intel_80186_chip`: zero warnings and zero errors across all shared RTL modules.

## 2. Independent-Oracle CPU Instruction Verification
- **8086 Corpus (`SingleStepTests/8086`, pinned commit `e71c68d215a6bb8c356bd4cb3842de3bef345ca9`):**
  - Verifies shared x86 instructions across registers, memory, ordered byte writes, and exact post-instruction IP + next-`NOP` execution.
  - Excludes ONLY documented 80186 architectural differences (`0Fh`, `60h–6Fh`, `C0h/C1h/C8h/C9h`, `F1h`, `D0h–D3h /6` SETMO, `D2h/D3h` with `CL >= 32`, `IDIV` `-128`/`-32768`, `FEh /2–/7`, `FFh /7`, and `8Eh` invalid `CS`). Skip reasons are tallied explicitly in output logs and reports.
- **80286 Real-Mode Hardware Captures (`SingleStepTests/80286`, pinned commit `9cfe9fa10a10738dc41c9c3f7c3402ec052d6642`):**
  - Supplies independent hardware ground truth for all 10 new 80186 instructions and 5-bit masked shifts: `60h`, `61h`, `62h`, `68h`, `69h`, `6Ah`, `6Bh`, `6Ch`, `6Dh`, `6Eh`, `6Fh`, `C0h.0–7`, `C1h.0–7`, `C8h`, `C9h`, `D2h.0–7`, `D3h.0–7`.
  - Masks ONLY `FLAGS[15:12]` comparison (while asserting DUT `FLAGS[15:12] == 4'hF`), skips 286-only >1 MiB/segment-limit triggers and fault-style `BOUND` restart IPs (testing 80186 post-instruction `BOUND` return IP directly in `--delta`).
- **Directed 80186 Delta Suite (`--delta`):**
  - `PUSH SP` pushes `SP - 2`; `PUSHA` pushes pre-`PUSHA` `SP`; `POPA`; `ENTER` (`level = 0, 1, 2, 5, 31, 32, 33`); `LEAVE`; `BOUND` (in-bounds, low/high fail INT 5 post-IP, `mod==3` `#UD`); `IMUL imm8/imm16`; `INS`/`OUTS` + `REP` + segment override rules; masked shifts (`0, 1, 15, 31, 32, 33, 255`) + `/6 == SHL`; `IDIV` `-128`/`-32768`; `#UD` Type 6 (`0Fh, 63h–67h, F1h, FEh/2..7, FFh/7, 8Eh /1`); `ESC` trap Type 7 (`RELREG[15]=1` with & without segment prefix vs `ET=0`); interrupted multi-prefix `REP` restoring first prefix IP; `LOCK#` data-cycle timing.

## 3. Native Bus & Integrated Peripheral Verification (`tb_peripherals`)
Drives the native 68-pin chip interface (`x1_i`, `res_n_i`, `ad_i`, `ardy_i`, `srdy_i`, `hold_i`, `nmi_i`, `int_i`, `drq_i`, `tmr_in_i`, `rd_qsmd_n_i`) directly:
- **Clock/Reset/Ready:** `CLKOUT = X1/2`, synchronized `RESET`, `SRDY` and `ARDY` wait states, `QSMD` Queue Status outputs (`QS1:0`).
- **PCB & CS/Wait States:** `RELREG` reset (`20FFh`), relocation between I/O and Memory spaces, 0-wait external bus mirroring ignoring external data/`READY`; `UMCS` reset `FFFBh`, `LMCS` (1K–256K), `MMCS`+`MPCS` (`MCS0#–3#` across 8K–512K), `PACS`+`MPCS` (`PCS0#–6#` in I/O and Mem, `EX=0` latched `A1/A2`), wait states `0..3` with/without `R2` READY bypass, DMA activation of CS, and CS retention during `HOLD`.
- **Timers 0/1/2:** `CLKOUT/4`, `EN`/`INH` write gating, single-shot vs `CONT`, `ALT` reset=`1` + `RIU` dual-duty `TMR OUT`, external `TMR IN` clock, `RTG` gate vs retrigger, Timer 2 prescaling (`P=1`), `MAXA=0` (65536), `MC` stickiness & clear, Type `8/18/19` IRQs, Timer 2->DMA `TDRQ`.
- **DMA Channels 0/1:** Mem<->Mem, Mem<->I/O, I/O<->I/O, byte & word including odd-address 2-cycle word splits, pointer inc/dec/constant, `TC` termination & `INT` completion IRQ (`0Ah`/`0Bh`), unsync / `DRQ` source-sync / `DRQ` dest-sync / `TDRQ`, channel priority & alternation, `CHG/NOCHG` gating, `S6=1` during DMA T2–T4 (`0` during CPU), and NMI->`INTSTS.DHLTH` halting DMA until cleared.
- **PIC Master & Slave Modes:** Masking (`IMASK` <-> `*CON.MSK`), `PRIMSK`, `INSERV`, `REQST`, `INTSTS`, specific & non-specific `EOI`, destructive `POLL` vs non-destructive `POLLSTS`, edge/level `LTM`, timer tie-break (`T0 > T1 > T2`), Cascade (`I0CON.C` / `I1CON.C` driving `INTA0#`/`INTA1#` locked cycles) & `SFNM`; Slave / iRMX 86 mode (`RELREG[14]=1`, `INTVEC`, priority-level `EOI`, `INT3/IRQ`, `INT1/SELECT`, `INT2/INTA#`, `INT0` CPU interrupt).
- **Bus Arbitration:** `HOLD`/`HLDA` tri-state checks while holding `ALE`/`CS`, `LOCK#` deferral of `HOLD` & DMA.

## 4. Historical Software & Embedded Firmware Regression
- **MS-DOS 1.25 `DEBUG.COM` (MIT-licensed, SHA-256 `217b59ff054a238ace99c51831e227c9edfe0c0c6925a51c99a2d0c6107402ef`):** Run unchanged interactive session (`r`, `e`, `u`, `t`, `t`, `t`, `r`, `q`) through `intel_80186_chip` pins.
- **Embedded 80186 Self-Test Firmware ROM (`tb/firmware/monitor_80186.py`):** Boots at `FFFF0h` under reset `UMCS=FFFBh`, configures `UCS#`/`LCS#`/`PACS`/`MMCS`/`MPCS`, relocates PCB, executes all 10 new 80186 instructions, programs Timer 0 + DMA 0 + PIC Master interrupts, and checks exact instruction boundaries and final SRAM results.

## 5. UVM & Formal & Synthesis
- **UVM (`xezim --sv2017 --error-exit`):** Dedicated driver, scoreboard, and coverage suite exercising reset, branches, new 80186 instructions, and PCB I/O/memory transactions (`UVM_ERROR: 0`, `UVM_FATAL: 0`).
- **Formal (`scripts/run_formal.sh`):** SymbiYosys `bmc`, `prove`, and non-vacuous `cover` across ALU, shifter, CS, Timers, DMA, PIC, BIU, and bounded EU properties.
- **Synthesis (`scripts/run_synth.sh`):** Yosys generic synthesis (`hierarchy -check`, `check -assert`, `stat`) on `intel_80186_eu` and `intel_80186_chip` with zero latches/errors.
