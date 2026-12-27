# Cyrix 5x86 model specification

Sources are listed in [architecture.md](architecture.md).

## Modelled

- **Pipeline**: the repository's in-order 486 pipeline with two address stages
  (AC1, AC2), extended with branch prediction.
- **Branch prediction**: 128-entry branch target buffer with four-state history,
  8-entry return stack, and reuse of the 48-byte instruction buffer for short
  loops. `PCR0.BTB_EN`, `RSTK_EN` and `LOOP_EN` are 0 at reset, as documented.
- **Stack operations**: PUSH, POP, near CALL and near RET forward ESP and do not
  empty the pipeline.
- **Load/store**: four-deep store queue; loads pass posted stores to other
  doublewords and take matching data from the queue. `PCR0.LSSER`, paging and
  serializing instructions restore program order; 640K to 1M always stays in
  order.
- **Cache**: 16 KB unified, four-way, 16-byte lines, one dirty bit per
  doubleword. Write-through by default; write-back with `CCR2.USE_WBAK` and
  `CR0.NW`. Three or more dirty doublewords are written back as a whole line.
  `WT1`, `LOCK_NW`, snoops with HITM, `INVD`, `WBINVD` and `FLUSH#`.
- **Lock**: `mem_lock` is the LOCK# pin, active high. It covers `XCHG` with memory,
  instructions with a LOCK prefix, and A, D and Busy bit updates, as in the
  [80486DX](../../../intel_80486dx/spec/spec.md). Locked reads and writes always
  use the bus, and a locked read does not fill a line.
- **Snoops**: answered while the cache is idle or a transfer waits for `mem_ready`.
  The copy-back of a dirty line replaces the waiting transfer, which then starts
  again. The system must accept that copy-back and must sample `hitm` with the clock.
- **Instructions added**: BSWAP, XADD, CMPXCHG, CPUID (`CyrixInstead`, gated by
  `CCR4.CPUIDEN`, with EFLAGS.ID), BOUND and the decimal adjusts.
- **Configuration**: indexed registers on ports 22h/23h: `PCR0`, `CCR1-4`,
  `PMR`, `DIR0`, `DIR1`.
- x87 and paging come from the shared 486 design.

## Not modelled

- The 486 pin bus: burst order, linear burst, 8/16-bit bus sizing, BOFF#
  and AHOLD. The port carries one doubleword at a time.
- SMM, suspend mode, power management, clock doubling and tripling.
- The three-deep load queue: the cache is blocking and loads finish in order.
- Single-clock moves of a whole line between the cache and the fill and flush
  buffers, and the 64-bit data port.
- The separate 32-entry TLB organisation of the 5x86: the shared page walker is
  used.
- The cache is read when the instruction is in EX, not AC2. A hit costs no extra
  clock, but the load-use interlock timing can differ from silicon by a clock.
- Instructions the shared pipeline does not execute: `REP LODS`, `LLDT`/`LTR`
  from memory, 32-bit INT, IRET and far transfers in real and virtual-8086 mode,
  and setting the accessed bit of a data segment.

## Assumptions

| ID | Assumption |
| --- | --- |
| D1 | The memory port abstracts the 486 bus. `clkmul` only changes the identification registers. |
| D2 | EDX after reset carries family 4 and `DIR0`, as CPUID does. |
| B1 | The branch target buffer is 32 sets of four ways, round-robin, indexed by the low address bits. |
| B2 | A branch enters the buffer when first taken, as weakly taken. A missing conditional branch is predicted not taken. |
| B3 | The return stack is updated at decode and not repaired after a wrong path. |
| L1 | A dirty line is copied to memory before a locked read of it, and `mem_lock` stays high if this happens inside a locked sequence. The data sheet only names the LOCK# pin. The [6x86 data book](https://datasheets.chipdb.org/Cyrix/M1/6x86/6X-DBOOK.PDF) says that locked cycles are not cacheable. |
| P1 | A write into bytes held by the instruction buffer forbids reuse until it is refilled from empty. |
| C1 | Only the next port 23h access is claimed after selecting a register. |
| C2 | Reserved indexes and bits read zero and ignore writes. |
| C3 | `PMR` stores its clock field and changes nothing. |
