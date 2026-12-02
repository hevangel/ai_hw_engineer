# Specification: AMD Am29005 — Low-Cost Streamlined Instruction Processor

**Status: derived.** Member delta against the [Am29000 specification](../../am29000/spec/spec.md),
derived from *Am29000 and Am29005 Streamlined Instruction Microprocessors Data Sheet*
(Publication # `09075` Rev. E Amendment `/0`, February 1993) and *Evaluating and
Programming the 29K RISC Family* (1995, Section 1.3.1, Table 5-1).

## 1. Device Identity and Delta vs Am29000

- **First documented**: `1993*` (Pub. # `09075` Rev. E, February 1993; exact commercial introduction month unestablished from sources on hand).
- **Package / Speed**: 168-lead PQFP (141 signal pins, 27 power/ground); 16 MHz only (9 MIPS sustained). Drop-in pin-compatible with the 168-PQFP Am29000.
- **No on-chip MMU / TLB**: The 64-entry TLB is omitted (`HAS_MMU = 0`). All instruction and data addresses pass directly as physical addresses regardless of `CPS.PI` and `CPS.PD`. `MPGM[1:0]` have no function on Am29005 and are always driven Low (`2'b00`) on accesses (09075 Rev. E).
- **No on-chip Branch Target Cache (BTC)**: The 512-byte BTC is omitted (`HAS_BTC = 0`). Taken branches always fetch from the external instruction channel regardless of `CFG.CD`.
- **Shared resources**: Full 32-bit three-bus architecture, 192 GPRs (`gr1`, `gr64..127`, `lr0..127`), SPRs, 4-stage pipeline, burst/pipelined channels, `BREQ_n`/`BGRT_n`/`BINV_n`/`LOCK_n`, timer (`TMC`/`TMR`), interrupts/traps, `CNTL[1:0]`, `TEST_n`, Master/Slave `MSERR_n`, and Am29027 coprocessor interface.

## 2. Assumption Ledger

- **ASSUMPTION-01..06**: Inherited from [Am29000 spec](../../am29000/spec/spec.md).
- **ASSUMPTION-07 (`MTTLB` / `MFTLB` / `INV` / `IRETINV` without MMU/BTC)**: The 1993 datasheet does not specify an Illegal Opcode trap for `MTTLB`/`MFTLB` on Am29005. In Supervisor mode, `MTTLB` is a no-op and `MFTLB` returns `32'd0`; in User mode, both still raise Vector 9 (Protection Violation). `INV` is a no-op and `IRETINV` behaves identically to `IRET`.
