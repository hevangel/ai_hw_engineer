# Cx486SLC model specification

Source: [Cx486SLC data sheet, February 1992](https://bitsavers.mirrorservice.org/components/cyrix/Cyrix_Cx486SLC_Data_Sheet_Feb92.pdf), cited by section below.

## Programmer model

- Instruction set: the 486SX integer set (BSWAP, XADD, CMPXCHG, INVD, WBINVD,
  INVLPG), provided by the shared core's 486 profile. No on-chip FPU.
- Reset: Revision 10h in DX (EDX = xxxx0410h), CR0 = 60000010h. CR0.CD and CR0.NW behave as the data sheet describes:
  CD stops line fills while existing lines still hit.
- External FPU: the 387 coprocessor protocol of the shared 386 core.

## Bus

386SX-compatible pins (`a_o[23:1]`, `d_o/d_i[15:0]`, `bhe_n`, `ble_n`), with the 386 handshake (`ads_n`, `ready_n`, `hold`/`hlda`) and the
Cyrix pins `ken_n`, `flush_n` and `a20m_n`. `cp_present_i`, `intr_i`, `nmi_i`
and the `dbg_state_o`, `halted_o`, `shutdown_o` observation ports complete the
interface; the last three are not device pins.

## Cache (§1.3)

1 KB, 4-byte lines with per-byte valid bits, write-through, read allocate.
Direct mapped (256 lines) or two-way (128 sets, LRU), selected by CCR0.CO.
A hit is served with no bus cycle. Locked, misaligned line-crossing, I/O and
non-cacheable accesses use the bus. INVD and WBINVD flush and complete on chip.

## Configuration registers (ports 22h/23h)

| Index | Register |
| --- | --- |
| C0h | CCR0: NC0, NC1, A20M, KEN, FLUSH, BARB, CO |
| C1h | CCR1 |
| C4h–CFh | Non-cacheable regions NCR1–NCR4 (base and size code); NCR1 resets to 4 GB |

Accesses to other indexes go to the external bus.

## Not modelled

Cycle timing and pipeline; address pipelining (NA# is tied off); SUSP#/SUSPA#;
RPLSET/RPLVAL#; hardware multiplier timing; the write buffer; cache test
registers TR3–TR5; package and electrical behaviour.

## Assumption ledger

| ID | Assumption | Validation |
| --- | --- | --- |
| C1 | Only the next port 23h access is claimed after a port 22h index write; other I/O in between does not disarm the selection. | Pin program and reference model (consistency only, no silicon) |
| C2 | Reserved bits and reserved on-chip indexes read zero and ignore writes. | Pin program and reference model (consistency only, no silicon) |
| K1 | An empty way is filled before the least recently used way. | Reference model (consistency only, no silicon) |
| K2 | Changing CCR0.CO (direct mapped or two-way) flushes the cache. | Reference model (consistency only, no silicon) |
| K3 | A read that only partly hits a line re-reads the whole operand from the bus. | Pin program and reference model (consistency only, no silicon) |
| K4 | With KEN# enabled, a line is filled only if KEN# is asserted on every data transfer. | Pin program; the data sheet's cache fill text supports it (consistency only, no silicon) |
| K5 | A write hit updates the line and marks the written bytes valid. | Pin program and reference model (consistency only, no silicon) |
| R1 | DR7 resets to 400h. The data sheet's reset table prints 00000000h, which conflicts with the reserved-one bit; treated as a documentation error. | None; open |

Validation by simulation shows that RTL and model agree on the stated reading.
It does not show that silicon does.
