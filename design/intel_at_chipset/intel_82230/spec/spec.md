# Intel 82230 AT-Compatible Support Chip Specification

**Documentation bound: August 1988** (Intel *240017-002*, *1989 Intel Microprocessor and Peripheral Handbook Vol. 1*, p. 4-667 / PDF p. 1185).

## 1. Integrated Functions

The **Intel 82230** integrates the control-plane functions of an AT-compatible motherboard:
1. **Clock / Ready & Bus Control (82284/82288-compatible):**
   - `clk_i` → `clk_out_o` (÷ 2) & `pclk_o` (÷ 4) with synchronous `reset_o = !rst_n`.
   - `ready_o` combining `sready_n_i` (synchronous) and 1-stage synchronized `aready_n_i` (asynchronous).
   - 80286 status decoding (`s0_n_i`, `s1_n_i`, `m_io_i`, `cod_inta_n_i`) generating `mrdc_n_o`, `mwtc_n_o`, `iorc_n_o`, `iowc_n_o`, `inta_n_o`, `dt_r_o`, `den_o`, `ale_o`.
2. **Dual Interrupt Controllers (2 × `intel_8259`):**
   - Master PIC at `20h/21h`, Slave PIC at `A0h/A1h`, cascaded on Master `IRQ2`.
   - Directly reuses `design/intel_8259/src/intel_8259.sv`.
3. **Real-Time Clock & CMOS RAM (`70h/71h`):**
   - Indexed `70h` writes latch `cmos_addr[5:0]` and `nmi_mask` (`bit 7`).
   - `71h` reads/writes 64-byte CMOS RAM / status registers (`0Ah..0Dh` with `VRT=1` in `0Dh[7]`).
4. **Coprocessor / Control Logic:**
   - Latches 80287 `ERROR#` (`coproc_err_n_i`) onto `IRQ13` (Slave `IR5`).
   - Writing port `F0h` clears the `IRQ13` latch (`coproc_busy_n_o` deasserts).
   - Exposes `nmi_o = nmi_in_i && !nmi_mask`.

## 2. Assumption Ledger

| ID | Choice & Rationale |
| --- | --- |
| A1 | **Board selection:** Verified as a standalone AT-compatible chipset pair (`82230` + `82231`) against Intel 240017-002 functional contracts without asserting membership in a specific original IBM AT motherboard revision. |
| A2 | **RTC timekeeping:** Port `70h/71h` models the 64-byte CMOS RAM, NMI mask bit, and status registers `0Ah..0Dh` (`VRT=1`); full calendar alarm/SQW oscillation is already verified separately in `design/motorola_mc146818/`. |
| A3 | **Analog/Electrical timing:** Synchronous digital RTL; pin skew and analog crystal startup are out of scope. |
