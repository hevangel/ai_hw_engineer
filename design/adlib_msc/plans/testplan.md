# AdLib Music Synthesizer Card Test Plan

## 1. ISA Bus & Decode Tests
- **Address isolation:** Sweeps across non-AdLib I/O ports (`0x220`, `0x380`, `0x38A`, `0x38C`, `0x3D4`) confirm `d_oe_o == 0` and zero register side effects.
- **DMA suppression (`AEN=1`):** Reads and writes at `0x388`/`0x389` with `aen_i == 1` keep `d_oe_o == 0` and do not alter YM3812 state.
- **RESET DRV:** Asserting `reset_drv_i == 1` clears YM3812 timer flags, registers, and audio output.
- **Clock divider:** Confirms 1 sample is emitted every `72 * 4 = 288` `osc_ce_i` ticks (14.31818 MHz / 288 = 49,715.9 Hz).

## 2. End-to-End Driver & Audio Tests
- **DOS AdLib detection sequence:** Performs the canonical AdLib Programmer's Guide detection sequence over ISA ports `388h`/`389h` (including 6-read / 35-read status delays) and verifies `0x00 -> 0xC0` timer detection.
- **Polyphonic music playback:** Drives a multi-channel AdLib FM + percussion song through ISA `388h`/`389h` writes and verifies 100% sample-exact agreement against the independent YM3812 oracle.
