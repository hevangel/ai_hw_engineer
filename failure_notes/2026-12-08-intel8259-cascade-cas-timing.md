# 2026-12-08 — Intel 8259A cascade CAS0–CAS2 driven one clock after INTA falling edge

## 1. What broke and how it was observed

Booting unchanged Microsoft OS/2 Version 1.00 (`MSOS210-INSTALL.json`) on the
IBM PC AT 5170 VGA RTL system (`system/ibm_pc_at_5170`) reached the OS/2
copyright banner and then panicked with:

```text
The system detected an internal processing
error at location   2520:C213.
SetLDTInfo
The system is stopped.
```

Replaying the 36,077,012-instruction boot trace against the PCE-286 CPU core
matched every instruction with zero CPU mismatches, ruling out an 80286 core
bug. Inspecting the trace immediately before the panic showed that OS/2's
`CLOCK01.SYS` unmasked **IRQ 8** (the MC146818 RTC on the **slave** 8259A,
the first slave-PIC interrupt exercised on the AT board). When IRQ 8 fired,
the two `INTA` bus cycles returned vector `0xF0` (floating bus) instead of
`0x70`, causing the CPU to jump through `INT F0h` (`F000:2622`, the epilogue
of the BIOS diskette ISR), corrupting the stack and falling into `SetLDTInfo`.

## 2. Root cause

In `design/intel_8259/src/intel_8259.sv`, the master 8259A only asserted
`cas_oe` and `cas_o` from registered state (`ack_slave && (ack_phase != 2'd0)`),
which updated *after* the rising clock edge of the first `inta_n` falling edge
(`inta_fall`). Meanwhile, the co-clocked slave 8259A checked
`ack_engage = initialized && (role_master || (cas_i == own_id))` *on* that same
first `inta_fall` edge. Because the master had not yet driven `cas_o`/`cas_oe`,
the slave saw `cas_i == 3'b000 != own_id (3'd2)`, ignored pulse 1, entered
`ack_phase == 1` on pulse 2 instead of `ack_phase == 2`, and never drove
`data_oe` or its vector (`0x70`) during pulse 2.

Why verification missed it:
- `design/intel_8259/tb/tb_intel_8259.sv` tested master mode and slave mode on
  a single DUT in isolation and manually preset `cas_i = 3'd3` *before* driving
  the first `inta_n` pulse. It never wired a master `intel_8259` and slave
  `intel_8259` together on a shared clock and `inta_n`.
- `design/intel_8259/formal/intel_8259_props.sv` and the testbench reference
  model both encoded the same registered-only `cas_oe` formula.
- Earlier AT 5170 regressions (POST, test diskette, PC DOS 1.00/2.00/3.00) only
  took master-PIC interrupts (IRQ 0 timer and IRQ 6 diskette) and never unmasked
  any slave-PIC IRQ (IRQ 8–15).

## 3. Fix and re-verification

Per Intel 231468-003 (8259A Cascade Mode), the master drives `CAS0–CAS2` during
the first `INTA` pulse so the addressed slave engages on the same pulse.
`design/intel_8259/src/intel_8259.sv` now drives `cas_oe = 3'b111` and
`cas_o = sel_level` combinatorially on `inta_fall && (ack_phase == 2'd0)` when
a cascaded slave line is selected (`initialized && role_master && !sngl &&
icw3[sel_level]`), and holds `cas_o = ack_level` through the rest of the
acknowledge sequence. `intel_8259_props.sv` and `tb_intel_8259.sv` were updated
to match and a two-chip co-clocked master+slave cascade test was added.

Re-verified with:
- `sh design/intel_8259/scripts/run_all.sh` (Verilator lint, Verible lint,
  xezim simulation including two-chip cascade test, SymbiYosys `bmc`/`prove`/`cover`,
  and Yosys synthesis).
- Full Microsoft OS/2 1.0 boot on `system/ibm_pc_at_5170`.

## 4. Prevention plan

- Whenever a chip supports multi-chip bus or cascade protocols (such as 8259A
  master/slave `CAS0–CAS2` or 8237A cascade DMA), include a **two-chip
  co-clocked integration test** in the chip's testbench rather than testing
  each role only with pre-driven bench inputs.
