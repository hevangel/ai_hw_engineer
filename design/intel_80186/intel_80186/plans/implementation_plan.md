# Intel 80186 Implementation Plan

Reference specification: [spec/spec.md](../spec/spec.md). All RTL is original, synthesizable SystemVerilog (IEEE 1800-2017) authored solely from Intel documentation before testbench integration.

## Architecture Partition

Modules under `design/intel_80186/intel_80186/src/` are shared directly by `intel_80188` without duplication:

1. **`intel_80186_pkg.sv`**: Architectural enums, PCB offset constants, reset constants, interrupt vector table IDs, and BIU-to-peripheral/EU bus structs.
2. **`intel_80186_alu.sv`**, **`intel_80186_shift.sv`**, **`intel_80186_muldiv.sv`**: Datapath helpers supporting 8/16-bit arithmetic, BCD, 5-bit masked shifts/rotates (`/6 = SHL`, `count == 0` no-op), 3-operand immediate `IMUL`, and restoring `DIV`/`IDIV` with `-128`/`-32768` quotient support.
3. **`intel_80186_eu.sv`**: Execution Unit with all 8086 instructions + 10 new 80186 instruction groups, Type 5 (`BOUND`), Type 6 (`#UD`), Type 7 (`ESC` with `RELREG.ET` and segment-prefix IP), first-prefix `REP` interrupt restart, `LOCK#` data-cycle signaling, and Master/Cascade/Slave PIC interrupt acknowledge handshake.
4. **`intel_80186_clkgen.sv`**: `X1/2` `CLKOUT` divider and synchronous `clk_en` generator, `RES#` synchronizer, `ARDY`/`SRDY` combiner, and reset `RD#/QSMD#` strap latch.
5. **`intel_80186_cs.sv`**: `UMCS`, `LMCS`, `MMCS`, `MPCS`, `PACS` address comparators, 0–3 wait-state generator with `R2` external `READY` override, `PCS5/6` vs latched `A1/A2` mux, and CPU/DMA/HOLD support.
6. **`intel_80186_timers.sv`**: Three 16-bit timers (`T0`, `T1`, `T2`), `CLKOUT/4` internal base, `EN/INH` write gating, dual Maxcount A/B (`ALT`/`RIU`), external clock/gate/retrigger (`TMR IN`), Timer 2 prescale & `TDRQ`, and `TMR OUT 0/1`.
7. **`intel_80186_dma.sv`**: Parameterized (`BUS_16BIT`) 2-channel DMA engine with 20-bit pointers, fetch-then-deposit cycles, odd-address split words on 80186 (byte-only on 80188), `DRQ`/`TDRQ` sync, channel priority/alternation, `TC` termination & IRQ, and `DHLTH` halt.
8. **`intel_80186_pic.sv`**: Dual-mode PIC implementing Master Mode (`22h–3Eh`, cascade `INT2/INTA0#` and `INT3/INTA1#`, `SFNM`, `POLL`/`POLLSTS`, timer sub-priority T0>T1>T2) and Slave / iRMX 86 Mode (`20h–3Eh`, `INTVEC`, `INT3/IRQ`, `INT1/SELECT`, `INT2/INTA#`).
9. **`intel_80186_pcb.sv`**: Holds `RELREG` (`FEh`), decodes internal 256-byte I/O or Memory PCB hits (CPU only), and muxes register read/write strokes across peripherals.
10. **`intel_80186_biu.sv`**: Native 16-bit 80186 BIU (6-byte prefetch queue, `T1..T4/Tw/Ti` FSM, CPU/DMA/prefetch arbitration, external mirroring of 0-wait PCB cycles, `S6` DMA tag, `BHE#/S7`, `ALE/QS0`, `WR#/QS1`, `HOLD/HLDA`, `LOCK#`, `INTA0#/INTA1#`).
11. **`intel_80186_chip.sv`**: Native 68-pin top-level integrating all blocks with single `clk` (`x1_i`) + `clk_en` clocking.

## Milestones

- M1: Specifications, implementation/verification/formal plans signed off before RTL.
- M2: `intel_80186_pkg`, datapath units, EU, and peripheral blocks implemented and formal-clean (`bmc`/`prove`/`cover`).
- M3: `intel_80186_biu` + `intel_80186_chip` integrated, lint-clean (`verilator --lint-only -Wall`), Xezim UVM passing.
- M4: Independent-oracle hardware vectors (`SingleStepTests/8086` + `SingleStepTests/80286`) + directed delta/peripheral/native suites passing.
- M5: Historical MS-DOS 1.25 `DEBUG.COM` + 80186 embedded firmware regressions passing on native pins; Yosys synthesis clean.
