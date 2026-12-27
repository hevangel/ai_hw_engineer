# Intel 80188

**First introduced: 1982** (Intel *80C186EC/80C188EC Microprocessor User's Manual*, Order No. `272047-003`, p. 1-1).

High-integration 8-bit external data bus sibling of the Intel 80186 (iAPX 188, 68-pin package). Instantiates the exact same execution unit and integrated peripherals from [`../intel_80186/src/`](../intel_80186/src/) behind a native 8-bit Bus Interface Unit (`intel_80188_biu.sv`).

## Why It Is Important

The Intel 80188 paired the full 16-bit 80186 programming model and integrated peripherals (clock/reset/ready, chip selects/wait states, 3 timers, 2-channel DMA, Master/Slave PIC) with an 8-bit external bus (`AD7:0`, non-multiplexed `A15:8`, `S7` driven HIGH, 4-byte prefetch queue, 2-cycle external word transfers with atomic 16-bit PCB accesses, and byte-only DMA via `BUS_16BIT=0`), reducing system memory and glue cost for embedded controllers.

## Architecture & Reused RTL

- Shared EU & peripherals (reused directly, zero duplication): `../intel_80186/src/intel_80186_{pkg,alu,shift,muldiv,eu,clkgen,cs,timers,dma,pic,pcb}.sv`
- Native 8-bit BIU & top: [`src/intel_80188_biu.sv`](src/intel_80188_biu.sv), [`src/intel_80188_chip.sv`](src/intel_80188_chip.sv)

## Documents

- Specification: [spec/spec.md](spec/spec.md)
- Formal plan: [plans/formal_plan.md](plans/formal_plan.md)
- Test plan: [plans/testplan.md](plans/testplan.md)
- Verification report: [report/final_report.md](report/final_report.md)

## Verification

Run the full suite from the repository root inside `hevangel/ai-hw-engineer:latest`:

```sh
sh design/intel_80186/intel_80188/scripts/run_all.sh
```

Individual entry points: `run_lint.sh`, `run_formal.sh`, `run_peripherals.sh`, `run_software.sh`, `run_sim.sh`, `run_synth.sh`.

## Primary Sources

1. Intel *80186/80188 High-Integration 16-Bit Microprocessors Data Sheet*, Order No. `272430-002` (Nov 1994).
2. Intel *80C188 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270432-004` (Oct 1991).
3. Intel *80C186EA/80C188EA Microprocessor User's Manual*, Order No. `270950-003`.
