# Intel 80188 Verification Plan

`scripts/run_all.sh` executes strict lint, formal proofs (`intel_80188_biu`), Xezim UVM, native 8-bit bus & peripheral checks, MS-DOS 1.25 `DEBUG.COM` + 80186/80188 embedded firmware regressions, and Yosys synthesis.

## 1. 80188 Native Bus & Peripheral Checks (`tb_peripherals_80188`)
- Verifies `AD7:0` multiplexing vs non-multiplexed `A15:8` remaining stable across `T1..T4` (floating during `HOLD` and `RESET`).
- Verifies `s7_o == 1'b1` during active/idle bus ownership and high-Z on `HOLD`/`RESET`.
- Verifies 4-byte prefetch queue occupancy, 1-byte code fills, taken-branch/interrupt flushes, and `QSMD` Queue Status (`QS1:0`) transitions.
- Verifies 2-cycle external byte serialization for 16-bit CPU memory/stack/I/O transfers, odd-address CPU words, inter-byte `HOLD`/`DMA` deferral, and atomic 16-bit internal PCB writes (`RELREG`, `UMCS`, etc.) + single-shot `POLL` reads across 2 external byte cycles.
- Verifies **byte-only DMA** even when `DxCON.B/W == 1` (single-byte transfers, pointer step `±1` rather than `±2`, `S6=1` during DMA, `DHLTH` halt on NMI).
- Verifies shared peripherals (Clock Gen, `UMCS`/`LMCS`/`MCS`/`PCS` chip selects & wait states, Timers `0/1/2`, PIC Master + Cascade + Slave/iRMX 86 modes) through the 8-bit external pins.

## 2. Historical Software & UVM & Synthesis
- Unchanged MS-DOS 1.25 `DEBUG.COM` session (`r`, `e`, `u`, `t`, `t`, `t`, `r`, `q`) running natively on `intel_80188_chip` pins.
- Embedded 80186/80188 self-test firmware ROM booted from `FFFF0h` verifying CS, PCB relocation, Timers, DMA, PIC, and all 10 new instructions on the 8-bit bus.
- Xezim UVM (`run_sim.sh`) checking `AD7:0`/`A15:8`/`S7`, 2-cycle word split, wait states, and `UVM_ERROR: 0`.
- Yosys synthesis (`run_synth.sh`) on `intel_80188_biu` and `intel_80188_chip`.
