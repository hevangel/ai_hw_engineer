# AMD-640 chipset: family specification

## Scope

Register-accurate configuration spaces and the behaviour they control, as
synthesizable SystemVerilog. Chip details: [AMD-640](../amd_640/spec/spec.md),
[AMD-645](../amd_645/spec/spec.md).

## Northbridge / southbridge boundary ledger

| Function | Chip | Signals crossing the boundary | Modelled as |
|---|---|---|---|
| Socket 7 host bus, L2, DRAM | AMD-640 | none | `amd640_socket7` pins, L2 and DRAM controller |
| PCI bus | shared | FRAME#, IRDY#, TRDY#, DEVSEL#, STOP#, AD, C/BE#, PAR | both chips on one bus in `amd640_chipset`, each as initiator and target |
| PCI arbitration | AMD-640 | PREQ#/PGNT# from the AMD-645, REQ1-4#/GNT1-4# | arbiter request 4 is PREQ# |
| Type 0 configuration | AMD-640 drives AD11+device as IDSEL | IDSEL | AMD-645 is device 7 (AD18) in `amd640_chipset` |
| SMI#/SMIACT# | AMD-645 raises SMI#; the processor answers with SMIACT# to the AMD-640 | `smi`, `smiact_n` | separate ports |
| Interrupts | AMD-645 | INTR, NMI mask to the processor; PIRQA-D#, MIRQ0-2 in | `intr`, `int_vector`, `inta_n` |
| A20 gate, processor reset | AMD-645 (port 92h) | A20M#, INIT | `a20gate`, `cpu_init` |
| DMA and IDE bus mastering | AMD-645, through PCI to DRAM | PCI master cycles | AMD-645 initiator to AMD-640 PCI target, through the L2 |
| L1 coherency | AMD-640 | AHOLD, EADS# | snoop request from the PCI target to `amd640_socket7` |
| Power management, RTC, PIT, PIC, DMA | AMD-645 | none | in `amd645_top` |
| Clock control, suspend to DRAM | split | SUSTAT# and others | not modelled |

## Reused chip designs

The AMD-645 instantiates [intel_8259](../../intel_8259/),
[intel_8237](../../intel_8237/), [intel_8253_8254](../../intel_8253_8254/) and
[motorola_mc146818](../../motorola_mc146818/). The only change to them is the
per-line `level_i` input added to the 8259A.

## Common conventions

- One clock, synchronous active-low `rst_n`.
- Undocumented behaviour is tagged `ASSUMPTION:` in the RTL and listed in the
  chip specification.
