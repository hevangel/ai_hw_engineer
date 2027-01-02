# Intel 8048 / MCS-48 Specification

**First introduced: 1976** (Intel *MCS-48 Microcomputer User's Manual*, Order No. `9800270D`).

## 1. Family Members in Scope

All family members share the parameterized `intel_8048_core` RTL:

| Variant | On-Chip ROM | On-Chip RAM | Program Memory Mode |
| --- | --- | --- | --- |
| **8048** | 1 KiB mask ROM | 64 bytes | Internal (`EA=0`) or external (`EA=1`) |
| **8049** | 2 KiB mask ROM | 128 bytes | Internal (`EA=0`) or external (`EA=1`) |
| **8035** | None (ROM-less) | 64 bytes | External (`EXT_ROM=1`, fetches via `pmem_addr_o`/`pmem_rdata_i`) |
| **8748** | 1 KiB EPROM | 64 bytes | Same architectural contract as 8048 |

## 2. Architectural State

- **Accumulator:** `A[7:0]`
- **Program Status Word:** `PSW = {CY, AC, F0, BS, 1'b1, SP[2:0]}`
  - `CY`: carry; `AC`: auxiliary carry; `F0`: user flag 0; `BS`: register bank select (`0` → `00h..07h`, `1` → `18h..1Fh`); `SP[2:0]`: 3-bit stack pointer addressing 8 two-byte entries in internal RAM `08h..17h`.
- **Program Counter:** `PC[11:0]` (12-bit, `000h..FFFh`).
- **Memory Bank (`MB`):** 1-bit latch set by `SEL MB0`/`SEL MB1`, transferred to `PC[11]` on `JMP`/`CALL`.
- **Flags:** `F1` (user flag 1, toggled/cleared by `CPL F1`/`CLR F1`), `TF` (timer overflow flag).
- **Timer/Counter (`T[7:0]`):**
  - `STRT T`: internal timer mode (`clk_en` prescaled ÷ 32).
  - `STRT CNT`: external counter mode (falling edge on `t1_i`).
  - `STOP TCNT`: stops both timer and counter.
  - Overflow sets `TF` and raises timer interrupt if `tcnti_en == 1` (vector `0007h`).
- **Interrupts (single-level, fixed priority `EXT INT > TIMER INT`):**
  - `INT#` (`int_n_i`, active-low level, `EN I`/`DIS I`): vectors to `0003h`.
  - Timer overflow (`EN TCNTI`/`DIS TCNTI`): vectors to `0007h`.
  - `RETR` restores `PC[11:0]` and `PSW[7:4]` (`CY, AC, F0, BS`) and clears `in_irq`.
- **I/O Ports:** `P1` (`p1_i`/`p1_o`), `P2` (`p2_i`/`p2_o`), `BUS` (`bus_i`/`bus_o`).
- **External Buses:**
  - Program memory (`EA=1` or `EXT_ROM=1`): `pmem_addr_o[11:0]`, `pmem_rdata_i[7:0]`, `psen_n_o`.
  - Data memory (`MOVX`): `movx_addr_o[7:0]`, `movx_wdata_o[7:0]`, `movx_rdata_i[7:0]`, `rd_n_o`, `wr_n_o`.

## 3. Reset State (`rst_n == 0`)

- `PC = 000h`, `SP = 0`, `BS = 0`, `MB = 0`, `F0 = 0`, `F1 = 0`, `TF = 0`
- `ext_int_en = 0`, `tcnti_en = 0`, `in_irq = 0`, `t_run = 0`, `cnt_run = 0`
- `P1 = FFh`, `P2 = FFh`, `BUS = FFh`

## 4. Assumption Ledger

| ID | Choice & Rationale |
| --- | --- |
| A1 | **Instruction timing:** Single-cycle retirement per instruction in the digital RTL core (`clk_en`); physical 15-state XTAL/ALE/PSEN# sub-cycle timing is abstracted to a clean synchronous interface. |
| A2 | **Power-on RAM/A/CY/AC:** Internal RAM and `A` are deterministically cleared on reset in simulation/synthesis for reproducible formal proofs and tests. |
| A3 | **8035 external ROM:** `EXT_ROM=1` forces all instruction fetches and `MOVP`/`MOVP3` reads onto `pmem_addr_o`/`pmem_rdata_i` regardless of `ea_i`. |
| A4 | **Port expander (`MOVD`/`ORLD`/`ANLD`):** `P4..P7` expander strobes (`PROG#`) are outside the minimal single-chip digital interface. |
| A5 | **Historical software target:** Issue `#474` notes Magnavox Odyssey² BIOS/cartridges as a natural target; this baseline verifies the CPU core against an independent MCS-48 instruction oracle plus directed 8048/8049/8035 programs covering every instruction group, timer/counter, interrupt, and external ROM expansion. Full Odyssey² VDC (8244/8245) system integration is separate. |
| A6 | **Physical validation:** Digital RTL only; analog crystal oscillator and electrical timing are out of scope. |
