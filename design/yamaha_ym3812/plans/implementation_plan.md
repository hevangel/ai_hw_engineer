# Yamaha YM3812 (OPL2) Implementation Plan

## Module Architecture

1. `src/ym3812_tables.sv` — Pure combinational lookup functions/tables:
   - 256-entry 12-bit Log-Sine ROM (`logsin_rom`)
   - 256-entry 10-bit Exponential ROM (`exp_rom`)
   - Key Scale Level (KSL) 16-entry F-number attenuation table
   - Frequency Multiplier (MULT) half-unit table
   - Envelope Generator (EG) rate-increment shift and 8-step mask table
   - Channel/operator index mapping helpers
2. `src/ym3812_dac_enc.sv` — YM3014B floating-point DAC encoder and serial framer (`MO`, `SH`, `SY`, `dac_mant_o`, `dac_exp_o`).
3. `src/yamaha_ym3812.sv` — Top-level YM3812 OPL2 chip:
   - Register file & CPU bus interface (`A0`, `CS#`, `RD#`, `WR#`, `IC#`, `IRQ#`)
   - Dual programmable hardware timers (T1 = 288 ΦM, T2 = 1152 ΦM) and CSM pulse
   - Global LFOs (AM triangle wave, VIB 8-step counter) and 23-bit LFSR noise generator
   - 18-slot time-multiplexed operator engine (Phase Generator, Envelope Generator, Waveform & Log-Exp Operator ALU, Feedback delay buffers, Rhythm phase mixing, 9-channel accumulator)
   - Synchronized 16-bit PCM output (`sample_o`, `sample_valid_o`) + `ym3812_dac_enc` instance.

## Verification Strategy

- **Lint:** `verilator --lint-only -Wall` clean with zero warnings.
- **Independent Oracle (`scripts/ym3812_oracle.py`):** Clean-room Python OPL2 model written directly from the Yamaha YM3812 Application Manual equations, compared sample-for-sample against Verilator RTL simulation.
- **Simulation (`tb/tb_ym3812.cpp` + `scripts/run_sim.sh`):**
  1. Standard AdLib hardware detection sequence (Timer 1 overflow `0x00 -> 0xC0`, Timer 2 overflow `0xA0`, mask & IRQ reset).
  2. All 4 waveforms (`WS 0..3`) with `WSE=0` and `WSE=1`.
  3. FM vs Additive (`CNT=0/1`) and Feedback (`FB=0..7`).
  4. Envelope ADSR, KSR, KSL, TL, EGT sustaining vs percussive, AM tremolo, VIB vibrato, CSM.
  5. Rhythm percussion mode (`BD, SD, TOM, TC, HH`).
  6. Multi-channel polyphonic AdLib music sequence (real-style register stream exercising all 9 channels) verified sample-exact against the independent oracle + YM3014B mantissa/exponent checks.
- **Formal (`formal/yamaha_ym3812.sby` + `formal/yamaha_ym3812_props.sv`):** BMC, k-induction (`prove`), and `cover` proving reset, bus/OE safety, timer/IRQ masking and reset contracts, and sample strobe periodicity.
- **Synthesis (`scripts/run_synth.sh`):** Yosys `read_verilog -sv` + `synth` clean with zero errors and cell count report.
