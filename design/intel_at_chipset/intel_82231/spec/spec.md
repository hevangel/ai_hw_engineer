# Intel 82231 AT-Compatible Support Chip Specification

**Documentation bound: August 1988** (Intel *240017-002*, *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, p. 4-667 / PDF p. 1185).

## 1. Integrated Functions

The **Intel 82231** integrates the timing, DMA, memory-page, and refresh/arbitration functions of an AT-compatible motherboard:
1. **3-Channel Programmable Interval Timer (`intel_8253_8254` with `IS_8254=1`):**
   - Ports `40h–43h`: CH0 → `pit_out_o[0]` (`IRQ0`), CH1 → `pit_out_o[1]` (DRAM refresh request), CH2 → `pit_out_o[2]` (speaker gate).
2. **Dual DMA Controllers (2 × `intel_8237`):**
   - Master 8-bit DMA (`00h–0Fh`, `DRQ0..3`/`DACK0..3`).
   - Slave 16-bit DMA (`C0h–DFh`, even byte offsets `addr[4:1]`, `DRQ5..7`/`DACK5..7`).
   - Master `DREQ4`/`DACK4` cascades Slave `HRQ`/`HLDA`.
3. **DMA Page Registers (`80h–8Fh`):**
   - Standard AT 8-bit high-address page latches for DMA channels 0..7.
4. **System Control Port B (`61h`) & Refresh / Arbitration:**
   - Bit 0: Timer 2 gate; Bit 1: Speaker data enable; Bit 4: Refresh toggle status (flips on `pit_out_o[1]` rising edge).
   - Combined `hrq_o` arbitration output and `refresh_req_o` latch.

## 2. Assumption Ledger

| ID | Choice & Rationale |
| --- | --- |
| A1 | **Board selection:** Verified paired with `intel_82230` against Intel 240017-002 functional contracts. |
| A2 | **DRAM timing:** Refresh request and toggle status are modeled digitally; physical RAS/CAS analog delays are out of scope. |
