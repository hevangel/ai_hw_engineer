# AdLib Music Synthesizer Card (1987) Specification

Related canonical issue: `hevangel/ai_engineer#137` (dependent on `hevangel/ai_hw_engineer#509` / `yamaha_ym3812`).

## 1. Overview

The **AdLib Music Synthesizer Card** (Ad Lib Inc., 1987) is the original 8-bit ISA FM sound card for IBM PC, XT, and AT compatibles. It established the de facto PC audio register standard at I/O ports `388h`–`389h`.

This design reconstructs the complete digital ISA card by integrating [`yamaha_ym3812`](../yamaha_ym3812/README.md) with the card's 8-bit ISA bus interface, I/O address decode (`388h`–`389h`), 14.31818 MHz `OSC` ÷ 4 clock divider (3.579545 MHz ΦM), and YM3014B companion DAC digital output interface.

## 2. Board Revision & Component Inventory (Original 1987 Revision)

| Reference | Device | Function in Card | Modeled Scope |
|---|---|---|---|
| U1 | Yamaha YM3812 (OPL2) | 9-channel FM synthesizer | Full digital RTL (`design/yamaha_ym3812`) |
| U2 | Yamaha YM3014B | Floating-point serial DAC | Digital mantissa/exponent + serial framing (`MO`, `SH`, `SY`) |
| Glue TTL | 74LS138 / 74LS245 / 74LS74 / 74LS04 | 10-bit I/O decode (`388h`–`389h`, `AEN=0`), bus transceiver, `OSC` ÷ 4 divider | Full digital RTL (`adlib_msc`) |
| Analog | Op-amp LPF, thumbwheel pot, LM386 | Reconstruction filter, volume control, mono 3.5 mm output | Out of digital RTL scope (boundary documented) |

## 3. ISA Slot Interface (`adlib_msc`)

Matches the ISA slot port conventions of [`ibm_ega`](../ibm_ega/README.md) and [`ibm_vga`](../ibm_vga/README.md) so the card can plug directly into `system/ibm_pc_at_5170` or any compatible ISA bus host.

| Port | Dir | Width | Description |
|---|---|---:|---|
| `clk` | in | 1 | System clock (must be >= 14.31818 MHz `OSC` enable rate) |
| `rst_n` | in | 1 | Simulation/FPGA power-on reset (active low) |
| `reset_drv_i` | in | 1 | ISA `RESET DRV` (active high; resets YM3812 via `ic_n`) |
| `a_i` | in | 20 | ISA address bus (`A[9:0]` decoded for I/O) |
| `d_i` | in | 8 | ISA data bus input |
| `d_o` | out | 8 | ISA data bus output |
| `d_oe_o` | out | 1 | ISA data bus output enable (asserted only during `388h`/`389h` `IOR#` with `AEN=0`) |
| `ior_n_i` | in | 1 | ISA I/O Read (active low) |
| `iow_n_i` | in | 1 | ISA I/O Write (active low) |
| `aen_i` | in | 1 | ISA Address Enable (`1` during DMA — suppresses I/O decode) |
| `osc_ce_i` | in | 1 | ISA 14.31818 MHz `OSC` clock enable (divided by 4 internally to 3.579545 MHz) |
| `sample_o` | out | 16 | Signed 16-bit linear PCM audio sample |
| `sample_valid_o` | out | 1 | 1-cycle sample strobe (~49,716 Hz) |
| `dac_mant_o` | out | 10 | YM3014B 10-bit mantissa |
| `dac_exp_o` | out | 3 | YM3014B 3-bit exponent |
| `dac_mo_o` | out | 1 | YM3014B serial data |
| `dac_sh_o` | out | 1 | YM3014B sample-and-hold strobe |
| `dac_sy_o` | out | 1 | YM3014B serial sync clock |
| `ym_irq_n_o` | out | 1 | Board-level observation of YM3812 `IRQ#` (NOT routed to ISA IRQ pins) |

## 4. I/O Address Decode

- Decoded when `aen_i == 1'b0` and `a_i[9:1] == 9'b111000100` (`10'h388` and `10'h389`).
- `388h` (`a_i[0] == 0`): Write selects YM3812 address register; Read returns YM3812 status register.
- `389h` (`a_i[0] == 1`): Write writes YM3812 data register; Read drives `8'h00`.
- All other I/O addresses (and any cycle with `aen_i == 1`) leave `d_oe_o == 0` and do not affect YM3812 state.

## 5. Assumption Ledger

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION A1` | Unconnected IRQ | On the original 1987 AdLib card, YM3812 `IRQ#` is unconnected to the ISA bus. `adlib_msc` exposes `ym_irq_n_o` for bench/board inspection only and does not drive any ISA IRQ line. | Original AdLib card schematic and AdLib Programmer's Guide. |
| `ASSUMPTION A2` | 10-bit I/O decode | ISA decode checks `A[9:1] == 9'h1C4` (`388h`–`389h`) with `AEN == 0`, matching standard 10-bit PC/XT/AT ISA I/O decoding. | IBM PC/AT Technical Reference; AdLib schematic. |
| `ASSUMPTION A3` | `OSC` clock divider | A 2-bit counter divides `osc_ce_i` (14.31818 MHz) by 4 to produce `ym_osc_ce` (3.579545 MHz), matching the 74LS74 ÷4 stage on the AdLib PCB. | Original AdLib card schematic. |
| `ASSUMPTION A4` | Edge-detected ISA strobes | `ior_n_i` and `iow_n_i` are sampled on `clk`; writes commit on the active edge of `cs && !iow_n` to prevent duplicate writes across multi-cycle ISA bus accesses. | Consistent with `ibm_ega` / `ibm_vga` ISA bus convention. |
