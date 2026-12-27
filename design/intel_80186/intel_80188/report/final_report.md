# Intel 80188 Verification Report

## Summary

The native 68-pin `intel_80188_chip` (8-bit external data bus `AD7:0`, non-multiplexed `A15:8`, `S7=1`, 4-byte prefetch queue, 2-cycle external word split, atomic 16-bit PCB accesses, and byte-only DMA via `BUS_16BIT=0`) reuses all shared EU and integrated-peripheral RTL from `../intel_80186/src/` with zero duplication. It passed lint, formal verification, native pin-level peripheral verification, self-checking boot firmware, unchanged Microsoft MS-DOS 1.25 `DEBUG.COM`, Xezim UVM simulation, and Yosys generic synthesis.

## Verification Results

| Gate | Command / Suite | Result |
| --- | --- | --- |
| Verilator lint | `scripts/run_lint.sh` (`verilator --lint-only -Wall --top-module intel_80188_chip`) | PASS (`Verilator 5.054`, 0.441 s) |
| Formal (SBY) | `scripts/run_formal.sh` (`intel_80188_biu.sby`) | PASS (`bmc`, `prove`, `cover` all `DONE (PASS, rc=0)`) |
| Native peripherals | `scripts/run_peripherals.sh` (`--peripherals`, `-DCHIP_80188`) | PASS (reset/CLKOUT=`X1/2`, `QSMD#`, 2-cycle aligned word split, `S7=1`, `UCS#`, `HOLD`/`HLDA` tri-state, `ARDY`/`SRDY` wait states, byte-only DMA0 even with `B/W=1`) |
| Boot firmware | `scripts/run_peripherals.sh` (`--monitor monitor_80186.bin`) | PASS (`sig=0x1860`, PH1–PH8: `RELREG`, 80186 ISA, CS/wait states, Timers 0/1/2, DMA0/1, PIC Master/Cascade/`SFNM`/iRMX Slave, `HOLD`/`HLDA`, `LOCK#`) |
| Real software | `scripts/run_software.sh` (MS-DOS 1.25 `DEBUG.COM`) | PASS: **31,542** RTL instructions, **1,239** INT services (`r`, `e 100 b8 34 12 40 90`, `u 100 104`, `t`, `t`, `t`, `r`, `q`) |
| Xezim UVM | `scripts/run_sim.sh` (`xezim 0.11.7`) | PASS: **8/8** scenarios (including `byte_split_word` and `reset_ucs_s7`), `UVM_ERROR : 0`, `UVM_FATAL : 0` |
| Yosys synthesis | `scripts/run_synth.sh` (`proc; opt; memory; opt; check -assert`) | PASS: 0 `$dlatch` inferred (`$paramod\intel_80186_dma\BUS_16BIT=1'0`, 8 submodules, 158 local wires / 60 ports) |

## Bugs Found & Fixed During Pin-Level Verification

- Fixed the same `T4` DMA back-to-back race in `intel_80188_biu.sv` (gating DMA arbitration with `!((phase == T4) && cycle_is_dma)`) and inherited the `dma_irq_pulse_o` fix from shared `../intel_80186/src/intel_80186_dma.sv`.

## Known Limitations

- Shares the EU formal and independent-oracle vector qualification of `../intel_80186/` (`59,597` 8086 + `8,974` 80286 real-mode captures + `39` delta checks).
- Cycle-exact NMOS microcode timing and analog/electrical characteristics are outside the RTL contract (`spec/spec.md`).
