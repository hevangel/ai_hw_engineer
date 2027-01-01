# DEC CVAX Clock (`DC509` / `78135-GA`) Specification

## Overview

- **Part ID:** `DC509` / `78135-GA` (`21-24673-01`), CMOS-1, ~350 transistors (~1 W), +5 V supply.
- **Top module:** `dec_dc509` (`src/dec_dc509.sv`).
- **Role:** Precision microcycle clock generator, load fanout driver, and asynchronous control synchronizer (`RESET`, `ERR`, `RDY`) for CVAX-based boards (`KA650`/`KA655`, etc.).

## Interface

| Signal | Dir | Width | Description |
|---|---:|---:|---|
| `osc_in` | in | 1 | 4× microcycle reference clock |
| `rst_n` | in | 1 | Synchronous active-low testbench/board initialization |
| `pwr_ok` | in | 1 | Power-good input; low forces `reset_sync_n` low immediately |
| `reset_in_n` | in | 1 | Asynchronous board reset request (active-low) |
| `err_in_n` | in | 1 | Asynchronous bus error input (active-low) |
| `rdy_in_n` | in | 1 | Asynchronous CDAL ready input (active-low) |
| `clk_en` | in | 1 | Clock phase advance enable (1 = running, 0 = hold phase) |
| `phi1`..`phi4` | out | 1 each | One-hot 4-phase precision microcycle strobes |
| `mcyc_sync` | out | 1 | Microcycle synchronization pulse (`== phi1`) |
| `cpu_clk`, `fpa_clk` | out | 1 each | Full-swing CMOS microcycle clocks (`phi1 \| phi2`) |
| `sup_clk` | out | 2 | Support-chip CMOS clock outputs (`{2{cpu_clk}}`) |
| `mos_clk` | out | 4 | MOS/TTL-level 90°-shifted clock outputs (`{4{phi2 \| phi3}}`) |
| `reset_sync_n` | out | 1 | Synchronized reset output (≥4-microcycle stretch, releases on `phi1`) |
| `err_sync_n` | out | 1 | 2-FF synchronized `err_in_n`, latched on `phi3` |
| `rdy_sync_n` | out | 1 | 2-FF synchronized `rdy_in_n`, latched on `phi4` |

## Functional Behavior & Assumptions

1. **4-phase generator:** `phase[1:0]` resets to `2'd0` (`phi1=1`). On every `osc_in` rising edge with `clk_en=1`, `phase` increments mod 4 (`phi1 -> phi2 -> phi3 -> phi4 -> phi1`).
2. **Synchronized reset stretch:**
   - `reset_ff1_n`, `reset_ff2_n` implement a 2-FF synchronizer on `pwr_ok && reset_in_n`.
   - `ASSUMPTION:` Because the public *DTJ* / Supnik summary states reset synchronization without publishing the exact analog RC stretch count of R3.1, this digital model enforces a deterministic **4-microcycle minimum hold** (`stretch_cnt[2:0]`, decremented on `phi4` when `clk_en && pwr_ok && reset_ff2_n`) and releases `reset_sync_n` solely on `phi1` (when `stretch_cnt == 0`).
   - Whenever `!pwr_ok` (combinational safety/reset check or synchronous flop assertion — wait: to match purely synchronous `always_ff` with zero combinational glitches from async pins, `reset_sync_n` is registered low immediately on `!pwr_ok` or `!reset_ff2_n`, reload `stretch_cnt <= 3'd4`, and in formal/output check `!rst_n || !pwr_ok` keeps reset asserted on the next cycle). Actually, the plan specifies "`!pwr_ok` holds `reset_sync_n == 1'b0`": let's drive `reset_sync_n = pwr_ok && reset_reg_n` (registered `reset_reg_n` gated by `pwr_ok` so `!pwr_ok` drops `reset_sync_n` immediately AND `reset_reg_n` reloads `stretch_cnt <= 3'd4` on the clock edge!).
3. **ERR and RDY synchronizers:** 2-FF synchronizers (`err_ff1_n/err_ff2_n`, `rdy_ff1_n/rdy_ff2_n`) sample every `osc_in` cycle; `err_sync_n` updates from `err_ff2_n` on `phi3`, and `rdy_sync_n` updates from `rdy_ff2_n` on `phi4`. Both reset to `1'b1` (deasserted) under `!rst_n`.

## Limitations

- Analog crystal oscillator startup, 0–5 V CMOS vs MOS/TTL electrical voltage swings, and sub-nanosecond pin-to-pin skew budgets (<0.5 ns) are outside digital RTL scope.
