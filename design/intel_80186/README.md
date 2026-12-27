# Intel 80186 / 80188 Processor Family

**First introduced: 1982** (Intel *80C186EC/80C188EC Microprocessor User's Manual*, Order No. `272047-003`, p. 1-1: *"In 1982 Intel addressed this need by introducing the 80186/80188 family of embedded microprocessors"*).

The **Intel 80186** (16-bit external data bus) and **Intel 80188** (8-bit external data bus) are high-integration embedded 16-bit x86 processors (iAPX 186 / iAPX 188) combining an enhanced 8086/8088 execution unit with on-chip system peripherals on a single 68-pin package:

- **Enhanced 8086 Execution Unit:** Object-code compatible with the 8086/8088, adding 10 instruction groups (`PUSHA`/`POPA`, `ENTER`/`LEAVE`, `BOUND`, `PUSH imm16`/`imm8`, `IMUL` 3-operand immediate, `INS`/`OUTS`, and `C0h`/`C1h` immediate shifts/rotates) plus 5-bit shift-count masking (`& 1Fh`), expanded signed `IDIV` quotient range (`-128..+127` / `-32768..+32767`), unused-opcode exception (Type 6), `ESC` trap (Type 7), first-prefix `REP` restart, and data-cycle `LOCK#` timing.
- **Integrated System Peripherals** (configured via a relocatable 256-byte Peripheral Control Block, default I/O `FF00h–FFFFh`, `RELREG = 20FFh`):
  - **Clock Generator:** `X1/CLKIN` divide-by-two (`CLKOUT`), synchronized `RES# -> RESET`, synchronous/asynchronous ready (`SRDY`/`ARDY`), and Queue Status Mode (`RD#/QSMD#`).
  - **Programmable Chip-Select & Wait-State Unit:** `UMCS` (`UCS#`, reset `FFFBh` for `FFC00h–FFFFFh`), `LMCS` (`LCS#`), `MMCS`+`MPCS` (`MCS0#–3#`), `PACS`+`MPCS` (`PCS0#–4#`, `PCS5#/A1`, `PCS6#/A2`), each with 0–3 wait states and optional external `READY` ignore (`R2`).
  - **Three 16-Bit Timers:** Timers 0 and 1 with external clock/gate/retrigger (`TMR IN 0..1`) and single-pulse or dual-duty (`ALT`/`MAXA`/`MAXB`) outputs (`TMR OUT 0..1`), plus internal Timer 2 prescaler/DMA trigger.
  - **Two-Channel DMA Controller:** 20-bit source/destination pointers, Memory/I/O transfers, byte/word on 80186 (byte-only on 80188), external `DRQ0..1` and Timer 2 `TDRQ` synchronization, `INTSTS.DHLTH` NMI halt.
  - **Programmable Interrupt Controller:** Master Mode (internal Timers/DMA + `INT0..3`, programmable priorities `PR2:0`, `IMASK`/`PRIMSK`/`INSERV`/`REQST`, specific/non-specific `EOI`, `POLL`/`POLLSTS`, Cascade Mode + `SFNM`) and Slave / iRMX 86 Mode (`RELREG[14] = 1`).

## Family Members

Shared execution unit and integrated peripheral RTL reside under `intel_80186/src/` and are instantiated cleanly by both family members with zero RTL duplication.

| Member | External Data Bus | Prefetch Queue | Key Differences | Directory |
| --- | --- | --- | --- | --- |
| **Intel 80186** (`intel_80186_chip`) | 16-bit multiplexed `AD15:0`, `BHE#/S7` | 6 bytes (word fetch) | Even/odd 16-bit transfers, byte/word DMA | [intel_80186/](intel_80186/README.md) |
| **Intel 80188** (`intel_80188_chip`) | 8-bit `AD7:0` + `A15:8`, `S7=1` | 4 bytes (byte fetch) | 2-cycle external word transfers, byte-only DMA | [intel_80188/](intel_80188/README.md) |

## Primary Technical Authorities

1. Intel *80186/80188 High-Integration 16-Bit Microprocessors Data Sheet*, Order No. `272430-002` (Nov 1994).
2. Intel *AP-186: Introduction to the 80186 Microprocessor*, Order No. `210973-001` (March 1983).
3. Intel *M80C186 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270500-008` (Nov 1993).
4. Intel *80C188 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270432-004` (Oct 1991).
5. Intel *80C186EA/80C188EA Microprocessor User's Manual*, Order No. `270950-003` and Data Sheet `272432-005`.
