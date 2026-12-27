# Intel 80186

**First introduced: 1982** (Intel *80C186EC/80C188EC Microprocessor User's Manual*, Order No. `272047-003`, p. 1-1).

High-integration 16-bit x86 embedded processor (iAPX 186, 68-pin package) combining an enhanced 8086 execution unit with an integrated system peripheral block accessed through a relocatable 256-byte Peripheral Control Block (`RELREG` reset `20FFh`, default I/O `FF00h–FFFFh`).

## Why It Is Important

The Intel 80186 integrated the most common discrete support chips of an 8086 system onto a single die — clock/reset/ready generator, programmable chip-select and wait-state unit, three 16-bit timers, two-channel DMA controller, and programmable interrupt controller (Master and iRMX 86 Slave modes) — while adding 10 instruction extensions (`PUSHA`/`POPA`, `ENTER`/`LEAVE`, `BOUND`, `PUSH imm16`/`imm8`, 3-operand immediate `IMUL`, `INS`/`OUTS`, and `C0h`/`C1h` immediate shifts) and 5-bit shift-count masking.

## Architecture & Shared RTL

All shared execution-unit and integrated-peripheral RTL lives in [`src/`](src/) and is reused directly by [`intel_80188`](../intel_80188/README.md) with zero duplication:

- Execution unit: `intel_80186_pkg.sv`, `intel_80186_alu.sv`, `intel_80186_shift.sv`, `intel_80186_muldiv.sv`, `intel_80186_eu.sv`
- Integrated peripherals: `intel_80186_clkgen.sv`, `intel_80186_cs.sv`, `intel_80186_timers.sv`, `intel_80186_dma.sv`, `intel_80186_pic.sv`, `intel_80186_pcb.sv`
- Native 16-bit BIU & top: `intel_80186_biu.sv`, `intel_80186_chip.sv`

## Documents

- Specification: [spec/spec.md](spec/spec.md)
- Implementation plan: [plans/implementation_plan.md](plans/implementation_plan.md)
- Formal plan: [plans/formal_plan.md](plans/formal_plan.md)
- Test plan: [plans/testplan.md](plans/testplan.md)
- Verification report: [report/final_report.md](report/final_report.md)

## Verification

Run the full suite from the repository root inside `hevangel/ai-hw-engineer:latest`:

```sh
sh design/intel_80186/intel_80186/scripts/run_all.sh
```

Individual entry points: `run_lint.sh`, `run_formal.sh`, `run_vectors.sh`, `run_peripherals.sh`, `run_software.sh`, `run_sim.sh`, `run_synth.sh`.

## Primary Sources

1. Intel *80186/80188 High-Integration 16-Bit Microprocessors Data Sheet*, Order No. `272430-002` (Nov 1994).
2. Intel *AP-186: Introduction to the 80186 Microprocessor*, Order No. `210973-001` (March 1983).
3. Intel *M80C186 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270500-008` (Nov 1993).
