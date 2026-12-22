# Roland LAPC-I (1989) ISA Sound Card Specification

Related canonical issue: `hevangel/ai_engineer#183`.

## 1. Overview

The **Roland LAPC-I** (also written **LAPC-1**, Roland Corporation, 1989) is a full-length 8-bit ISA sound card combining an **MPU-401** MIDI Processing Unit (Intelligent + UART modes) with a **CM-32L / MT-32-compatible Linear Arithmetic (LA)** synthesizer and digital reverb engine on a single PC expansion board.

## 2. Board Revision & Component Inventory (Original 1989 LAPC-I)

| Component | Historical Device | Function | Modeled Scope |
|---|---|---|---|
| Host MIDI Controller | Roland MIF-IPC-A / MPU-401 (HD6801V0P + gate array) | ISA I/O (`330h`/`331h` default), IRQ 2/3/5/7, Intelligent & UART modes | Full digital RTL (`src/roland_mpu401.sv`) |
| LA Synth & Effects | Roland LA32 (R15229886) + Boss Reverb (R15229892) + Intel 8098 control MCU | 32-partial LA synthesis (synth + PCM partials, ring mod, TVF/TVA), MT-32/CM-32L SysEx, 4-mode digital reverb | Full synthesizable digital RTL (`src/roland_la32.sv`) |
| PCM Sample ROM | 1 MB CM-32L PCM ROM (`CM32L_PCM.ROM`) | Attack transients & CM-32L SFX samples | User-supplied external ROM interface (`pcm_rom_addr_o`/`pcm_rom_data_i`); never bundled in repo; clean-room synthetic fallback when absent |
| Control Firmware ROM | 64 KB CM-32L Control ROM (`CM32L_CONTROL.ROM`) | MCU patch tables & MIDI/SysEx interpreter | Clean-room MIDI/SysEx/LA state machine in RTL; copyrighted ROM never bundled |
| Audio DAC & Analog | Burr-Brown PCM54/PCM56 DAC + active LPF + stereo RCA/line amp | Digital-to-analog conversion | Digital 16-bit stereo PCM output at ~32 kHz (`sample_l_o`, `sample_r_o`, `sample_valid_o`); analog stage outside RTL scope |

## 3. ISA Slot Interface (`roland_lapc_i`)

Plug-compatible with [`ibm_ega`](../ibm_ega/README.md) and [`ibm_vga`](../ibm_vga/README.md).

- **I/O Decode:** Parameterized `BASE_ADDR` (default `10'h330`; 2-port decode `BASE + 0` Data, `BASE + 1` Status/Command, gated by `!aen_i`).
- **Interrupt:** Active-high `irq_o` asserted when MPU-401 read FIFO has unread bytes (ACK `0xFE`, version/revision replies, Intelligent-mode `0xF8`/`0xF9`/`0xFD` timing messages) and cleared when the FIFO is drained.
- **Clock:** Single synchronous `clk` with 14.31818 MHz ISA `osc_ce_i` enable; LA32 emits stereo 16-bit PCM every 448 `osc_ce_i` ticks (~31,960 Hz, matching the ~32 kHz MT-32/CM-32L sample rate).

## 4. MPU-401 Contract (Intelligent Mode & UART Mode)

- **Status (`BASE + 1` read):** `{dsr_n, drr_n, 6'b111111}` where `dsr_n = (rd_fifo_empty)` and `drr_n = 1'b0` (ready).
- **Commands (`BASE + 1` write):**
  - `0xFF`: Reset to Intelligent mode, push `0xFE` (ACK), reset tempo/tracks/clocks.
  - `0x3F`: Enter UART mode (push `0xFE` ACK); subsequent `BASE + 0` writes forward directly to LA32 MIDI input until `0xFF`.
  - `0xAC` / `0xAD`: Request Version (`0xFE, 0x15`) / Request Revision (`0xFE, 0x01`).
  - `0x0A` / `0x05` / `0x0B`: Play Start / Play Stop / Play Continue (Intelligent mode clock).
  - `0x80`–`0x82`: Clock source; `0x8C`/`0x8D`: Measure End (`0xF9`); `0x94`/`0x95`: Clock-to-Host (`0xFD`).
  - `0xD0`–`0xD7`: Want-to-Send-Data on track 0..7 (forwards MIDI message bytes from `BASE + 0` to LA32).
  - `0xDF`: Want-to-Send-System-Message (forwards SysEx `0xF0..0xF7` from `BASE + 0` to LA32).
  - `0xE0`: Set Tempo (1 byte BPM, default 120 BPM); `0xEC`: Set Active Track Mask (1 byte).

## 5. CM-32L / MT-32 MIDI & SysEx Contract (`roland_la32`)

- **Channel messages:** Note On (`0x9n`), Note Off (`0x8n`), Program Change (`0xCn`), Control Change (`0xBn`: CC7 Volume, CC10 Pan, CC121 Reset Controllers, CC123 All Notes Off), Pitch Bend (`0xEn`).
- **Roland Exclusive (`F0 41 10 16 12 <aa bb cc> <data...> <chk> F7`):**
  - `10 00 01` Reverb Mode (`0`=Room, `1`=Hall, `2`=Plate, `3`=Tap Delay), `10 00 02` Reverb Time (`0..7`), `10 00 03` Reverb Level (`0..7`), `10 00 16` Master Volume (`0..100`).
  - `20 00 00..13`: 20-byte MT-32 LCD display message buffer (readable via debug port for real-game SysEx verification).
  - `7F 00 00`: All Parameters Reset.
- **32-Partial LA Engine:** 32 time-multiplexed partials (14 `osc_ce_i` ticks/partial = 448 ticks/sample), phase generator, waveform/PCM + ring modulation, 1-pole resonant TVF low-pass filter, TVA ADSR envelope, stereo panning, and 4-mode digital reverb feedback delay line.

## 6. Assumption Ledger & ROM Provenance

| ID | Topic | Assumption / Hardware Decision | Source / Validation |
|---|---|---|---|
| `ASSUMPTION R1` | Copyrighted Roland ROMs | `CM32L_CONTROL.ROM` and `CM32L_PCM.ROM` are copyrighted by Roland Corp. and are NEVER committed. `roland_la32` exposes a user-supplied `pcm_rom_addr_o`/`pcm_rom_data_i` port and falls back to clean-room synthetic LA waveforms when `pcm_rom_present_i == 0`. | Issue `#183` provenance policy. |
| `ASSUMPTION R2` | Native sample rate | 14.31818 MHz / 448 = 31,960.2 Hz (within 0.12% of the 32,000 Hz MT-32/CM-32L crystal rate) so the card integrates directly with the shared ISA `OSC` clock enable. | Consistent with `adlib_msc` and `sound_blaster`. |
| `ASSUMPTION R3` | Analog DAC boundary | Burr-Brown PCM54/PCM56 DAC analog reconstruction filter and line amplifier are out of digital RTL scope; verification targets exact 16-bit stereo PCM and MPU-401/SysEx state. | Issue `#183` digital boundary. |
