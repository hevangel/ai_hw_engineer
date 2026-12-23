# Specification: ti_sn76489an

## Interface

| Port | Dir | Width | Meaning |
|---|---|---|---|
| `clk`, `rst_n` | in | 1 | clock, synchronous reset |
| `ce_i` | in | 1 | chip clock enable (3.579545 MHz on the SG-1000) |
| `we_i`, `d_i` | in | 1/8 | one-clock write |
| `ready_o` | out | 1 | low while a write is being taken |
| `chan_o` | out | 4 | tone 0..2 and noise outputs |
| `audio_o` | out | 16 | unsigned mix; 0 is silence |

## Behaviour

- A byte with bit 7 set latches channel and register and writes its low four
  bits; a following byte with bit 7 clear writes the upper six period bits (or
  rewrites attenuation/noise control).
- The chip clock is divided by 16; a tone toggles every N ticks, N = 0
  counting as 1024.
- Noise: 15-bit shift register, white feedback from bits 0 and 1, periodic
  feedback from bit 0; shift rate clock/512, /1024, /2048 or tone 2. Every
  noise-control write reloads `0x4000`.
- Attenuation: 2 dB per step, step 15 off.

## Assumption ledger

| Row | Assumption | Validation |
|---|---|---|
| `PSG-RESET` | Reset silences all channels and clears registers; the discrete part has no reset and powers up unpredictably | software initialises the chip |
| `PSG-READY` | READY is low for 32 chip clocks after a write | duration from the datasheet's "approximately 32 clock cycles"; edge alignment not validated |
| `PSG-NOISE` | Taps at bits 0 and 1, 15 bits, for the TI part | [SMS Power](https://www.smspower.org/Development/SN76489); no chip measurement here |
| `PSG-LEVEL` | Ideal 2 dB steps summed linearly | compared with emu76489's table |
