# Intel 80188 Specification

## 1. Scope and Primary Authority

This member implements the **Intel 80188** (iAPX 188), the 8-bit external data bus member of the Intel 80186 embedded processor family (introduced 1982 alongside the 80186). It reuses the exact shared execution unit and integrated peripherals under `../../intel_80186/src/` (never duplicated) behind a dedicated native 8-bit Bus Interface Unit (`intel_80188_biu`) and top-level chip wrapper (`intel_80188_chip`).

**Primary Technical Authorities:**
1. Intel *80186/80188 High-Integration 16-Bit Microprocessors Data Sheet*, Order No. `272430-002` (Nov 1994).
2. Intel *AP-186: Introduction to the 80186 Microprocessor*, Order No. `210973-001` (March 1983, Appendix I).
3. Intel *80C188 CHMOS High Integration 16-Bit Microprocessor Data Sheet*, Order No. `270432-004` (Oct 1991, p. 18 comparison vs 80C186).
4. Intel *80C186EC/80C188EC Microprocessor User's Manual*, Order No. `272047-003` (two-cycle word conversion).

---

## 2. Shared Core and Peripherals

Architectural state, reset initialization (`CS=FFFFh, IP=0000h, FLAGS=F002h, RELREG=20FFh, UMCS=FFFBh`), complete 80186 instruction set, exception semantics, interrupt controller (Master and Slave/iRMX 86 modes), timers, chip-select/wait-state unit, and PCB register map are identical to [the Intel 80186 member specification](../../intel_80186/spec/spec.md).

---

## 3. Native 8-Bit BIU and Pin Differences (`intel_80188_biu`, `intel_80188_chip`)

1. **8-Bit External Address/Data Bus (`AD7:0` + `A15:8`):**
   - `AD7:0` time-multiplexes physical address `[7:0]` in `T1` and byte data `[7:0]` in `T2..T4`.
   - `A15:8` are **address-only outputs** (not multiplexed with data) valid across the full bus cycle `T1..T4`, floating during `HOLD` and `RESET`.
   - `A19:16/S6:3` multiplex `A19:16` in `T1` and `{s6_dma, 3'b000}` in `T2..T4`.
2. **Pin 64 (`S7`):**
   - There is no `BHE#` on the 80188; `s7_o` is driven HIGH during normal bus operation (`272430-002` p. 6; floats on `HOLD`/`RESET`).
3. **Four-Byte Prefetch Queue:**
   - Queue depth is **4 bytes** (indices `0..3`), refilled 1 byte per bus cycle whenever at least 1 byte slot is free (`count <= 3`, vs `count <= 4` word fill on 80186).
4. **Two-Cycle Word Serialization (CPU & PCB):**
   - Every 16-bit CPU memory or I/O read/write automatically splits into two consecutive 8-bit external bus cycles: low byte at `addr` first, high byte at `addr+1` second (segment-wrapped for CPU memory, 16-bit wrapped for I/O). Bus ownership (`HOLD`/`HLDA`) and DMA cannot preempt between the two byte cycles of a 16-bit CPU transfer.
   - Internal 16-bit PCB word accesses also serialize into two 8-bit external mirror cycles at 0 wait states: read side-effects (such as `POLL` acknowledgment) occur once when the 1st byte cycle initiates, and 16-bit PCB writes commit atomically when the 2nd byte cycle completes.
5. **Byte-Only DMA Controller (`BUS_16BIT = 0`):**
   - Integrated DMA channels 0 and 1 always transfer 1 byte per fetch-then-deposit cycle regardless of `DxCON.B/W`, incrementing/decrementing source and destination pointers by 1 (`270432-004`, `270524-02`).

---

## 4. Assumption Ledger (80188-Specific)

All shared CPU/peripheral assumptions `A1..A10` in `../../intel_80186/spec/spec.md` apply, plus:

| ID | Choice, Primary Source, and Validation |
|---|---|
| A11 | **80188 Word Serialization for PCB External Mirror Cycles:** Intel AP-186 §3.1.4 (1983) notes NMOS 80188 required 16-bit PCB instructions and emitted one external cycle for internal PCB words, whereas CHMOS manuals (`272047-003`) describe BIU word conversion into two external 8-bit bus cycles. `intel_80188_biu` splits every 16-bit word request (including PCB word accesses) into two ascending external byte cycles while keeping internal 16-bit PCB reads/writes atomic and free of external wait states, preserving 100% software compatibility across NMOS/CHMOS variants. |
| A12 | **Pin 64 Compatible Mode (`S7 = 1`):** Follows NMOS `80188` (`272430-002` p. 6) and CHMOS compatible mode (`270432-004` p. 5) where pin 64 stays HIGH rather than CHMOS Enhanced-mode DRAM `RFSH#`. |
| A13 | **Inter-Byte Word Atomicity:** Neither external `HOLD` nor integrated DMA interrupts a split 2-byte word cycle of the CPU (`intel_80188_biu` withholds `hlda_o` and DMA start until `cycle_second` completes). |
